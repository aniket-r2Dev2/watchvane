import SwiftUI
import WebKit

struct BrowserState: Equatable {
    var url: URL?
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var error: String?
}

enum BrowserCommand {
    case back, forward, reload
}

struct WebView: NSViewRepresentable {
    let url: URL
    @Binding var state: BrowserState
    let command: BrowserCommand?
    let commandID: UUID

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        return configuration
    }

    // Only the app's own store. The caller must unmount active embedded
    // views first, so pages cannot immediately recreate their storage.
    @MainActor static func clearWebsiteData(store: WKWebsiteDataStore = .default()) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: Self.makeConfiguration())
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        context.coordinator.load(url, in: view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.requestedURL != url {
            coordinator.load(url, in: view)
        }
        guard coordinator.lastCommandID != commandID else { return }
        coordinator.lastCommandID = commandID
        switch command {
        case .back: if view.canGoBack { view.goBack() }
        case .forward: if view.canGoForward { view.goForward() }
        case .reload:
            if view.url == nil { coordinator.load(url, in: view) }
            else { view.reload() }
        case nil: break
        }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.active = false
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebView
        var requestedURL: URL?
        var lastCommandID: UUID
        var active = true
        private var currentNavigation: WKNavigation?

        init(_ parent: WebView) {
            self.parent = parent
            self.lastCommandID = parent.commandID
        }

        func load(_ url: URL, in view: WKWebView) {
            requestedURL = url
            guard PlatformURL.validated(url.absoluteString) != nil else {
                publish(view, error: "Only HTTPS pages without embedded credentials are supported.")
                return
            }
            currentNavigation = view.load(URLRequest(url: url))
        }

        private func publish(_ view: WKWebView, loading: Bool? = nil, error: String? = nil) {
            let snapshot = BrowserState(url: view.url, canGoBack: view.canGoBack,
                                        canGoForward: view.canGoForward,
                                        isLoading: loading ?? view.isLoading, error: error)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active else { return }
                self.parent.state = snapshot
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, PlatformURL.validated(url.absoluteString) != nil else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            guard let url = response.response.url, PlatformURL.validated(url.absoluteString) != nil,
                  response.canShowMIMEType else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, let url = action.request.url,
               PlatformURL.validated(url.absoluteString) != nil {
                webView.load(action.request)
            }
            return nil
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            currentNavigation = navigation
            publish(webView, loading: true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation === currentNavigation else { return }
            publish(webView, loading: false)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(webView, navigation: navigation, error: error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(webView, navigation: navigation, error: error)
        }

        private func fail(_ view: WKWebView, navigation: WKNavigation?, error: Error) {
            guard navigation === currentNavigation else { return }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                publish(view, loading: false)
                return
            }
            publish(view, loading: false, error: "This page could not be loaded. Retry or open it in your browser.")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            publish(webView, loading: false, error: "The web content process stopped. Please reload.")
        }
    }
}
