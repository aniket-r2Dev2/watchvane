# Watchvane web application

The static web application includes the official provider directory, local favorites and a private personal library. It uses semantic HTML, CSS custom properties, ES modules and IndexedDB. There is no account, runtime package, external font, tracker, analytics endpoint, paid API or backend.

## Development

Use Node 22 and Python 3.12 or a compatible supported version.

```sh
node --test web/tests/*.test.mjs
node scripts/build_web.mjs
python3 -m http.server 8000 --directory web/dist
```

Open http://localhost:8000. The build copies the canonical native catalogue and shared brand tokens and vector mark. Do not manually edit generated output. Cloudflare Pages can eventually serve `web/dist`; no deployment is configured.

## Personal library

My library supports movies, TV shows and bookmarks; watchlist and watched views; manually recorded watched status; activity history; search; edit and delete; and summary counts. Data stays in this browser's IndexedDB database. Version 2 adds library stores without deleting the existing version 1 favorites store.

The JSON backup uses the native macOS `LibraryBackup` schema version 1: `schemaVersion`, `items` and `events`. Dates use Swift `JSONEncoder`'s default seconds-since-2001 reference date, so native and web library entries can be exchanged. Optional `webExtension` data stores provider favorite IDs; native decoding safely ignores this additional key. The web importer accepts native backups that omit optional `link` and `watchedAt` keys.

Import validates the entire file before writing. It is additive: existing IDs win, local edits are never overwritten, and history is imported only for new items. The import runs in one IndexedDB read/write transaction. Duplicate IDs, dangling activity, unsafe links, invalid dates, unsupported schema and files larger than 8 MiB are rejected. Export is a local file download. Keep backups somewhere private because they may contain saved links and activity.

This increment does not yet export native custom platforms or native preferences, and does not sync across devices. Those are separate roadmap items. The web library does not infer playback from opening a provider link.

## Settings and privacy controls

Settings provides advisory browser-origin quota and persistence information when supported, an export of the current favorites/library/activity from one consistent read transaction, and an explicit typed-confirmation reset. The reset clears all five current personal-data stores atomically, with rollback on failure. Close other Watchvane tabs before resetting, as they may retain stale state or write again. Exported files, other origins, provider websites and the native app are unaffected. No storage persistence permission is requested automatically. Native preference and custom platform exchanges are available through explicit JSON import and export.

## TV discovery

Search TVmaze explicitly from Discover. The browser sends only the submitted query to the keyless HTTPS API, with credentials omitted, no referrer and redirects rejected. Results are normalized, bounded, cached in memory for five minutes and filtered locally. Metadata links and attribution identify TVmaze as the source; adapted metadata remains CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/). See https://www.tvmaze.com/api for documented CORS, license and rate limits. No images or HTML summaries are loaded. Metadata does not verify playback or regional availability. Saving uses the existing local library format, with source-link deduplication in a single IndexedDB write transaction. 

## Television schedules

Explicit date selection loads TVmaze country TV and local streaming, local streaming only, or global streaming using the documented /schedule and /schedule/web endpoints. Ten supported countries are selectable; global requests use an explicitly empty country parameter. Date labels follow the listing date, which can differ from local device time; global releases never display synthetic timestamps. Responses are bounded to 4 MiB, normalized, cached in memory for five minutes, and rendered in batches of 40. Show saves reuse the existing atomic deduplication path. Schedules are metadata, not a regional availability or streaming entitlement check. No full-schedule endpoint, additional backend, or new CSP origin is required.

## Movie discovery

