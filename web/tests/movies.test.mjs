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

test("background maxlag retries honor server delay and retain maxlag across both stages", async () => {
  let calls = 0;
  const waits = [], actions = [];
  const lookup = createMovieSearch({ background: true, now: () => 1000, sleep: async seconds => { waits.push(seconds); },
    fetcher: async url => {
      calls++; actions.push(url.searchParams.get("action"));
      assert.equal(url.searchParams.get("maxlag"), "5");
      if (calls === 1) return new Response('{"error":{"code":"maxlag","lag":7}}', { headers: { "Retry-After": "45" } });
      if (calls === 3) return new Response('{"error":{"code":"readonly"}}', { headers: { "Retry-After": "5" } });
      return new Response(JSON.stringify(calls === 2 ? search : entities));
    } });
  assert.equal((await lookup("film")).films.length, 1);
  assert.deepEqual(waits, [45, 60]);
  assert.deepEqual(actions, ["wbsearchentities", "wbsearchentities", "wbgetentities", "wbgetentities"]);
});
test("background busy retry budget is bounded and excessive server waits are not retried", async () => {
  let calls = 0;
  const waits = [];
  const lookup = createMovieSearch({ background: true, sleep: async seconds => { waits.push(seconds); },
    fetcher: async () => { calls++; return new Response('{"error":{"code":"maxlag"}}'); } });
  await assert.rejects(lookup("film"), /maxlag/);
  assert.deepEqual(waits, [30, 60, 120, 180]);
  assert.equal(calls, 5);
  let excessiveCalls = 0;
  const excessive = createMovieSearch({ background: true, sleep: async () => assert.fail("must not retry"),
    fetcher: async () => { excessiveCalls++; return new Response('{"error":{"code":"maxlag"}}', { headers: { "Retry-After": "421" } }); } });
  await assert.rejects(excessive("film"), /maxlag/);
  assert.equal(excessiveCalls, 1);
});
test("interactive, rate limit and unrelated errors never retry", async () => {
  for (const [background, status, code] of [[false, 200, "maxlag"], [true, 200, "ratelimited"], [true, 429, "maxlag"], [true, 503, "maxlag"], [true, 200, "badvalue"]]) {
    let calls = 0;
    const lookup = createMovieSearch({ background, sleep: async () => assert.fail("must not retry"),
      fetcher: async () => { calls++; return new Response(JSON.stringify({ error: { code } }), { status }); } });
    await assert.rejects(lookup("film"));
    assert.equal(calls, 1);
  }
});
test("background cancellation during backoff prevents another request", async () => {
  let calls = 0;
  const controller = new AbortController();
  const lookup = createMovieSearch({ background: true, sleep: async () => controller.abort(),
    fetcher: async () => { calls++; return new Response('{"error":{"code":"maxlag"}}'); } });
  await assert.rejects(lookup("film", controller.signal), { name: "AbortError" });
  assert.equal(calls, 1);
});
test("HTTP-date retry header and shared sleep budget are respected", async () => {
  let calls = 0;
  const waits = [];
  const now = () => 1000;
  const lookup = createMovieSearch({ background: true, now, sleep: async seconds => { waits.push(seconds); },
    fetcher: async () => {
      calls++;
      return new Response('{"error":{"code":"maxlag"}}', { headers: { "Retry-After": new Date(now() + 150000).toUTCString() } });
    } });
  await assert.rejects(lookup("film"), /maxlag/);
  assert.equal(calls, 3);
  assert.deepEqual(waits, [150, 150]);
});

test("background recovers after sustained lag without weakening classification or maxlag", async () => {
  const waits = [], actions = [];
  let calls = 0;
  const lookup = createMovieSearch({ background: true, sleep: async seconds => { waits.push(seconds); },
    fetcher: async url => {
      calls++;
      assert.equal(url.searchParams.get("maxlag"), "5");
      actions.push(url.searchParams.get("action"));
      if (calls <= 3 || calls === 5) return new Response('{"error":{"code":"maxlag"}}');
      return new Response(JSON.stringify(calls === 4 ? search : entities));
    } });
  const result = await lookup("film");
  assert.deepEqual(waits, [30, 60, 120, 180]);
  assert.deepEqual(actions, ["wbsearchentities", "wbsearchentities", "wbsearchentities", "wbsearchentities", "wbgetentities", "wbgetentities"]);
  assert.deepEqual(result.films.map(row => row.id), ["Q1"]);
});
