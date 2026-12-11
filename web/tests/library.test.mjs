import test from "node:test";
import assert from "node:assert/strict";
import {
  createLibraryBackup, fromNativeDate, parseLibraryBackup, previewLibraryImport,
  toNativeDate, validateLibraryFields
} from "../src/library.mjs";

const itemID = "11111111-1111-4111-8111-111111111111";
const eventID = "22222222-2222-4222-8222-222222222222";
const favoriteID = "33333333-3333-4333-8333-333333333333";
const epoch = 978307200000;
const nativeFixture = JSON.stringify({
  schemaVersion: 1,
  items: [{
    id: itemID, title: "Interoperable movie", kind: "movie",
    link: "https://example.org/movie", createdAt: 0, watchedAt: 2
  }, {
    id: "44444444-4444-4444-8444-444444444444",
    title: "A show with optional fields omitted", kind: "show", createdAt: 3
  }],
  events: [{ id: eventID, itemID, action: "markedWatched", date: 2 }],
  webExtension: { schemaVersion: 1, favoritePlatformIDs: [favoriteID] }
});

test("reads native Swift JSONEncoder dates and tolerates the web-only extension", () => {
  const backup = parseLibraryBackup(nativeFixture);
  assert.equal(backup.items[0].createdAt, epoch);
  assert.equal(backup.items[0].watchedAt, epoch + 2000);
  assert.equal(backup.items[1].link, null);
  assert.equal(backup.items[1].watchedAt, null);
  assert.equal(backup.events[0].date, epoch + 2000);
  assert.deepEqual(backup.favoritePlatformIDs, [favoriteID]);
  const nativeOnly = JSON.parse(nativeFixture);
  delete nativeOnly.webExtension;
  assert.deepEqual(parseLibraryBackup(JSON.stringify(nativeOnly)).favoritePlatformIDs, []);
});

test("writes the native LibraryBackup schema with Swift reference-date seconds", () => {
  const text = createLibraryBackup([
    { id: itemID, title: "Movie", kind: "movie", link: "https://example.org/movie", createdAt: epoch, watchedAt: epoch + 2000 }
  ], [{ id: eventID, itemID, action: "markedWatched", date: epoch + 2000 }], new Set([favoriteID]));
  const raw = JSON.parse(text);
  assert.equal(raw.schemaVersion, 1);
  assert.equal(raw.items[0].createdAt, 0);
  assert.equal(raw.items[0].watchedAt, 2);
  assert.equal(raw.events[0].date, 2);
  assert.deepEqual(raw.webExtension, { schemaVersion: 1, favoritePlatformIDs: [favoriteID] });
  assert.equal(parseLibraryBackup(text).items[0].watchedAt, epoch + 2000);
});

test("omits nil optional values as native Codable does", () => {
  const text = createLibraryBackup([
    { id: itemID, title: "Unwatched show", kind: "show", link: null, createdAt: epoch, watchedAt: null }
  ], []);
  const raw = JSON.parse(text);
  assert.equal(Object.hasOwn(raw.items[0], "link"), false);
  assert.equal(Object.hasOwn(raw.items[0], "watchedAt"), false);
  assert.equal(parseLibraryBackup(text).items[0].watchedAt, null);
});

test("validates titles, HTTPS links and bookmark requirements", () => {
  assert.deepEqual(validateLibraryFields({ title: "  Movie  ", kind: "movie", link: "" }),
    { title: "Movie", kind: "movie", link: null });
  for (const fields of [
    { title: " ", kind: "movie", link: null },
    { title: "x".repeat(201), kind: "movie", link: null },
    { title: "Movie", kind: "unknown", link: null },
    { title: "Bookmark", kind: "bookmark", link: null },
    { title: "Bookmark", kind: "bookmark", link: "http://example.org" },
    { title: "Bookmark", kind: "bookmark", link: "https://user:pass@example.org" },
    { title: "Movie", kind: "movie", link: 42 },
    { title: "Bookmark", kind: "bookmark", link: "javascript:alert(1)" },
    { title: "Movie", kind: "movie", link: "https://example.org/a b" }
  ]) assert.throws(() => validateLibraryFields(fields));
});

test("rejects malformed, unknown, duplicate and dangling backup data", () => {
  assert.throws(() => parseLibraryBackup("{"));
  assert.throws(() => parseLibraryBackup(JSON.stringify({ schemaVersion: 2, items: [], events: [] })));
  const duplicate = JSON.parse(nativeFixture);
  duplicate.items.push({ ...duplicate.items[0] });
  assert.throws(() => parseLibraryBackup(JSON.stringify(duplicate)), /duplicate/);
  const dangling = JSON.parse(nativeFixture);
  dangling.events[0].itemID = "55555555-5555-4555-8555-555555555555";
  assert.throws(() => parseLibraryBackup(JSON.stringify(dangling)), /unknown/);
  const badBookmark = {
    schemaVersion: 1,
    items: [{ id: itemID, title: "Bookmark", kind: "bookmark", link: "https://example.org", createdAt: 0, watchedAt: 1 }],
    events: []
  };
  assert.throws(() => parseLibraryBackup(JSON.stringify(badBookmark)), /watched status/);
  const duplicateEvents = JSON.parse(nativeFixture);
  duplicateEvents.events.push({ ...duplicateEvents.events[0] });
  assert.throws(() => parseLibraryBackup(JSON.stringify(duplicateEvents)), /duplicate/);
  const duplicateFavorites = JSON.parse(nativeFixture);
  duplicateFavorites.webExtension.favoritePlatformIDs.push(favoriteID);
  assert.throws(() => parseLibraryBackup(JSON.stringify(duplicateFavorites)), /duplicate/);
  assert.throws(() => parseLibraryBackup(" ".repeat(8 * 1024 * 1024 + 1)), /8 MiB/);
});

