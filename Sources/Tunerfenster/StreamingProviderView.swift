import AppKit
import SwiftUI
import WebKit

enum StreamingProvider: String, CaseIterable, Identifiable {
    case rtlPlus, magentaTV

    var id: String { rawValue }

    var name: String {
        switch self {
        case .rtlPlus: "RTL+"
        case .magentaTV: "MagentaTV"
        }
    }

    var url: URL {
        switch self {
        case .rtlPlus: URL(string: "https://plus.rtl.de/tv-programm")!
        case .magentaTV: URL(string: "https://www.magenta.tv/")!
        }
    }
}

struct StreamingProviderView: View {
    @ObservedObject private var language = LanguageStore.shared
    @StateObject private var page: StreamingPage

    init(provider: StreamingProvider) {
        _page = StateObject(wrappedValue: StreamingPage(url: provider.url))
    }

    var body: some View {
        EmbeddedStreamingPage(webView: page.webView)
            .frame(minWidth: 640, minHeight: 420)
            .overlay {
                if page.loadFailed {
                    ContentUnavailableView {
                        Label(L10n.text("streamingPageFailed"), systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button(L10n.text("streamingReload")) { page.reload() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { page.webView.goBack() } label: {
                        Label(L10n.text("streamingBack"), systemImage: "chevron.left")
                    }
                    .disabled(!page.canGoBack)
                    .help(L10n.text("streamingBack"))
                    Button { page.reload() } label: {
                        Label(L10n.text("streamingReload"), systemImage: "arrow.clockwise")
                    }
                    .help(L10n.text("streamingReload"))
                }
                ToolbarItem(placement: .principal) {
                    Text(page.host)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .onAppear { page.open() }
            .onDisappear { page.close() }
    }
}

private struct EmbeddedStreamingPage: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ webView: WKWebView, context: Context) {}
}

@MainActor
private final class StreamingPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    let webView: WKWebView
    @Published private(set) var host: String
    @Published private(set) var loadFailed = false
    @Published private(set) var canGoBack = false
    private let startURL: URL
    private var retryURL: URL
    private var popups: [WKWebView: NSWindow] = [:]

    init(url: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.isElementFullscreenEnabled = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        startURL = url
        retryURL = url
        host = url.host ?? ""
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func open() {
        host = startURL.host ?? ""
        retryURL = startURL
        webView.load(URLRequest(url: startURL))
    }

    func reload() {
        if loadFailed || webView.reload() == nil { webView.load(URLRequest(url: retryURL)) }
    }

    func close() {
        for window in Array(popups.values) { window.close() }
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let isMainFrame = action.targetFrame?.isMainFrame ?? true
        if webView === self.webView, action.targetFrame?.isMainFrame == true,
           let url, url.scheme == "https", action.request.httpMethod == "GET" {
            retryURL = url
        }
        decisionHandler(!isMainFrame || Self.allowsNavigation(to: url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === self.webView { loadFailed = false }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let host = webView.url?.host else { return }
        if webView === self.webView {
            self.host = host
            canGoBack = webView.canGoBack
        } else {
            popups[webView]?.title = host
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showLoadFailure(webView, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showLoadFailure(webView, error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { loadFailed = true }
    }

    private func showLoadFailure(_ webView: WKWebView, error: Error) {
        let error = error as NSError
        guard webView === self.webView,
              !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) else { return }
        loadFailed = true
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = action.request.url
        guard Self.allowsNavigation(to: url) else { return nil }
        // Keep window.opener and the provider's login session intact.
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 620),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = url?.host ?? host
        window.contentView = popup
        window.delegate = self
        popups[popup] = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) { popups[webView]?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let popup = window.contentView as? WKWebView else { return }
        popup.stopLoading()
        popups.removeValue(forKey: popup)
    }

    private static func allowsNavigation(to url: URL?) -> Bool {
        url?.scheme == "https" || url?.absoluteString == "about:blank"
    }
}
