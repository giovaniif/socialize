import SwiftUI
import WebKit
import Combine

/// Search runs in its own history stack. Only the website session is shared.
@MainActor
final class ProfileSearchSession: NSObject, ObservableObject, WKNavigationDelegate {
    let platform: SocialPlatformID
    let page: WKWebView
    @Published var busy = false
    @Published var error: String?
    @Published var showingProfile = false
    @Published var submitted = ""
    private var observations = Set<AnyCancellable>()
    private var pending: Task<Void, Never>?
    private let blockReels: Bool
    private let blockExplore: Bool

    init(platform: SocialPlatformID, settings: FilterSettings) {
        self.platform = platform
        blockReels = settings.blockReelsAndExplore
        blockExplore = settings.xBlockExploreAndGrok
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        configuration.applicationNameForUserAgent = InstagramScriptLoader.safariApplicationName
        configuration.allowsInlineMediaPlayback = true
        let scripts = platform == .instagram
            ? InstagramScriptLoader.makeUserScripts(configJSON: settings.scriptConfigJSON(for: .profile, searching: true))
            : XScriptLoader.makeUserScripts(configJSON: settings.xScriptConfigJSON(for: .profile, searching: true))
        scripts.forEach(configuration.userContentController.addUserScript)
        page = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        page.navigationDelegate = self
        page.allowsBackForwardNavigationGestures = true
        page.scrollView.keyboardDismissMode = .onDrag
        page.publisher(for: \.url).receive(on: RunLoop.main).sink { [weak self] url in
            guard let self, let url else { return }
            guard !submitted.isEmpty else { return }
            let results = Self.isResults(url, platform: platform)
            // Instagram recreates an empty search field on history navigation.
            if showingProfile && results && platform == .instagram && !submitted.hasPrefix("@") {
                enterInstagramQuery(submitted)
            }
            showingProfile = !results
        }.store(in: &observations)
    }

