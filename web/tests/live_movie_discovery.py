"""Real browser CORS contract using production movie client with maxlag for automated requests."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[2]
server = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(root / "web" / "dist")))
Thread(target=server.serve_forever, daemon=True).start()
try:
    with sync_playwright() as p:
        browser = p.chromium.launch()
        page = browser.new_page()
        page.goto(f"http://127.0.0.1:{server.server_port}/")
        # Do not bypass CORS, remove maxlag, or substitute fixture data when Wikimedia is busy.
        result = page.evaluate("""async () => {
          const { createMovieSearch } = await import('/movies.mjs');
          const search = createMovieSearch({ background: true });
          return await search('Inception');
        }""")
        assert any("inception" in row["title"].lower() for row in result["films"]), result
        browser.close()
        print("Real Wikidata browser CORS and film classification passed.")
finally:
    server.shutdown()
    server.server_close()
