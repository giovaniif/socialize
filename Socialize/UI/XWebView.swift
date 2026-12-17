import SwiftUI
import WebKit

struct XWebView: UIViewRepresentable {
    let tab: XTab
    @ObservedObject var store: XWebViewStore

    func makeUIView(context: Context) -> WKWebView {
        store.webView(for: tab)
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct XLoginWebView: UIViewRepresentable {
    @ObservedObject var store: XWebViewStore

    func makeUIView(context: Context) -> WKWebView {
        store.makeLoginWebView()
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Hosts an OAuth child popup WKWebView (Google / Apple Sign-In) with `window.opener` preserved.
struct WebViewPopupHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