    nonisolated static func profileURL(_ input: String, platform: SocialPlatformID) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("@") else { return nil }
        let name = String(text.dropFirst())
        let path = "/" + name
        guard !name.contains("/") else { return nil }
        switch platform {
        case .instagram:
            guard InstagramWebViewStore.isValidProfilePath(path), !name.hasPrefix("."),
                  !name.hasSuffix("."), !name.contains("..") else { return nil }
            return URL(string: "https://www.instagram.com" + path + "/")
        case .x:
            guard name.count <= 15, XWebViewStore.isValidProfilePath(path) else { return nil }
            return URL(string: "https://x.com" + path)
        }
    }

    nonisolated static func resultsURL(_ query: String, platform: SocialPlatformID) -> URL {
        if platform == .instagram { return URL(string: "https://www.instagram.com/explore/search/")! }
        var parts = URLComponents(string: "https://x.com/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "f", value: "user")]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    nonisolated static func isResults(_ url: URL, platform: SocialPlatformID) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil else { return false }
        if platform == .instagram {
            return url.host == "www.instagram.com" && url.path == "/explore/search" && url.query == nil
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return url.host == "x.com" && url.path == "/search" &&
            items.filter { $0.name == "f" }.map(\.value) == ["user"]
    }

    func search(_ input: String) {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        pending?.cancel()
        error = nil
        submitted = term
        busy = true
        if term.hasPrefix("@") {
            guard let profile = Self.profileURL(term, platform: platform) else {
                busy = false
                error = "Check the username or search by name without @."
                return
            }
            page.load(URLRequest(url: profile))
            return
        }
        let results = Self.resultsURL(term, platform: platform)
        if platform == .x || page.url != results || page.isLoading {
            page.load(URLRequest(url: results))
        }
        if platform == .instagram { enterInstagramQuery(term) }
    }

    private func enterInstagramQuery(_ term: String) {
        pending?.cancel()
        busy = true
        pending = Task { [weak self] in
            for _ in 0..<65 {
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, let self else { return }
                guard let url = page.url, Self.isResults(url, platform: .instagram) else { continue }
                let ready = try? await page.callAsyncJavaScript(Self.enterQuery,
                    arguments: ["term": term], in: nil, contentWorld: .page)
                guard !Task.isCancelled else { return }
                if ready as? Bool == true {
                    try? await Task.sleep(for: .milliseconds(420))
                    if !Task.isCancelled { busy = false }
                    return
                }
            }
            self?.busy = false
            self?.error = "Instagram search could not load. Try again or enter an @username."
        }
    }

    // Use the same search field as the mobile website. Never interpolate user input into JavaScript.
    static let enterQuery = """
        if (location.origin !== "https://www.instagram.com" || !/^\\/explore\\/search\\/?$/.test(location.pathname)) return false;
        const input = document.querySelector('input[type="search"]');
        if (!input || document.readyState === "loading") return false;
        if (input.value === term) return true;
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, term);
        input.dispatchEvent(new Event("input", {bubbles:true}));
        window.scrollTo(0,0);
        return true;
        """

    func back() {
        if submitted.hasPrefix("@"), page.url == Self.profileURL(submitted, platform: platform) {
            reset()
        } else if page.canGoBack {
            if platform == .instagram, let destination = page.backForwardList.backItem?.url,
               Self.isResults(destination, platform: platform) { busy = true }
            page.goBack()
        } else {
            reset()
        }
    }

    func reset() {
        pending?.cancel()
        page.stopLoading()
        page.pauseAllMediaPlayback()
        error = nil
        busy = false
        showingProfile = false
        submitted = ""
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false, let url = action.request.url else {
            decisionHandler(.allow)
            return
        }
        guard url.scheme == "https", platform.owns(host: url.host ?? "") else {
            decisionHandler(.cancel)
            return
        }
        if Self.isResults(url, platform: platform) {
            decisionHandler(.allow)
            return
        }
        let allow: Bool
        if platform == .instagram {
            let options = InstagramURLPolicy.Options(blockReelsAndExplore: blockReels)
            allow = InstagramURLPolicy.evaluate(url: url, tab: .profile, options: options) == .allow
        } else {
            allow = url.path != "/search" && XURLPolicy.evaluate(url: url, options: .init(blockExploreAndGrok: blockExplore)) == .allow
        }
        decisionHandler(allow ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if platform == .x || submitted.hasPrefix("@") { busy = false }
        if platform == .instagram, let url = webView.url, !Self.isResults(url, platform: platform) {
            pending?.cancel()
            busy = false
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError failure: Error) {
        if (failure as NSError).code == NSURLErrorCancelled { return }
        pending?.cancel()
        busy = false
        error = failure.localizedDescription
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError failure: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: failure)
    }
}

private struct SearchPage: UIViewRepresentable {
    let page: WKWebView
    func makeUIView(context: Context) -> WKWebView { page }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

struct ProfileSearchView: View {
    @StateObject private var session: ProfileSearchSession
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @FocusState private var editing: Bool

    init(platform: SocialPlatformID, settings: FilterSettings) {
        _session = StateObject(wrappedValue: ProfileSearchSession(platform: platform, settings: settings))
    }

    private func submit() {
        editing = false
        session.search(input)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if session.showingProfile {
                    Button { session.back() } label: {
                        Image(systemName: "chevron.left").frame(width: 40, height: 44)
                    }.accessibilityLabel("Back to search")
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Name or @username", text: $input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($editing).submitLabel(.search)
                        .onSubmit(submit)
                    if !input.isEmpty {
                        Button {
                            input = ""
                            session.reset()
                            editing = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(Color(.secondarySystemBackground), in: Capsule())
                Button("Done") { dismiss() }.frame(minHeight: 44)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            ZStack {
                SearchPage(page: session.page)
                    .opacity(session.submitted.isEmpty || session.error != nil || session.busy ? 0 : 1)
                    .accessibilityHidden(session.submitted.isEmpty || session.busy || session.error != nil)
                if session.busy {
                    ProgressView("Searching \(session.platform.displayName)…")
                } else if let error = session.error {
                    ContentUnavailableView {
                        Label("Search unavailable", systemImage: "magnifyingglass")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try again", action: submit)
                    }
                } else if session.submitted.isEmpty {
                    ContentUnavailableView {
                        Label("Search \(session.platform.displayName)", systemImage: "person.2")
                    } description: {
                        Text("Search by name or open a profile directly with @username.")
                    } actions: {
                        if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Search", action: submit).buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
        .background(Color(.systemBackground))
        .onAppear { editing = true }
        .onDisappear { session.reset() }
    }
}