Anonymous Wikidata Action API search checks up to 15 English-language candidates for direct, non-deprecated film classification. Validated source links, CC0 metadata, bounded requests, memory-only cache and atomic local deduplication are used. See https://www.wikidata.org/wiki/Wikidata:Licensing and https://www.mediawiki.org/wiki/API:Cross-site_requests. Metadata is not streaming availability. Automated live checks retain maxlag=5 and retry only maxlag/readonly responses, with at most four retries across both request stages, increasing minimum delays of 30, 60, 120 and 180 seconds, server Retry-After minimums where exposed, a total sleep budget of 420 seconds, a 25-second per-request deadline and a 10-minute overall deadline. The longer backoff avoids rapid repeated requests during sustained replication lag. Interactive requests, HTTP failures and rate limits are not retried. The live check still fails on exhaustion or invalid results; no mocked response can satisfy it.

## Local TV recommendations

Discover can optionally rank the current filtered TVmaze search results by a preferred genre and language. Matching genres score 3 each and a matching language scores 2, consistent with native ranking; ties preserve source order. Saved and watched shows are excluded by canonical TVmaze source link, duplicate IDs are removed, and each result explains its matches. Ratings are not treated as popularity, no preferences are inferred from activity, and no additional request is made. Select preferences for the current search only; leaving Discover, submitting a new search or clearing personal data resets them. This is not global trending or a movie recommender. Settings can explicitly save up to 20 genre and language names per category. IndexedDB v3 adds a preferences store without rewriting older records. Saved preferences are optional defaults selected per search, included in atomic backup/reset, and imported only if no local preference record exists (even an explicitly empty record is preserved). The optional webExtension.discoveryPreferences field is backward-compatible with prior web and native library-only backups. Native Discover preference editor can copy a preference-only JSON envelope accepted by web library restore and paste the preference extension from web exports. Native paste is staged until Save; the web importer preserves an existing local preference record.

## Custom platform shortcuts

My platforms supports add, edit, delete and explicit link-out for up to 50 custom website shortcuts. IndexedDB v4 adds a separate customPlatforms store without modifying existing records. Names and categories are bounded; only public-shaped HTTPS URLs without credentials, ports, queries or fragments are accepted. This is syntax validation, not ownership, DNS or safety verification. No remote icons, embeds or validation requests are made. User-added shortcuts are distinct from the bundled official directory and its favorites, and no regional or playback claims are made. Optional webExtension.customPlatforms backup data is validated before import; existing IDs and canonical URLs win, duplicates are rejected, and restore and reset are atomic with the other data stores. The native sidebar menu can explicitly export web-compatible shortcuts and import only the custom platform extension from web backups. Portable native imports are browser-only and preserve the web category for re-export; legacy native exports remain available. The native exchange accepts a conservative ASCII path subset, rejects unsupported links explicitly, and skips collisions with official catalogue entries. Existing local data wins; no library or preference changes are made.

## Privacy and security

No library data or favorites are sent to Watchvane servers. No account, analytics, tracking or remote fonts are used. Explicit TV and movie searches send the query and IP address directly to TVmaze or Wikidata; schedule requests send the selected date and country to TVmaze; saved data is not transmitted. Opening a saved link leaves Watchvane and is recorded locally as a request to open, not evidence of playback. Provider sites apply their own privacy policies. Browser storage can be cleared or evicted, so export backups regularly.

## Validation

The hosted Web CI checks syntax, unit tests, shared catalogue validation, compressed build size, and Chromium/Firefox/WebKit at five widths and both color schemes. Browser checks cover navigation, filtering, favorites persistence, IndexedDB upgrade, library CRUD, watched transitions, activity, export/import, invalid backup rejection, storage failure, settings export, cancel/confirmation, injected reset rollback, persisted reset across reload and unexpected network requests.

Functional browser tests retain strict CSP and unfiltered console/page error checks. Screenshot capture uses a separate page because the WebKit automation tool inserts a temporary stylesheet; the known screenshot-only diagnostic is isolated there, with no CSP bypass or policy relaxation.

Automated axe/Lighthouse audits, manual screen-reader verification, formal naming clearance, custom-platform/preferences interoperability, offline service worker and production deployment remain separate roadmap milestones.