test("import preview is additive and does not resurrect history for existing items", () => {
  const backup = parseLibraryBackup(nativeFixture);
  const currentItems = [{ ...backup.items[0], title: "Locally edited" }];
  const currentEvents = [];
  const first = previewLibraryImport(backup, currentItems, currentEvents, new Set());
  assert.equal(first.newItems.length, 1);
  assert.equal(first.newItems[0].title, "A show with optional fields omitted");
  assert.equal(first.newEvents.length, 0);
  assert.deepEqual(first.newFavorites, [favoriteID]);
  const afterRestore = previewLibraryImport(backup, [...currentItems, ...first.newItems],
    [...currentEvents, ...first.newEvents], new Set([favoriteID]));
  assert.equal(afterRestore.newItems.length, 0);
  assert.equal(afterRestore.newEvents.length, 0);
  assert.equal(afterRestore.newFavorites.length, 0);
  assert.equal(currentItems[0].title, "Locally edited");
});

test("Swift reference date conversion is stable", () => {
  assert.equal(toNativeDate(epoch), 0);
  assert.equal(fromNativeDate(0), epoch);
  assert.equal(fromNativeDate(1), epoch + 1000);
});

test("rejects finite dates outside the JavaScript Date range before import or export", () => {
  assert.throws(() => fromNativeDate(1e20), /Invalid date/);
  assert.throws(() => toNativeDate(-1e20), /Invalid date/);
  const invalid = JSON.parse(nativeFixture);
  invalid.items[0].createdAt = 1e20;
  assert.throws(() => parseLibraryBackup(JSON.stringify(invalid)), /invalid/i);
  const activity = JSON.parse(nativeFixture);
  activity.events[0].date = -1e20;
  assert.throws(() => parseLibraryBackup(JSON.stringify(activity)), /invalid/i);
});

test("optional preferences round-trip and restore only into absent local record",()=>{
  const prefs={genres:["Drama"],languages:["English"]};
  const backup=parseLibraryBackup(createLibraryBackup([],[],new Set(),prefs));
  assert.deepEqual(backup.preferences,prefs);
  assert.deepEqual(previewLibraryImport(backup,[],[]).newPreferences,prefs);
  assert.equal(previewLibraryImport(backup,[],[],new Set(),{genres:[],languages:[]}).newPreferences,null);
  assert.equal(parseLibraryBackup(createLibraryBackup([],[])).preferences,null);
  const malformed=JSON.parse(createLibraryBackup([],[]));
  malformed.webExtension.discoveryPreferences={genres:["Drama","drama"],languages:[]};
  assert.throws(()=>parseLibraryBackup(JSON.stringify(malformed)),/Duplicate/);
});

test("custom platform backup is optional and additive",()=>{
  const row={id:"99999999-9999-4999-8999-999999999999",name:"Custom",url:"https://stream.example.com/",category:"Live"};
  const backup=parseLibraryBackup(createLibraryBackup([],[],new Set(),null,[row]));
  assert.deepEqual(backup.customPlatforms,[row]);
  assert.deepEqual(previewLibraryImport(backup,[],[]).newCustomPlatforms,[row]);
  assert.deepEqual(previewLibraryImport(backup,[],[],new Set(),null,[{...row,name:"Local"}]).newCustomPlatforms,[]);
  assert.deepEqual(parseLibraryBackup(createLibraryBackup([],[])).customPlatforms,[]);
  const malformed=JSON.parse(createLibraryBackup([],[]));
  malformed.webExtension.customPlatforms=[{...row,url:"https://example.com/?token=secret"}];
  assert.throws(()=>parseLibraryBackup(JSON.stringify(malformed)),/HTTPS/);
});

test("native preference-only exchange envelope restores without importing library data",()=>{
  const native='{"schemaVersion":1,"items":[],"events":[],"webExtension":{"schemaVersion":1,"favoritePlatformIDs":[],"discoveryPreferences":{"genres":["Comedy","Drama"],"languages":["Español"]}}}';
  const backup=parseLibraryBackup(native);
  const plan=previewLibraryImport(backup,[],[]);
  assert.deepEqual(plan.newPreferences,{genres:["Comedy","Drama"],languages:["Español"]});
  assert.deepEqual(plan.newItems,[]);
  assert.deepEqual(plan.newEvents,[]);
  assert.deepEqual(plan.newFavorites,[]);
  assert.equal(previewLibraryImport(backup,[],[],new Set(),{genres:[],languages:[]}).newPreferences,null);
});

test("native portable shortcut envelope restores only custom platforms",()=>{
  const fixture='{"schemaVersion":1,"items":[],"events":[],"webExtension":{"schemaVersion":1,"favoritePlatformIDs":[],"customPlatforms":[{"id":"11111111-1111-4111-8111-111111111111","name":"Native stream","url":"https://stream.example.com/","category":"Sports"}]}}';
  const backup=parseLibraryBackup(fixture);
  const plan=previewLibraryImport(backup,[],[]);
  assert.equal(plan.newCustomPlatforms.length,1);
  assert.equal(plan.newCustomPlatforms[0].category,"Sports");
  assert.deepEqual(plan.newItems,[]);
  assert.deepEqual(plan.newEvents,[]);
  assert.deepEqual(plan.newFavorites,[]);
  assert.equal(plan.newPreferences,null);
});
