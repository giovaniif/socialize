import SwiftUI
import WebKit
import Combine

/// A separate, temporary browsing session. No social cookies or message bridges.
@MainActor
final class BrowserSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let page: WKWebView
    @Published var error: String?
    @Published var address = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loading = false
    @Published var hideVideos = true { didSet { applyFilters() } }
    @Published var hideImages = false { didSet { applyFilters() } }
    private var observations = Set<AnyCancellable>()

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsInlineMediaPlayback = true
        page = WKWebView(frame: .zero, configuration: config)
        super.init()
        page.isOpaque = false
        page.backgroundColor = .systemBackground
        page.scrollView.backgroundColor = .systemBackground
        page.navigationDelegate = self
        page.uiDelegate = self
        page.allowsBackForwardNavigationGestures = true
        page.publisher(for: \.url).receive(on: RunLoop.main).sink { [weak self] url in
            self?.address = url?.absoluteString ?? ""
        }.store(in: &observations)
        page.publisher(for: \.canGoBack).receive(on: RunLoop.main).assign(to: &$canGoBack)
        page.publisher(for: \.canGoForward).receive(on: RunLoop.main).assign(to: &$canGoForward)
        page.publisher(for: \.isLoading).receive(on: RunLoop.main).assign(to: &$loading)
        applyFilters()
    }

    nonisolated static func destination(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\\") else { return nil }
        let target = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: target), url.scheme?.lowercased() == "https",
              let host = url.host, host.contains("."), !host.hasPrefix("."),
              !host.contains(" "), url.user == nil, url.password == nil else { return nil }
        return url
    }

    func visit(_ text: String) {
        guard let url = Self.destination(text) else {
            error = "Enter a website address, such as example.org."
            return
        }
        error = nil
        page.load(URLRequest(url: url))
    }

    private func applyFilters() {
        let css = (hideVideos ? "video {display:none!important}" : "") +
                  (hideImages ? "picture,img {display:none!important}" : "")
        let script = """
        (() => {
          let style = document.getElementById('socialize-reading-style');
          if (!style) {
            style = document.createElement('style');
            style.id = 'socialize-reading-style';
            (document.head || document.documentElement).appendChild(style);
          }
          style.textContent = '\(css)';
          if (\(hideVideos)) document.querySelectorAll('video').forEach(v => v.pause());
        })()
        """
        let controller = page.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                               forMainFrameOnly: false, in: .defaultClient))
        if page.url != nil {
            page.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
        guard let url = action.request.url, url.scheme?.lowercased() == "https", Self.destination(url.absoluteString) != nil else {
            error = "Only secure web pages can open in this tab."
            decisionHandler(.cancel)
            return
        }
        error = nil
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url, Self.destination(url.absoluteString) != nil {
            webView.load(action.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError failure: Error) {
        if (failure as NSError).code != NSURLErrorCancelled { error = failure.localizedDescription }
    }
}

private struct BrowserPage: UIViewRepresentable {
    let page: WKWebView
    func makeUIView(context: Context) -> WKWebView { page }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        view.stopLoading()
        view.pauseAllMediaPlayback()
    }
}

struct FocusBrowser: View {
    @StateObject private var session = BrowserSession()
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                    TextField("Website address", text: $input)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($editing)
                        .submitLabel(.go)
                        .onSubmit {
                            let requested = input
                            editing = false
                            session.visit(requested)
                        }
                        .onChange(of: editing) { _, editing in
                            if !editing && !session.address.isEmpty { input = session.address }
                        }
                        .onChange(of: session.address) { _, value in
                            if !editing { input = value }
                        }
                    if editing {
                        Button { input = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary).accessibilityLabel("Clear address")
                    } else if !input.isEmpty {
                        Button {
                            if session.loading {
                                session.page.stopLoading()
                            } else if session.page.url != nil {
                                session.page.reload()
                            } else {
                                session.visit(input)
                            }
                        } label: { Image(systemName: session.loading ? "xmark" : "arrow.clockwise") }
                        .accessibilityLabel(session.loading ? "Stop" : "Reload")
                    }
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(Color(.secondarySystemBackground), in: Capsule())
                Button("Done") { dismiss() }.frame(minHeight: 44)
            }
            .padding(.horizontal).padding(.vertical, 8)
            if let error = session.error {
                Text(error).font(.callout).foregroundStyle(.secondary).padding()
            }
            Divider()
            ZStack {
                BrowserPage(page: session.page)
                if session.address.isEmpty && !session.loading {
                    Color(.systemBackground)
                    ScrollView {
                        VStack(spacing: 18) {
                            Image(systemName: "globe.americas.fill").font(.system(size: 46)).foregroundStyle(.tint)
                            Text("Browse the web").font(.title2.bold())
                            Text("Open a link without signing in. This tab uses a separate session that ends when you tap Done.")
                                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            filters
                        }
                        .padding(26).frame(maxWidth: 420)
                        .frame(maxWidth: .infinity)
                    }
                    .defaultScrollAnchor(.center)
                    .scrollBounceBehavior(.basedOnSize)
                }
                if session.loading && session.address.isEmpty { ProgressView() }
            }
            Divider()
            HStack {
                Button { session.page.goBack() } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .disabled(!session.canGoBack).accessibilityLabel("Go back")
                Button { session.page.goForward() } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(!session.canGoForward).accessibilityLabel("Go forward")
                Spacer()
                if let url = URL(string: session.address), !session.address.isEmpty {
                    ShareLink(item: url).labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                Menu { filters } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }.accessibilityLabel("Page filters")
            }.padding(.horizontal)
        }
        .background(Color(.systemBackground))
    }

    private var filters: some View {
        Group {
            Toggle("Hide videos", isOn: $session.hideVideos)
            Toggle("Hide images", isOn: $session.hideImages)
        }
    }
}
