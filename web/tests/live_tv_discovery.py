"""Exercise the real browser CORS contract through the built application."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from playwright.sync_api import sync_playwright, expect

root = Path(__file__).resolve().parents[2]
server = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(root / "web" / "dist")))
Thread(target=server.serve_forever, daemon=True).start()
try:
    with sync_playwright() as p:
        browser = p.chromium.launch()
        page = browser.new_page()
        page.goto(f"http://127.0.0.1:{server.server_port}/#discovery")
        page.get_by_label("Show name").fill("The Office")
        page.get_by_role("button", name="Search shows").click()
        expect(page.locator(".show-card").first).to_be_visible(timeout=20000)
        assert page.locator(".show-card h3").count() > 0
        assert any("office" in name.lower() for name in page.locator(".show-card h3").all_text_contents())
        browser.close()
        print("Real TVmaze browser CORS search passed.")
finally:
    server.shutdown()
    server.server_close()
