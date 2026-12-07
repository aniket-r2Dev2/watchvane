import test from "node:test";
import assert from "node:assert/strict";
import { candidates, films, createMovieSearch } from "../src/movies.mjs";
const search = {search: [{id:"Q1",label:"Film"},{id:"Q2",label:"Book"},{id:"Q3",label:"Old"},{id:"Q1",label:"Duplicate"},{id:"bad",label:"Bad"}]};
const claim = (rank,id) => ({rank,mainsnak:{datavalue:{value:{id}}}});
const entities = {entities:{Q1:{claims:{P31:[claim("normal","Q11424")]}},Q2:{claims:{P31:[claim("normal","Q571")]}},Q3:{claims:{P31:[claim("deprecated","Q11424")]}}}};
test("only validated direct film classifications in source order", () => {
  assert.deepEqual(films(entities,candidates(search)), [{id:"Q1",title:"Film",description:"",link:"https://www.wikidata.org/wiki/Q1"}]);
  assert.throws(()=>candidates({error:{code:"maxlag"}}),/busy/);
  assert.throws(()=>films({},[]),/Invalid/);
});
test("anonymous bounded API search and cache", async () => {
  let calls=0;
  const lookup=createMovieSearch({background:true,now:()=>1000,fetcher:async(url,options)=>{
    calls++; assert.equal(url.origin,"https://www.wikidata.org"); assert.equal(url.searchParams.get("origin"),"*");
    assert.equal(url.searchParams.get("maxlag"),"5"); assert.equal(options.credentials,"omit"); assert.equal(options.redirect,"error");
    assert.match(options.headers["Api-User-Agent"],/Watchvane/);
    if(calls===1) assert.equal(url.searchParams.get("search"),"a & b");
    else assert.equal(url.searchParams.get("ids"),"Q1|Q2|Q3");
    return new Response(JSON.stringify(calls===1?search:entities));
  }});
  assert.equal((await lookup("a & b")).films.length,1); assert.equal((await lookup("A & B")).films.length,1); assert.equal(calls,2);
});
test("empty skips claims, busy is not empty, and oversized body rejected", async()=>{
  let calls=0;
  const empty=createMovieSearch({fetcher:async()=>{calls++;return new Response('{"search":[]}');}});
  assert.deepEqual((await empty("film")).films,[]);assert.equal(calls,1);
  const busy=createMovieSearch({fetcher:async()=>new Response('{"error":{"code":"maxlag"}}')});
  await assert.rejects(busy("film"),/busy/);await assert.rejects(busy("film"),/wait/);
  const big=createMovieSearch({fetcher:async()=>new Response("x".repeat(4*1024*1024+1))});
  await assert.rejects(big("film"),/too large/);
  const controller=new AbortController();controller.abort();
  await assert.rejects(big("film",controller.signal),{name:"AbortError"});
});
