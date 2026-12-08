"""Real browser CORS contracts using TVmaze documented historical schedule dates."""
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
        result = page.evaluate("""async () => {
          const { createScheduleSearch } = await import('/schedule.mjs');
          const country = await createScheduleSearch()({mode:'country',country:'US',date:'2014-12-01'});
          const global = await createScheduleSearch()({mode:'global',date:'2020-05-29'});
          return { country: country.episodes, global: global.episodes };
        }""")
        assert result["country"] and result["global"], result
        assert all(row["stamp"] is None for row in result["global"])
        browser.close()
        print("Real TVmaze country and global schedule browser contracts passed.")
finally:
    server.shutdown()
    server.server_close()
