import test from "node:test";
import assert from "node:assert/strict";
import { validDate, scheduleURL, parseSchedule, createScheduleSearch, localDate } from "../src/schedule.mjs";
const date = "2024-02-29", show = {id:12,name:"Show",webChannel:{name:"Example"}};
const episode = {id:1,name:"Pilot",season:1,number:1,airdate:date,airtime:"21:00",airstamp:"2024-02-29T21:00:00+05:30",show};
test("validates dates and explicitly separates country and global endpoints",()=>{
  assert.equal(validDate("2023-02-29"),false); assert.equal(validDate(date),true);
  assert.equal(localDate(new Date(2024,1,29)),date);
  assert.equal(scheduleURL({mode:"country",country:"GB",date}).pathname,"/schedule");
  const local=scheduleURL({mode:"local",country:"IN",date});
  assert.equal(local.pathname,"/schedule/web"); assert.equal(local.searchParams.get("country"),"IN");
  assert.equal(scheduleURL({mode:"global",date}).searchParams.get("country"),"");
  assert.throws(()=>scheduleURL({mode:"local",country:"https://bad",date}),/country/);
});
test("normalizes both response shapes and never invents global time",()=>{
  const result=parseSchedule([episode,episode,{...episode,id:2,airdate:"2024-03-01"},{...episode,id:3,show:{id:-1,name:"Bad"}}],"country",date);
  assert.equal(result.length,1); assert.equal(result[0].stamp,Date.parse(episode.airstamp));
  assert.equal(result[0].link,"https://www.tvmaze.com/shows/12");
  const global=parseSchedule([{...episode,_embedded:{show}}],"global",date);
  assert.equal(global[0].stamp,null);
  assert.equal(parseSchedule([{...episode,airtime:"",_embedded:{show}}],"local",date)[0].stamp,null);
  assert.throws(()=>parseSchedule({},"country",date),/invalid/);
});
test("bounded anonymous transport, caching, and request isolation",async()=>{
  let calls=0;
  const lookup=createScheduleSearch({now:()=>1000,fetcher:async(url,options)=>{
    calls++; assert.equal(url.origin,"https://api.tvmaze.com");assert.equal(options.credentials,"omit");assert.equal(options.redirect,"error");
    return new Response(JSON.stringify([episode]));
  }});
  const params={mode:"country",country:"IN",date};
  assert.equal((await lookup(params)).episodes.length,1);await lookup(params);assert.equal(calls,1);
  await assert.rejects(lookup({...params,country:"GB"}),/wait/);
  const big=createScheduleSearch({fetcher:async()=>new Response("x".repeat(4*1024*1024+1))});
  await assert.rejects(big(params),/too large/);
  const controller=new AbortController();controller.abort();
  await assert.rejects(big(params,controller.signal),{name:"AbortError"});
});
test("rate limiting respects server delay without retrying",async()=>{
  let now=1000,calls=0;
  const lookup=createScheduleSearch({now:()=>now,fetcher:async()=>{calls++;return calls===1?new Response("",{status:429,headers:{"Retry-After":"20"}}):new Response("[]");}});
  const params={mode:"global",date};
  await assert.rejects(lookup(params),/rate limiting/);now+=19000;
  await assert.rejects(lookup(params),/wait/);now+=1000;
  assert.deepEqual((await lookup(params)).episodes,[]);assert.equal(calls,2);
});
