import SwiftUI
import WebKit
import UIKit

/// Clean, 100% unmodified WKWebView dedicated solely to Instagram authentication.
/// Zero injected JS, zero CSS overrides, authentic native iOS WebKit User-Agent,
/// so login errors, 2FA, and challenges behave identically to Safari.
struct LoginWebView: UIViewRepresentable {
    @ObservedObject var store: InstagramWebViewStore

    func makeUIView(context: Context) -> WKWebView {
        store.makeLoginWebView()
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
