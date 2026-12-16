import SwiftUI
import WebKit

/// Thin UIViewRepresentable wrapper displaying the persistent WKWebView for a given tab.
struct InstagramWebView: UIViewRepresentable {
    let tab: InstagramTab
    @ObservedObject var store: InstagramWebViewStore

    func makeUIView(context: Context) -> WKWebView {
        store.webView(for: tab)
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // State & config updates are pushed directly by InstagramWebViewStore.
    }
}
