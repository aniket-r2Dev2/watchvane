# Watchvane

A free, open-source, native macOS streaming companion. Access official streaming services in one place, with local preferences and no Watchvane account, tracking, ads or subscription.

Formerly StreamHub. The native project, build targets and bundle identifier retain their original technical names for compatibility. See [brand and migration notes](docs/brand/identity.md). The native icon and appearance-aware accent use the Watchvane mark and palette. A responsive [web application](web/README.md) provides official provider browsing, local favorites and an interoperable personal library. Production at `watchvane.heyaniket.com` is not deployed.

## Status

v1.4 adds a private personal library on top of the native dashboard and offline-capable catalogue. See the [development roadmap](https://github.com/aniket-r2Dev2/watchvane/issues/1). Embedded playback and sign-in vary by provider; Watchvane does not bypass DRM, subscriptions or regional restrictions. Use **Open in Browser** when a provider requires a supported browser.

## Features

- Native SwiftUI home dashboard with platform cards, favorites and recently opened services
- Platform command palette (Cmd+K), home shortcut (Cmd+0), system/light/dark appearance
- Native sidebar filters, window fullscreen and improved loading feedback
- Updated built-in platforms including JioHotstar, YouTube, Netflix, Prime Video, ZEE5, SonyLIV, Airtel Xstream, Apple TV and WAVES
- Custom HTTPS platforms stored locally; JSON clipboard import/export
- Region/category filters, favorites and ordering
- Daily catalogue refresh, last-known-good cache and bundled fallback; manual refresh available
- Browser-first routing for Netflix, Prime Video and Apple TV (embedded DRM not verified)
- Persistent WebKit website data; separate application browser sessions from Safari
- Standard WebKit video fullscreen where supported
- Current website hostname, navigation controls, retry and default-browser fallback
- No camera or microphone access; sandboxed with outgoing network access

## Discovery (initial TVmaze integration)

Open **Discover** (Cmd+D) to search TV shows, browse country-specific schedules or global streaming-channel episode schedules, filter results by genre/language and save a show to My Library. Search is explicitly submitted. No account or API key is required. TVmaze receives your search/schedule parameters and IP address; your library is not uploaded. Results are cached in memory for 15 minutes, with source fetch time and stale-result messaging.

TV metadata is provided by [TVmaze](https://www.tvmaze.com/) under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The app's original code remains MIT; TVmaze-derived metadata is subject to its separate licence, including attribution and share-alike for adapted data. Saved discovery titles retain their TVmaze source links (including in backups); preserve attribution and licence when redistributing TVmaze-derived data. No external artwork or summaries are bundled. See [TVmaze API documentation](https://www.tvmaze.com/api).

Listed network/web-channel information and schedules are not verified streaming availability, prices, free-to-watch offers or trending rankings. Keyless movie search is available separately; optional TMDB and richer regional availability remain future work. Saving a show links to its metadata page, not a playback URL.

### Local recommendations

Choose explicit genre and language preferences in Discover, then enable Recommended for me. Current search/schedule results are ranked by matching genres (3 points each) and language (2 points); ties retain source order. Saved titles are excluded, reasons are displayed, and no matches are invented when preferences are empty. Preferences stay in local app settings and can be reset. In the preference editor, Copy preferences as JSON exports only explicit choices in the web-compatible backup envelope; Paste preferences from JSON reads only the preference extension of a web backup into the unsaved editor. Save explicitly to replace the current choices, or cancel without changing stored preferences. The exchange does not transfer library history, favorites or custom platforms. Web restore is additive and preserves even an explicitly empty local preference record; use Settings to enter desired choices when a record already exists. Both sides limit names to 20 per category and 60 UTF-16 units per name. This is not global trending or a comprehensive recommendation catalogue.

### Keyless movie search

Open **Movies** in the sidebar to find film titles using the public [Wikidata Action API](https://www.mediawiki.org/wiki/Wikibase/API). Structured data is [CC0](https://www.wikidata.org/wiki/Wikidata:Licensing). No account, API key, artwork or server is required. Results are limited to films directly classified as film (P31/Q11424) among the first 15 English-label/alias search matches; subclasses, other languages and some films may be missing. Results retain source order and link to Wikidata, not to streaming playback. Saving a result creates a local movie entry with its metadata link. Search terms, returned entity IDs and IP address go to Wikidata; the library is not uploaded. No persistent search-result cache. Interactive searches omit the optional replication-lag parameter; scheduled and CI requests use maxlag=5 and respect the server delay, with at most three retries and a total wait budget of 120 seconds. API error envelopes are treated as errors rather than empty results. TMDB remains optional future work pending approved branding/terms verification; trending and verified regional/free streaming availability are not implemented.

## Personal library

Open **My Library** in the sidebar or press Cmd+L. Add movies, shows and HTTPS bookmarks, manually mark movies or shows watched, and view counts and activity. Opening a saved link requests your default browser; it does not prove playback. Clear activity independently of watched status, or delete a title and its activity.

The library uses an initial versioned SwiftData schema and a local-only store (no CloudKit); earlier versions have no library database to migrate. Existing platform preferences and WebKit data are unchanged. If the store cannot be opened, the app keeps the original data and displays an error instead of resetting it.

Use Library options to copy a JSON backup, save it privately, and paste it into Import. Import validates the complete backup, keeps existing IDs and restores history only for newly imported entries. It never overwrites existing items or resurrects cleared history for an existing item. Backups may contain private links; do not save token-bearing links or share backups publicly. Limit: 8 MiB.

## Catalogue maintenance

The bundled and remote catalogue share `StreamHub/platforms.json`. The app fetches the public GitHub raw main-branch file over HTTPS, without redirects, cookies or credentials. Updates must increment `revision`; invalid, downgraded or same-revision changed data is rejected. A reviewed main-branch update is the trust boundary for provider URLs. Region metadata is a broad discovery hint, not a guarantee of service or title availability. "All regions" is the default. Custom platforms and favorites stay local. The native sidebar menu retains the original native JSON export/import and adds web-compatible shortcut exchange. Portable imports preserve IDs and categories, skip existing IDs and canonical URLs (including bundled providers), validate all records before writing, and open imported shortcuts in the external browser only. Native shortcuts without a category export as Movies & TV. The portable format supports at most 50 shortcuts and a conservative public HTTPS ASCII path subset; unsupported native URLs cause export to fail explicitly rather than dropping entries. Other backup data is ignored. No implicit sync.

The daily Catalogue health workflow reports HEAD responses without following redirects or altering URLs. HTTP failures may reflect regional access or bot blocking rather than a broken service. GitHub can disable scheduled workflows on inactive public repositories; monitor the last run. The core app needs no API key or server.

`python3 scripts/check_catalogue.py` validates the file locally; add `--health` for advisory live checks.

## Build from source (free)

Requires macOS 15.5+ and Xcode 16.4+.

```sh
git clone https://github.com/aniket-r2Dev2/watchvane.git
cd watchvane
open StreamHub.xcodeproj
```

Select the StreamHub scheme and My Mac, then press Cmd+R. Use local development signing if prompted. No paid developer membership is required for local development. No notarized public release is currently provided.

## Tests

```sh
xcodebuild test -project StreamHub.xcodeproj -scheme StreamHub \
  -destination 'platform=macOS' -only-testing:StreamHubTests -skip-testing:StreamHubTests/LiveIntegrationTests \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= \
  -parallel-testing-enabled NO
```

### Live integration checks

The separate **Live integration checks** workflow exercises the actual Swift HTTPS clients against TVmaze search, the documented country and global web schedule examples, the public GitHub catalogue and Wikidata film search. It runs for relevant pull requests, weekly and on demand. Offline macOS CI explicitly excludes only this new network-dependent suite; all existing offline regressions remain enabled. The live checks use fixed public inputs, no user data or credentials. For local live checks, select only `StreamHubTests/LiveIntegrationTests` using xcodebuild. A live check failure may indicate an upstream outage or API contract change; it is not proof of playback failure. These checks do not verify commercial streaming, sign-in or DRM.

## Keyboard shortcuts

- Cmd+D: discovery
- Cmd+L: personal library
- Cmd+K: search all platforms (name, host, category)
- Cmd+0: home
- Cmd+N: add platform
- Cmd+[ / Cmd+]: navigate back / forward
- Cmd+R: reload
- Use the macOS green window button for app fullscreen and provider controls for video fullscreen.

## Privacy and limitations

Watchvane stores custom platforms and WebKit website data on your Mac. The native toolbar Privacy sheet provides separately confirmed deletion of recent platforms, discovery preferences, library activity, the entire personal library, platform collection settings and embedded WebKit website data. Each action requires the exact word DELETE; library activity deletion preserves watched status and saved titles. Library deletion saves both tables together, while other categories have independent storage and are not a single atomic reset. Embedded views are closed before clearing the app's WebKit store; this may sign you out. Export library and custom platform backups first. External browser data, the web app, exported files, provider-side records, the official catalogue and appearance settings are not erased. WebKit's completion callback reports completion, not forensic erasure. Providers may collect data according to their own policies. Only HTTPS navigation is supported; older custom HTTP entries must be removed and added again with HTTPS. Some embedded login flows and DRM playback may not work; browser fallback is always available for valid platforms. Subscription costs are separate from Watchvane.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report bugs or propose improvements in [GitHub Issues](https://github.com/aniket-r2Dev2/watchvane/issues). MIT licensed.
