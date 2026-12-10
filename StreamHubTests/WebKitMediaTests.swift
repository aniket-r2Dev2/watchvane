import AppKit
import WebKit
import XCTest
@testable import StreamHub

final class WebKitMediaTests: XCTestCase {
    @MainActor
    func testWebsiteDataClearUsesOnlyInjectedStore() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let other = WKWebsiteDataStore.nonPersistent()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "example.org", .path: "/", .name: "privacy-test", .value: "local"
        ]))
        for target in [store, other] {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                target.httpCookieStore.setCookie(cookie) { continuation.resume() }
            }
        }
        func cookies(_ target: WKWebsiteDataStore) async -> [HTTPCookie] {
            await withCheckedContinuation { continuation in
                target.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
            }
        }
        let before = await cookies(store)
        XCTAssertTrue(before.contains { $0.name == "privacy-test" })
        await WebView.clearWebsiteData(store: store)
        let after = await cookies(store)
        let untouched = await cookies(other)
        XCTAssertFalse(after.contains { $0.name == "privacy-test" })
        XCTAssertTrue(untouched.contains { $0.name == "privacy-test" })
    }

    @MainActor
    func testNativeConfigurationAndLocalVideoDecoding() async throws {
        let configuration = WebView.makeConfiguration()
        XCTAssertTrue(configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(configuration.preferences.isElementFullscreenEnabled)
        XCTAssertFalse(configuration.preferences.javaScriptCanOpenWindowsAutomatically)

        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), configuration: configuration)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }

        // Original synthetic 32x32 blue H.264 clip, 1 second, no audio or network.
        let clip = "AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAM2bW9vdgAAAGxtdmhkAAAAAAAAAAAAAAAAAAAD6AAAA+gAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAmF0cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAA+gAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAACAAAAAgAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAPoAAAAAAABAAAAAAHZbWRpYQAAACBtZGhkAAAAAAAAAAAAAAAAAAAoAAAAKABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABhG1pbmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAURzdGJsAAAAuHN0c2QAAAAAAAAAAQAAAKhhdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAACAAIABIAAAASAAAAAAAAAABFUxhdmM2MS4xOS4xMDEgbGlieDI2NAAAAAAAAAAAAAAAGP//AAAALmF2Y0MBQsAK/+EAFmdCwArZCWwEQAAAAwBAAAADAoPEiZIBAAVoy4PLIAAAABBwYXNwAAAAAQAAAAEAAAAUYnRydAAAAAAAABWoAAACCAAAABhzdHRzAAAAAAAAAAEAAAAFAAAIAAAAABRzdHNzAAAAAAAAAAEAAAABAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAAFAAAAAQAAAChzdHN6AAAAAAAAAAAAAAAFAAAAGgAAAAoAAAAKAAAACgAAAAkAAAAUc3RjbwAAAAAAAAABAAADZgAAAGF1ZHRhAAAAWW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALGlsc3QAAAAkqXRvbwAAABxkYXRhAAAAAQAAAABMYXZmNjEuNy4xMDMAAAAIZnJlZQAAAEltZGF0AAAAFmWIhAR8RigADEjHAAFtaOAAIfMnXXgAAAAGQZo4CPlgAAAABkGaVAI+WAAAAAZBmmAQ8sAAAAAFQZqAP8s="
        view.loadHTMLString("""
        <!doctype html><html><body>
        <video id="clip" muted playsinline preload="auto" controls
            src="data:video/mp4;base64,\(clip)"></video>
        </body></html>
        """, baseURL: nil)

        // Verify media is actually decoded, not just that WebKit advertises support.
        var decoded = false
        for _ in 0..<100 {
            if let result = try? await view.evaluateJavaScript("""
                (() => { const v = document.getElementById('clip');
                return !!v && v.readyState >= 2 && v.videoWidth === 32 && v.videoHeight === 32; })()
                """) as? Bool, result {
                decoded = true
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(decoded, "WebKit should decode the local H.264 video")
        guard decoded else { return }
        // Seeking requires actual media data and avoids autoplay/gesture policy dependencies.
        _ = try await view.evaluateJavaScript("document.getElementById('clip').currentTime = 0.6")
        var seeked = false
        for _ in 0..<100 {
            if let result = try? await view.evaluateJavaScript("""
                (() => { const v = document.getElementById('clip');
                return !v.seeking && v.currentTime >= 0.5 && v.readyState >= 2; })()
                """) as? Bool, result {
                seeked = true
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(seeked, "WebKit should seek within the decoded video")
    }
}
