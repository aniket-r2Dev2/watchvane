import test from "node:test";
import assert from "node:assert/strict";
import { createShowSearch, filterShows, parseShows, searchQuery } from "../src/discovery.mjs";
const fixture = [{ show: { id: 12, name: "Example", genres: ["Drama"], language: "English", premiered: "2020-01-01", rating: { average: 8 }, url: "javascript:bad" } }];
test("normalizes and deduplicates metadata, ignores supplied links and filters locally", () => {
  const shows = parseShows([...fixture, ...fixture, { show: { id: -1, name: "Bad" } }]);
  assert.deepEqual(shows, [{ id: 12, title: "Example", genres: ["Drama"], language: "English", year: "2020", rating: 8, link: "https://www.tvmaze.com/shows/12" }]);
  assert.equal(filterShows(shows, "Drama", "English").length, 1);
  assert.equal(filterShows(shows, "Comedy").length, 0);
  assert.throws(() => parseShows({}), /invalid/);
  assert.throws(() => searchQuery(" "), /Enter/);
});
test("uses fixed HTTPS endpoint, encodes query and caches without credentials", async () => {
  let calls = 0;
  const search = createShowSearch({ now: () => 1000, fetcher: async (url, options) => {
    calls++;
    assert.equal(url.origin, "https://api.tvmaze.com");
    assert.equal(url.searchParams.get("q"), "a & b");
    assert.equal(options.credentials, "omit");
    assert.equal(options.redirect, "error");
    assert.equal(options.referrerPolicy, "no-referrer");
    return new Response(JSON.stringify(fixture));
  } });
  assert.equal((await search("a & b")).shows.length, 1);
  assert.equal((await search("A & B")).shows.length, 1);
  assert.equal(calls, 1);
  await assert.rejects(search("other"), /wait/);
});
test("honors rate limits and bounded retry delay", async () => {
  let time = 1000, calls = 0;
  const search = createShowSearch({ now: () => time, fetcher: async () => {
    calls++;
    return calls === 1 ? new Response("", { status: 429, headers: { "Retry-After": "20" } }) : new Response("[]");
  } });
  await assert.rejects(search("first"), /rate limiting/);
  time += 19000;
  await assert.rejects(search("second"), /wait/);
  time += 1000;
  assert.deepEqual((await search("second")).shows, []);
});
test("rejects oversized response and aborted requests", async () => {
  const search = createShowSearch({ fetcher: async () => new Response("x".repeat(1024 * 1024 + 1)) });
  await assert.rejects(search("large"), /too large/);
  const controller = new AbortController();
  controller.abort();
  await assert.rejects(search("other", controller.signal), { name: "AbortError" });
});
