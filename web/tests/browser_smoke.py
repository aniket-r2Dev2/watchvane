"""Hosted browser checks for the provider directory and local personal library."""
import json
from functools import partial
from urllib.parse import urlparse, parse_qs
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[2]
ARTIFACTS = ROOT / "web" / "test-results"
ARTIFACTS.mkdir(parents=True, exist_ok=True)

class Handler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Handler, directory=str(ROOT / "web" / "dist")))
thread = Thread(target=server.serve_forever, daemon=True)
thread.start()
origin = f"http://127.0.0.1:{server.server_port}"

try:
    with sync_playwright() as playwright:
        for engine in ("chromium", "firefox", "webkit"):
            browser = getattr(playwright, engine).launch()
            for scheme in ("light", "dark"):
                context = browser.new_context(color_scheme=scheme, viewport={"width": 1440, "height": 900})
                page = context.new_page()
                errors, outside, intentional_external, discovery_requests, movie_requests, schedule_requests = [], [], [], [], [], []
                page.on("pageerror", lambda error: errors.append(str(error)))
                page.on("console", lambda message: errors.append(message.text) if message.type == "error" else None)
                def intercept(route):
                    url = route.request.url
                    if url.startswith(origin + "/"):
                        route.continue_()
                    elif url == "https://api.tvmaze.com/search/shows?q=Example":
                        discovery_requests.append(url)
                        route.fulfill(json=[
                            {"show": {"id": 12, "name": "Example Show", "language": "English", "genres": ["Drama"], "premiered": "2020-01-01"}},
                            {"show": {"id": 13, "name": "Example Comedy", "language": "French", "genres": ["Comedy"]}},
                        ], headers={"Access-Control-Allow-Origin": "*"})
                    elif url.startswith("https://api.tvmaze.com/schedule"):
                        params = parse_qs(urlparse(url).query, keep_blank_values=True)
                        schedule_requests.append((urlparse(url).path, params))
                        assert params["date"] == ["2024-02-29"]
                        show = {"id": 12, "name": "Example Show", "network": {"name": "Example TV"}}
                        second = {"id": 25, "name": "Schedule Show", "webChannel": {"name": "Example Stream"}}
                        episode = {"id": 51, "name": "Pilot", "season": 1, "number": 1, "airdate": "2024-02-29", "airtime": "21:00", "airstamp": "2024-02-29T21:00:00+05:30"}
                        if urlparse(url).path == "/schedule":
                            route.fulfill(json=[dict(episode, show=show), dict(episode, id=52, show=second)], headers={"Access-Control-Allow-Origin": "*"})
                        else:
                            route.fulfill(json=[dict(episode, _embedded={"show": second})], headers={"Access-Control-Allow-Origin": "*"})
                    elif url.startswith("https://www.wikidata.org/w/api.php?"):
                        params = parse_qs(urlparse(url).query)
                        headers = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "Api-User-Agent"}
                        if route.request.method == "OPTIONS":
                            route.fulfill(status=204, headers=headers)
                        else:
                            movie_requests.append(params)
                            assert params["origin"] == ["*"]
                            if params["action"] == ["wbsearchentities"]:
                                assert params["search"] == ["Example Film"]
                                route.fulfill(json={"search": [{"id": "Q12", "label": "Example Film"}, {"id": "Q13", "label": "Example Book"}]}, headers=headers)
                            else:
                                assert params["ids"] == ["Q12|Q13"]
                                route.fulfill(json={"entities": {"Q12": {"claims": {"P31": [{"rank": "normal", "mainsnak": {"datavalue": {"value": {"id": "Q11424"}}}}]}}, "Q13": {"claims": {}}}}, headers=headers)
                    elif url == "https://example.org/movie":
                        intentional_external.append(url)
                        route.abort()
                    else:
                        outside.append(url)
                        route.abort()
                context.route("**/*", intercept)
                page.goto(origin + "/")
                expect(page.locator(".platform-card")).to_have_count(9)
                expect(page.locator("nav a[aria-current=page]")).to_have_text("Home")
                expected_bg = "rgb(244, 243, 239)" if scheme == "light" else "rgb(24, 27, 29)"
                assert page.locator("html").evaluate("(el) => getComputedStyle(el).backgroundColor") == expected_bg
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (engine, scheme, width)
                    expect(page.get_by_role("searchbox").first).to_be_visible()
                    assert page.get_by_role("button", name="Favorite Netflix").bounding_box()["height"] >= 44
                page.get_by_role("searchbox").first.fill("Netflix")
                expect(page.locator(".platform-card")).to_have_count(1)
                favorite = page.get_by_role("button", name="Favorite Netflix")
                expect(favorite).to_be_enabled()
                favorite.focus()
                page.keyboard.press("Space")
                expect(favorite).to_have_attribute("aria-pressed", "true")
                expect(favorite).to_be_focused()
                link = page.get_by_role("link", name="Open Netflix website in new tab")
                expect(link).to_have_attribute("href", "https://www.netflix.com/")
                expect(link).to_have_attribute("rel", "noopener noreferrer")
                page.get_by_role("link", name="Favorites", exact=True).click()
                expect(page.locator(".platform-card")).to_have_count(1)
                page.reload()
                expect(page.get_by_role("button", name="Favorite Netflix")).to_have_attribute("aria-pressed", "true")
                page.get_by_role("button", name="Favorite Netflix").click()
                expect(page.locator(".platform-card")).to_have_count(0)
                expect(page.locator("#empty")).to_contain_text("No favorites")
                page.get_by_role("link", name="Home", exact=True).click()
                page.get_by_role("button", name="Favorite Netflix").click()
                expect(page.get_by_role("button", name="Favorite Netflix")).to_have_attribute("aria-pressed", "true")
                page.get_by_role("searchbox").first.fill("")
                page.locator("#directory").get_by_label("Category").select_option("Sports")
                expect(page.locator(".platform-card")).to_have_count(2)
                page.locator("#directory").get_by_label("Region").select_option("IN")
                expect(page.locator(".platform-card")).to_have_count(2)
                page.get_by_role("searchbox").first.fill("no such platform")
                expect(page.locator(".platform-card")).to_have_count(0)
                expect(page.locator("#empty")).to_be_visible()
                page.get_by_role("link", name="Privacy", exact=True).click()
                expect(page.get_by_role("heading", name="Your data, your device.")).to_be_visible()
                expect(page.locator("#library")).to_be_hidden()
                page.get_by_role("link", name="Home", exact=True).click()
                page.get_by_role("searchbox").first.fill("")
                page.locator("#directory").get_by_label("Category").select_option("")
                page.locator("#directory").get_by_label("Region").select_option("")

                # Create and exercise the local personal library.
                page.get_by_role("link", name="My library", exact=True).click()
                expect(page.get_by_role("heading", name="Your library.")).to_be_visible()
                expect(page.locator("#stat-watchlist")).to_have_text("0")
                page.get_by_role("button", name="Add title").click()
                entry_dialog = page.get_by_role("dialog", name="Add to your library")
                expect(entry_dialog).to_be_visible()
                page.locator("#entry-title").fill("Example Movie")
                page.locator("#entry-kind").select_option("movie")
                page.locator("#entry-link").fill("https://example.org/movie")
                page.get_by_role("button", name="Save title").click()
                movie = page.locator(".library-card").filter(has_text="Example Movie")
                expect(movie).to_be_visible()
                expect(page.locator("#stat-watchlist")).to_have_text("1")
                movie.get_by_role("button", name="Mark watched").click()
                expect(page.locator("#stat-watchlist")).to_have_text("0")
                expect(page.locator("#stat-watched")).to_have_text("1")
                page.get_by_role("button", name="Watched", exact=True).click()
                movie = page.locator(".library-card").filter(has_text="Example Movie")
                saved_link = movie.get_by_role("link", name="Open saved link for Example Movie")
                expect(saved_link).to_have_attribute("href", "https://example.org/movie")
                expect(saved_link).to_have_attribute("target", "_blank")
                expect(saved_link).to_have_attribute("rel", "noopener noreferrer")
                saved_link.click()
                expect(page.locator("#stat-activity")).to_have_text("2")

                page.get_by_role("button", name="Add title").click()
                page.locator("#entry-title").fill("Official Help")
                page.locator("#entry-kind").select_option("bookmark")
                page.locator("#entry-link").fill("https://example.org/help")
                page.get_by_role("button", name="Save title").click()
                page.get_by_role("button", name="Bookmarks", exact=True).click()
                bookmark = page.locator(".library-card").filter(has_text="Official Help")
                expect(bookmark).to_be_visible()
                expect(bookmark.get_by_role("button", name="Mark watched")).to_have_count(0)
                bookmark.get_by_role("button", name="Edit").click()
                expect(page.get_by_role("dialog", name="Edit saved title")).to_be_visible()
                page.locator("#entry-title").fill("Official Help Center")
                page.get_by_role("button", name="Save title").click()
                expect(page.locator(".library-card").filter(has_text="Official Help Center")).to_be_visible()

                # Export must produce the native-compatible schema and preserve favorites.
                with page.expect_download() as download_info:
                    page.get_by_role("button", name="Export JSON").click()
                download = download_info.value
                backup_path = download.path()
                backup = json.loads(Path(backup_path).read_text(encoding="utf-8"))
                assert backup["schemaVersion"] == 1
                assert len(backup["items"]) == 2
                assert len(backup["events"]) == 2
                assert backup["webExtension"]["schemaVersion"] == 1
                assert len(backup["webExtension"]["favoritePlatformIDs"]) == 1
                assert all(isinstance(item["createdAt"], (int, float)) for item in backup["items"])
                movie_backup = next(item for item in backup["items"] if item["title"] == "Example Movie")
                assert movie_backup["watchedAt"] is not None

                # Delete the movie, then restore only the missing entry and its activity.
                page.get_by_role("button", name="Watched", exact=True).click()
                movie = page.locator(".library-card").filter(has_text="Example Movie")
                page.once("dialog", lambda dialog: dialog.accept())
                movie.get_by_role("button", name="Delete").click()
                expect(page.locator("#stat-watched")).to_have_text("0")
                expect(page.locator("#stat-activity")).to_have_text("0")
                page.get_by_role("link", name="Home", exact=True).click()
                page.get_by_role("button", name="Favorite Netflix").click()
                expect(page.get_by_role("button", name="Favorite Netflix")).to_have_attribute("aria-pressed", "false")
                page.get_by_role("link", name="My library", exact=True).click()
                page.locator("#backup-file").set_input_files({
                    "name": "watchvane-backup.json",
                    "mimeType": "application/json",
                    "buffer": json.dumps(backup).encode("utf-8")
                })
                import_dialog = page.get_by_role("dialog", name="Restore your backup")
                expect(import_dialog).to_be_visible()
                expect(page.locator("#import-summary")).to_contain_text("1 new entries, 2 activity entries and 1 provider favorites")
                page.get_by_role("button", name="Import new entries").click()
                expect(page.locator("#stat-watched")).to_have_text("1")
                expect(page.locator("#stat-bookmarks")).to_have_text("1")
                expect(page.locator("#stat-activity")).to_have_text("2")
                page.get_by_role("button", name="Watched", exact=True).click()
                expect(page.locator(".library-card").filter(has_text="Example Movie")).to_be_visible()
                page.get_by_role("link", name="Home", exact=True).click()
                expect(page.get_by_role("button", name="Favorite Netflix")).to_have_attribute("aria-pressed", "true")

                # Re-import is idempotent and malformed data never mutates local state.
                page.get_by_role("link", name="My library", exact=True).click()
                page.locator("#backup-file").set_input_files({
                    "name": "duplicate-backup.json",
                    "mimeType": "application/json",
                    "buffer": json.dumps(backup).encode("utf-8")
                })
                expect(page.locator("#import-summary")).to_contain_text("0 new entries, 0 activity entries and 0 provider favorites")
                expect(page.get_by_role("button", name="Import new entries")).to_be_disabled()
                page.get_by_role("button", name="Cancel").click()
                before = [page.locator("#stat-watchlist").inner_text(), page.locator("#stat-watched").inner_text(),
                          page.locator("#stat-bookmarks").inner_text(), page.locator("#stat-activity").inner_text()]
                page.locator("#backup-file").set_input_files({
                    "name": "invalid-backup.json",
                    "mimeType": "application/json",
                    "buffer": b'{"schemaVersion":99,"items":[],"events":[]}'
                })
                expect(page.locator("#library-error")).to_be_visible()
                after = [page.locator("#stat-watchlist").inner_text(), page.locator("#stat-watched").inner_text(),
                         page.locator("#stat-bookmarks").inner_text(), page.locator("#stat-activity").inner_text()]
                assert before == after

                # Clearing activity preserves watched state.
                page.get_by_role("button", name="History", exact=True).click()
                expect(page.locator("#library-history .history-entry")).to_have_count(2)
                page.once("dialog", lambda dialog: dialog.accept())
                page.get_by_role("button", name="Clear activity").click()
                expect(page.locator("#stat-activity")).to_have_text("0")
                page.get_by_role("button", name="Watched", exact=True).click()
                expect(page.locator("#stat-watched")).to_have_text("1")
                expect(page.locator(".library-card").filter(has_text="Example Movie")).to_be_visible()

                # Custom links are separate, local, and never fetched during management.
                page.get_by_role("link", name="My platforms", exact=True).click()
                expect(page.get_by_role("heading", name="Your own collection.")).to_be_visible()
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (engine, scheme, width)
                page.get_by_label("Platform name").fill("Custom Stream")
                page.get_by_label("Website URL").fill("https://stream.example.com/?token=secret")
                page.get_by_role("button", name="Add custom platform").click()
                expect(page.locator("#custom-error")).to_contain_text("HTTPS")
                page.get_by_label("Website URL").fill("https://stream.example.com")
                page.get_by_role("button", name="Add custom platform").click()
                expect(page.locator(".custom-card h3")).to_have_text("Custom Stream")
                expect(page.locator(".custom-card a")).to_have_attribute("href", "https://stream.example.com/")
                page.reload()
                expect(page.locator(".custom-card h3")).to_have_text("Custom Stream")
                page.get_by_role("button", name="Edit Custom Stream").click()
                page.get_by_label("Platform name").fill("Edited Stream")
                page.get_by_role("button", name="Save custom platform").click()
                expect(page.locator(".custom-card h3")).to_have_text("Edited Stream")
                page.get_by_label("Platform name").fill("Duplicate")
                page.get_by_label("Website URL").fill("https://stream.example.com/")
                page.get_by_role("button", name="Add custom platform").click()
                expect(page.locator("#custom-error")).to_contain_text("Duplicate")
                expect(page.locator(".custom-card")).to_have_count(1)
                # Settings exports a fresh, consistent snapshot, not stale UI state.
                page.get_by_role("link", name="Settings", exact=True).click()
                expect(page.get_by_role("heading", name="Settings.")).to_be_visible()
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (engine, scheme, width)
                    expect(page.get_by_role("button", name="Clear all personal data")).to_be_visible()
                page.get_by_label("Saved genres").fill("Drama, Comedy")
                page.get_by_label("Saved languages").fill("English")
                page.get_by_role("button", name="Save discovery preferences").click()
                expect(page.locator("#settings-status")).to_contain_text("preferences saved")
                page.reload()
                expect(page.get_by_label("Saved genres")).to_have_value("Drama, Comedy")
                expect(page.get_by_label("Saved languages")).to_have_value("English")
                with page.expect_download() as settings_download:
                    page.get_by_role("button", name="Export personal data").click()
                exported = json.loads(Path(settings_download.value.path()).read_text())
                assert len(exported["items"]) == 2
                assert exported["events"] == []
                assert len(exported["webExtension"]["favoritePlatformIDs"]) == 1
                assert exported["webExtension"]["discoveryPreferences"] == {"genres": ["Drama", "Comedy"], "languages": ["English"]}
                assert exported["webExtension"]["customPlatforms"][0]["name"] == "Edited Stream"

                # Cancel is non-destructive. Incorrect confirmation cannot submit.
                page.get_by_role("button", name="Clear all personal data").click()
                reset = page.get_by_role("dialog", name="Clear all personal data?")
                expect(reset).to_be_visible()
                expect(page.get_by_role("button", name="Delete personal data")).to_be_disabled()
                page.get_by_label("Confirmation", exact=True).fill("delete")
                expect(page.get_by_role("button", name="Delete personal data")).to_be_disabled()
                page.get_by_role("button", name="Cancel").click()
                expect(reset).to_be_hidden()
                page.get_by_role("link", name="My library", exact=True).click()
                expect(page.locator("#stat-watched")).to_have_text("1")
                expect(page.locator("#stat-bookmarks")).to_have_text("1")

                # A synchronous failure in the second clear must roll back the first clear.
                page.get_by_role("link", name="Settings", exact=True).click()
                page.evaluate("""() => {
                  const original = IDBObjectStore.prototype.clear;
                  IDBObjectStore.prototype.clear = function () {
                    if (this.name === 'customPlatforms') throw new Error('Injected clear failure');
                    return original.call(this);
                  };
                  window.restoreClearForTest = () => { IDBObjectStore.prototype.clear = original; };
                }""")
                page.get_by_role("button", name="Clear all personal data").click()
                page.get_by_label("Confirmation", exact=True).fill("DELETE")
                page.get_by_role("button", name="Delete personal data").click()
                expect(page.locator("#reset-error")).to_contain_text("No partial deletion")
                page.evaluate("window.restoreClearForTest()")
                page.get_by_role("button", name="Cancel").click()
                page.reload()
                page.get_by_role("link", name="Favorites", exact=True).click()
                expect(page.locator(".platform-card")).to_have_count(1)
                expect(page.locator(".platform-card h3")).to_have_text("Netflix")
                page.get_by_role("link", name="My library", exact=True).click()
                expect(page.locator("#stat-watched")).to_have_text("1")
                expect(page.locator("#stat-bookmarks")).to_have_text("1")

                # Confirm deletion, reload, and verify that the bundled directory remains intact.
                page.get_by_role("link", name="Settings", exact=True).click()
                expect(page.get_by_label("Saved genres")).to_have_value("Drama, Comedy")
                page.get_by_role("link", name="My platforms", exact=True).click()
                expect(page.locator(".custom-card h3")).to_have_text("Edited Stream")
                page.get_by_role("link", name="Settings", exact=True).click()
                page.get_by_role("button", name="Clear all personal data").click()
                page.get_by_label("Confirmation", exact=True).fill("DELETE")
                page.get_by_role("button", name="Delete personal data").click()
                expect(page.locator("#settings-status")).to_contain_text("have been deleted")
                page.reload()
                expect(page.get_by_label("Saved genres")).to_have_value("")
                expect(page.get_by_label("Saved languages")).to_have_value("")
                page.get_by_role("link", name="My platforms", exact=True).click()
                expect(page.locator(".custom-card")).to_have_count(0)
                page.get_by_role("link", name="My library", exact=True).click()
                for stat in ("watchlist", "watched", "bookmarks", "activity"):
                    expect(page.locator("#stat-" + stat)).to_have_text("0")
                page.get_by_role("link", name="Favorites", exact=True).click()
                expect(page.locator(".platform-card")).to_have_count(0)
                page.get_by_role("link", name="Home", exact=True).click()
                expect(page.locator(".platform-card")).to_have_count(9)

                # Discovery remains opt-in, uses a mocked CORS endpoint, and saves locally.
                assert not discovery_requests
                page.get_by_role("link", name="Discover", exact=True).click()
                expect(page.get_by_role("heading", name="Find your next show.")).to_be_visible()
                assert not discovery_requests
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
                page.get_by_label("Show name").fill("Example")
                assert not discovery_requests
                page.get_by_role("button", name="Search shows").click()
                expect(page.locator(".show-card h3")).to_have_text(["Example Show", "Example Comedy"])
                page.get_by_role("button", name="Personalize results").click()
                expect(page.locator(".show-card")).to_have_count(0)
                expect(page.locator("#recommend-status")).to_contain_text("Select a preferred")
                page.get_by_role("combobox", name="Preferred genre").select_option("Comedy")
                page.get_by_role("combobox", name="Preferred language").select_option("English")
                expect(page.locator(".show-card h3")).to_have_text(["Example Comedy", "Example Show"])
                expect(page.locator(".show-card").first).to_contain_text("Genre: Comedy")
                expect(page.locator(".show-card").nth(1)).to_contain_text("Language: English")
                assert len(discovery_requests) == 1
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (engine, scheme, width)
                page.get_by_role("button", name="Personalize results").click()
                expect(page.locator(".show-card h3")).to_have_text(["Example Show", "Example Comedy"])
                genre = page.get_by_role("combobox", name="Genre", exact=True)
                language = page.get_by_role("combobox", name="Language", exact=True)
                expect(genre).to_be_visible()
                expect(language).to_be_visible()
                genre.select_option("Drama")
                expect(page.locator(".show-card h3")).to_have_text("Example Show")
                expect(page.locator(".show-card a")).to_have_attribute("href", "https://www.tvmaze.com/shows/12")
                language.select_option("French")
                expect(page.locator(".show-card")).to_have_count(0)
                expect(page.locator("#show-count")).to_have_text("0 matching shows")
                genre.select_option("")
                expect(page.locator(".show-card h3")).to_have_text("Example Comedy")
                language.select_option("English")
                expect(page.locator(".show-card h3")).to_have_text("Example Show")
                page.get_by_role("button", name="Save to library").click()
                expect(page.get_by_role("button", name="Saved to library")).to_be_disabled()
                page.get_by_role("link", name="My library", exact=True).click()
                expect(page.locator("#stat-watchlist")).to_have_text("1")
                expect(page.locator(".library-card h3")).to_have_text("Example Show")
                page.reload()
                expect(page.locator(".library-card h3")).to_have_text("Example Show")
                page.get_by_role("link", name="Discover", exact=True).click()
                page.get_by_label("Show name").fill("Example")
                page.get_by_role("button", name="Search shows").click()
                expect(page.locator(".show-card h3")).to_have_text(["Example Show", "Example Comedy"])
                expect(page.locator(".show-card").filter(has_text="Example Show").get_by_role("button", name="Saved to library")).to_be_disabled()
                page.get_by_role("combobox", name="Preferred genre").select_option("Drama")
                page.get_by_role("button", name="Personalize results").click()
                expect(page.locator(".show-card")).to_have_count(0)
                expect(page.locator("#recommend-status")).to_contain_text("No unsaved shows")
                page.get_by_role("combobox", name="Preferred language").select_option("French")
                expect(page.locator(".show-card h3")).to_have_text("Example Comedy")
                assert len(discovery_requests) == 2
                page.get_by_role("link", name="Home", exact=True).click()
                page.get_by_role("link", name="Discover", exact=True).click()
                expect(page.locator(".show-card")).to_have_count(0)
                expect(page.locator("#recommend-panel")).to_be_hidden()
                page.get_by_label("Show name").fill("Example")
                page.get_by_role("button", name="Search shows").click()
                expect(page.locator(".show-card h3")).to_have_text(["Example Show", "Example Comedy"])
                assert len(discovery_requests) == 2
                expect(page.get_by_role("checkbox", name="Use saved discovery preferences")).to_be_disabled()
                expect(page.get_by_role("button", name="Personalize results")).to_have_attribute("aria-pressed", "false")
                expect(page.get_by_role("combobox", name="Preferred genre")).to_have_value("")
                expect(page.get_by_role("combobox", name="Preferred language")).to_have_value("")
                assert not movie_requests
                page.get_by_role("link", name="Discover movies").click()
                expect(page.get_by_role("heading", name="Find your next movie.")).to_be_visible()
                assert not movie_requests
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
                page.get_by_label("Movie title").fill("Example Film")
                assert not movie_requests
                page.get_by_role("button", name="Search movies").click()
                expect(page.locator(".movie-card h3")).to_have_text("Example Film")
                expect(page.locator(".movie-card a")).to_have_attribute("href", "https://www.wikidata.org/wiki/Q12")
                page.get_by_role("button", name="Save to library").click()
                expect(page.get_by_role("button", name="Saved to library")).to_be_disabled()
                page.get_by_role("link", name="My library", exact=True).click()
                expect(page.locator("#stat-watchlist")).to_have_text("2")
                page.reload()
                expect(page.locator(".library-card").filter(has_text="Example Film")).to_be_visible()
                assert len(movie_requests) == 2
                assert not schedule_requests
                page.get_by_role("link", name="Schedules", exact=True).click()
                expect(page.get_by_role("heading", name="What is on?")).to_be_visible()
                assert not schedule_requests
                for width in (320, 375, 768, 1024, 1440):
                    page.set_viewport_size({"width": width, "height": 900})
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (engine, scheme, width)
                page.locator("#schedule-date").fill("2024-02-29")
                page.get_by_role("combobox", name="Country", exact=True).select_option("GB")
                page.get_by_role("button", name="Load schedule").click()
                expect(page.locator(".schedule-card")).to_have_count(2)
                expect(page.locator(".schedule-card").filter(has_text="Example Show").get_by_role("button", name="Saved to library")).to_be_disabled()
                page.locator(".schedule-card").filter(has_text="Schedule Show").get_by_role("button", name="Save to library").click()
                expect(page.locator(".schedule-card").filter(has_text="Schedule Show").get_by_role("button", name="Saved to library")).to_be_disabled()
                page.get_by_role("combobox", name="Schedule type").select_option("global")
                expect(page.get_by_role("combobox", name="Country", exact=True)).to_be_disabled()
                page.wait_for_timeout(1100)
                page.get_by_role("button", name="Load schedule").click()
                expect(page.locator(".schedule-card")).to_have_count(1)
                expect(page.locator(".schedule-card")).to_contain_text("Time not listed")
                assert schedule_requests == [("/schedule", {"date": ["2024-02-29"], "country": ["GB"]}), ("/schedule/web", {"date": ["2024-02-29"], "country": [""]})]
                page.get_by_role("link", name="My library", exact=True).click()
                expect(page.locator("#stat-watchlist")).to_have_text("3")
                page.reload()
                expect(page.locator(".library-card").filter(has_text="Schedule Show")).to_be_visible()
                # A preferences-only backup can be restored, without changing library data.
                prefs_only = {"schemaVersion": 1, "items": [], "events": [], "webExtension": {"schemaVersion": 1, "favoritePlatformIDs": [], "discoveryPreferences": {"genres": ["Comedy"], "languages": ["French"]}}}
                page.locator("#backup-file").set_input_files({"name": "prefs.json", "mimeType": "application/json", "buffer": json.dumps(prefs_only).encode()})
                expect(page.locator("#import-summary")).to_contain_text("Saved discovery preferences will be restored")
                page.locator("#confirm-import").click()
                expect(page.locator("#library-status")).to_contain_text("Discovery preferences restored")
                expect(page.locator("#stat-watchlist")).to_have_text("3")
                page.get_by_role("link", name="Settings", exact=True).click()
                expect(page.get_by_label("Saved genres")).to_have_value("Comedy")
                page.get_by_role("link", name="Discover", exact=True).click()
                page.get_by_label("Show name").fill("Example")
                page.get_by_role("button", name="Search shows").click()
                expect(page.locator(".show-card")).to_have_count(2)
                page.get_by_role("checkbox", name="Use saved discovery preferences").check()
                page.get_by_role("button", name="Personalize results").click()
                expect(page.locator(".show-card h3")).to_have_text("Example Comedy")
                expect(page.locator(".recommend-reason")).to_contain_text("Genre: Comedy")
                assert len(discovery_requests) == 3
                page.get_by_role("link", name="My library", exact=True).click()
                custom_only = {"schemaVersion": 1, "items": [], "events": [], "webExtension": {"schemaVersion": 1, "favoritePlatformIDs": [], "customPlatforms": exported["webExtension"]["customPlatforms"]}}
                page.locator("#backup-file").set_input_files({"name": "custom.json", "mimeType": "application/json", "buffer": json.dumps(custom_only).encode()})
                expect(page.locator("#import-summary")).to_contain_text("1 custom platforms will be restored")
                page.locator("#confirm-import").click()
                expect(page.locator("#library-status")).to_contain_text("Restored 1 custom platforms")
                page.get_by_role("link", name="My platforms", exact=True).click()
                expect(page.locator(".custom-card h3")).to_have_text("Edited Stream")
                page.once("dialog", lambda dialog: dialog.accept())
                page.get_by_role("button", name="Delete Edited Stream").click()
                expect(page.locator(".custom-card")).to_have_count(0)
                page.reload()
                expect(page.locator(".custom-card")).to_have_count(0)

                assert not errors, errors
                assert not outside, outside
                assert intentional_external == ["https://example.org/movie"], intentional_external

                # Screenshot capture is isolated from functional CSP/console assertions.
                capture = context.new_page()
                capture_errors, capture_console = [], []
                capture.on("pageerror", lambda error: capture_errors.append(str(error)))
                capture.on("console", lambda message: capture_console.append(message.text) if message.type == "error" else None)
                capture.goto(origin + "/")
                expect(capture.locator(".platform-card")).to_have_count(9)
                assert not capture_errors and not capture_console, (capture_errors, capture_console)
                for width in (375, 1440):
                    capture.set_viewport_size({"width": width, "height": 900})
                    assert capture.evaluate("document.documentElement.scrollWidth <= innerWidth"), (engine, scheme, width)
                    capture.screenshot(path=str(ARTIFACTS / f"{engine}-{scheme}-{width}.png"), full_page=True, caret="initial")
                known = "Refused to apply a stylesheet because its hash, its nonce, or 'unsafe-inline' does not appear in the style-src directive of the Content Security Policy."
                assert not capture_errors, capture_errors
                assert all(engine == "webkit" and message == known for message in capture_console), capture_console
                capture.close()
                context.close()
                print(f"{engine} {scheme}: responsive directory, library, backup, privacy and persistence passed")

            # Verify the version 1 favorites store survives the IndexedDB v4 upgrade.
            legacy = browser.new_context()
            seed = legacy.new_page()
            seed.goto(origin + "/favicon.svg")
            netflix_id = seed.evaluate("""async () => {
              const catalogue = await fetch('/catalogue.json').then((r) => r.json());
              const id = catalogue.platforms.find((item) => item.name === 'Netflix').id;
              await new Promise((resolve, reject) => {
                const request = indexedDB.open('watchvane-web', 1);
                request.onupgradeneeded = () => request.result.createObjectStore('favorites');
                request.onerror = () => reject(request.error);
                request.onsuccess = () => {
                  const db = request.result;
                  const tx = db.transaction('favorites', 'readwrite');
                  tx.objectStore('favorites').put(true, id);
                  tx.oncomplete = () => { db.close(); resolve(); };
                  tx.onerror = () => reject(tx.error);
                };
              });
              return id;
            }""")
            seed.goto(origin + "/")
            expect(seed.locator(".platform-card")).to_have_count(9)
            seed.get_by_role("link", name="Favorites", exact=True).click()
            expect(seed.locator(".platform-card")).to_have_count(1)
            expect(seed.locator(".platform-card h3")).to_have_text("Netflix")
            assert netflix_id
            legacy.close()

            # Explicit storage failure remains visible and disables data-changing actions.
            context = browser.new_context()
            page = context.new_page()
            page.add_init_script("Object.defineProperty(window, 'indexedDB', { get: () => undefined })")
            page.goto(origin + "/")
            expect(page.locator(".platform-card")).to_have_count(9)
            expect(page.locator("#storage-status")).to_be_visible()
            expect(page.get_by_role("button", name="Favorite Netflix")).to_be_disabled()
            page.get_by_role("link", name="My library", exact=True).click()
            expect(page.locator("#library-status")).to_be_visible()
            expect(page.get_by_role("button", name="Add title")).to_be_disabled()
            expect(page.get_by_role("button", name="Export JSON")).to_be_disabled()
            page.get_by_role("link", name="Settings", exact=True).click()
            expect(page.locator("#storage-details")).to_contain_text("unavailable")
            expect(page.get_by_role("button", name="Export personal data")).to_be_disabled()
            expect(page.get_by_role("button", name="Clear all personal data")).to_be_disabled()
            context.close()
            browser.close()
finally:
    server.shutdown()
    server.server_close()
