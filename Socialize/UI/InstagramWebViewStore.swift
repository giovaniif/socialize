import Foundation
import Combine
import WebKit
import UIKit
import os

/// Weak bridge preventing WKUserContentController retain cycles.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Dedicated untouched delegate for the login WKWebView so auth flows, 2FA,
/// password error dialogs, and challenges are never altered by Socialite's filters.
private final class LoginNavigationDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var store: InstagramWebViewStore?
    private let logger = Logger(subsystem: "com.socialite.app", category: "Login")

    init(store: InstagramWebViewStore) {
        self.store = store
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "instagram" || scheme == "itms-apps" || scheme == "itms-appss" {
            logger.debug("Blocked external app scheme during login: \(url.host ?? "", privacy: .private)")
            decisionHandler(.cancel)
            return
        }

        if navigationAction.targetFrame?.isMainFrame ?? true {
            logger.debug("Login nav -> \(url.host ?? "", privacy: .private)")
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.store?.refreshAuthState()
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        presentAlert(title: "Instagram", message: message, includeCancel: false) { _ in
            completionHandler()
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        presentAlert(title: "Instagram", message: message, includeCancel: true, completion: completionHandler)
    }

    private func presentAlert(
        title: String,
        message: String,
        includeCancel: Bool,
        completion: @escaping (Bool) -> Void
    ) {
        Task { @MainActor in
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let rootVC = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
                completion(false)
                return
            }
            var presenter = rootVC
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            if includeCancel {
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completion(false) })
            }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completion(true) })
            presenter.present(alert, animated: true)
        }
    }
}

/// Manages authentication state and persistent WKWebView instances per tab sharing one cookie store.
@MainActor
final class InstagramWebViewStore: NSObject, ObservableObject {
    @Published var isAuthenticated: Bool = false
    @Published var isCheckingAuth: Bool = true
    @Published var toastMessage: String?
    @Published private(set) var inboxCount = 0
    @Published var isLoadingByTab: [InstagramTab: Bool] = [:]
    @Published var progressByTab: [InstagramTab: Double] = [:]
    @Published var canGoBackByTab: [InstagramTab: Bool] = [:]
    @Published var currentPathByTab: [InstagramTab: String] = [:]
    @Published var storiesTrayHeight: CGFloat = 176
    @Published var storiesOverlayOpen: Bool = false
    @Published var profilePath: String?
    @Published var loginIsLoading: Bool = false

    private static let profilePathDefaultsKey = "socialite.instagram.profilePath"
    nonisolated private static let reservedProfileSlugs: Set<String> = [
        "", "explore", "reels", "reel", "direct", "stories", "accounts", "create",
        "p", "tv", "discover", "legal", "about", "developer", "privacy",
        "notifications", "activity", "inbox", "settings", "saved", "tagged",
        "archive", "nametag", "your_activity", "help", "terms", "web", "lite",
        "download", "press", "jobs", "api", "ads", "meta", "threads", "locations",
        "session", "sessions", "security", "challenge", "checkpoint", "login", "fxcal"
    ]

    enum StoryRecovery { case refreshing, unavailable }
    @Published private(set) var storyRecovery: StoryRecovery?
    private var retryStoryName: String?
    private var storyRetry: Task<Void, Never>?

    func dismissStoryRecovery() {
        storyRetry?.cancel()
        storyRetry = nil
        retryStoryName = nil
        storyRecovery = nil
    }

    func retryStory() {
        guard let name = retryStoryName, let view = webViews[.stories], visibleTab == .following else { return }
        storyRetry?.cancel()
        storyRecovery = .refreshing
        view.reloadFromOrigin()
        storyRetry = Task { [weak self, weak view] in
            for _ in 0..<36 {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let view, self?.storyRecovery == .refreshing else { return }
                guard !view.isLoading, view.url?.path == "/" else { continue }
                let opened = try? await view.callAsyncJavaScript(
                    "return window.__SOCIALITE_REOPEN_STORY__?.(name)",
                    arguments: ["name": name], in: nil, contentWorld: .page
                )
                if opened as? Bool == true {
                    // The route can disappear again before Instagram paints a frame.
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, self?.storyRecovery == .refreshing else { return }
                    if view.url?.path.hasPrefix("/stories/") == true {
                        self?.dismissStoryRecovery()
                        return
                    }
                    break
                }
            }
            guard !Task.isCancelled else { return }
            self?.storyRecovery = .unavailable
        }
    }

    private var visibleTab: InstagramTab?
    @Published var loginProgress: Double = 0
    @Published var loginCanGoBack: Bool = false

    let settings: FilterSettings

    private let logger = Logger(subsystem: "com.socialite.app", category: "WebViewStore")
    private var webViews: [InstagramTab: WKWebView] = [:]
    private var observations: [InstagramTab: [NSKeyValueObservation]] = [:]
    private var loginWebView: WKWebView?
    private var loginObservations: [NSKeyValueObservation] = []
    private lazy var loginDelegate = LoginNavigationDelegate(store: self)
    private var toastDismissTask: Task<Void, Never>?
    private var settingsCancellables: Set<AnyCancellable> = []

    init(settings: FilterSettings) {
        self.settings = settings
        let cachedPath = UserDefaults.standard.string(forKey: Self.profilePathDefaultsKey)
        if let cachedPath, Self.isValidProfilePath(cachedPath) {
            self.profilePath = cachedPath
        } else {
            self.profilePath = nil
            UserDefaults.standard.removeObject(forKey: Self.profilePathDefaultsKey)
        }
        super.init()
        observeSettingsChanges()
        WKWebsiteDataStore.default().httpCookieStore.add(self)
        refreshAuthState()
    }

    nonisolated static func isValidProfilePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard !trimmed.isEmpty, !trimmed.contains("/"), !reservedProfileSlugs.contains(trimmed) else {
            return false
        }
        return path.range(of: #"^/[a-zA-Z0-9._]{1,30}/?$"#, options: .regularExpression) != nil
    }

    isolated deinit {
        WKWebsiteDataStore.default().httpCookieStore.remove(self)
    }

    // MARK: - Authentication State

    func refreshAuthState() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let hasSession = cookies.contains { cookie in
                SocialPlatformID.instagram.owns(host: cookie.domain) &&
                cookie.name == "sessionid" &&
                !cookie.value.isEmpty
            }

            Task { @MainActor in
                guard let self else { return }
                let wasAuthenticated = self.isAuthenticated
                if self.isCheckingAuth { self.isCheckingAuth = false }

                if hasSession && !wasAuthenticated {
                    // Wait until login WebView is not in the middle of a challenge/2FA step.
                    let currentPath = (self.loginWebView?.url?.path ?? "").lowercased()
                    let inMidChallenge =
                        currentPath.hasPrefix("/challenge") ||
                        currentPath.hasPrefix("/checkpoint") ||
                        currentPath.hasPrefix("/two_factor") ||
                        currentPath.hasPrefix("/auth_platform")

                    if !inMidChallenge {
                        self.logger.info("Instagram sessionid detected -> activating filtered mode")
                        self.isAuthenticated = true
                        self.teardownLoginWebView()
                    }
                } else if !hasSession && wasAuthenticated {
                    self.isAuthenticated = false
                    self.teardownTabWebViews()
                }
            }
        }
    }

    func makeLoginWebView() -> WKWebView {
        if let existing = loginWebView {
            return existing
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.applicationNameForUserAgent = InstagramScriptLoader.safariApplicationName

        // Intentionally ZERO WKUserScripts on the login WebView!
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = loginDelegate
        webView.uiDelegate = loginDelegate
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground

        let loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.loginIsLoading = wv.isLoading
            }
        }
        let progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.loginProgress = wv.estimatedProgress
            }
        }
        let backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.loginCanGoBack = wv.canGoBack
            }
        }

        loginObservations = [loadingObs, progressObs, backObs]
        loginWebView = webView

        let loginURL = URL(string: "https://www.instagram.com/accounts/login/")!
        webView.load(URLRequest(url: loginURL))
        return webView
    }

    func reloadLogin() {
        loginWebView?.reload()
    }

    func goBackLogin() {
        loginWebView?.goBack()
    }

    func forceEnterFilteredMode() {
        isAuthenticated = true
        teardownLoginWebView()
    }

    nonisolated static func inboxNeedsRestore(_ url: URL) -> Bool {
        SocialPlatformID.instagram.owns(host: url.host ?? "") && (url.path.isEmpty || url.path == "/")
    }

    func setVisible(_ visible: Bool, tab: InstagramTab) {
        if visible { visibleTab = tab }
        else if visibleTab == tab { visibleTab = nil }
        if !visible, tab == .following { dismissStoryRecovery() }
        if visible, tab == .dms, let view = webViews[.dms], let url = view.url,
           Self.inboxNeedsRestore(url) {
            view.load(URLRequest(url: InstagramTab.dms.entryURL))
        }
        webViews[tab]?.setSurfaceVisible(visible)
        if tab == .following { webViews[.stories]?.setSurfaceVisible(visible) }
    }

    private func teardownLoginWebView() {
        loginObservations.removeAll()
        loginWebView?.stopLoading()
        loginWebView?.navigationDelegate = nil
        loginWebView?.uiDelegate = nil
        loginWebView = nil
    }

    private func teardownTabWebViews() {
        dismissStoryRecovery()
        observations.removeAll()
        for (_, wv) in webViews {
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
        }
        webViews.removeAll()
        inboxCount = 0
        currentPathByTab.removeAll()
        storiesOverlayOpen = false
        visibleTab = nil
        profilePath = nil
        UserDefaults.standard.removeObject(forKey: Self.profilePathDefaultsKey)
    }

    // MARK: - Filtered Tab WebViews

    func webView(for tab: InstagramTab) -> WKWebView {
        if let existing = webViews[tab] {
            return existing
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.applicationNameForUserAgent = InstagramScriptLoader.safariApplicationName

        let contentController = WKUserContentController()
        let configJSON = settings.scriptConfigJSON(for: tab)
        for script in InstagramScriptLoader.makeUserScripts(configJSON: configJSON) {
            contentController.addUserScript(script)
        }
        contentController.add(WeakScriptMessageHandler(target: self), name: "socialite")
        config.userContentController = contentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.clipsToBounds = true
        webView.clipsToBounds = true
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.customUserAgent = customUserAgent(for: tab)

        // Native pull-to-refresh & bottom clearance so content scrolls cleanly above the floating pill
        // Direct uses a nested, inverted scroller. A second scroll range or
        // refresh recognizer on the outer page steals the first drag in a chat.
        if tab == .dms {
            webView.scrollView.bounces = false
            webView.scrollView.alwaysBounceVertical = false
            webView.scrollView.keyboardDismissMode = .interactive
        } else if tab != .stories {
            let refresh = UIRefreshControl()
            refresh.addTarget(self, action: #selector(handlePullToRefresh(_:)), for: .valueChanged)
            webView.scrollView.refreshControl = refresh
            webView.scrollView.contentInset.bottom = 94
            webView.scrollView.verticalScrollIndicatorInsets.bottom = 94
        } else {
            webView.scrollView.bounces = false
        }

        let loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.isLoadingByTab[tab] = wv.isLoading
                if !wv.isLoading {
                    wv.scrollView.refreshControl?.endRefreshing()
                }
            }
        }
        let progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.progressByTab[tab] = wv.estimatedProgress
            }
        }
        let backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.canGoBackByTab[tab] = wv.canGoBack
            }
        }
        let urlObs = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                let path = (wv.url?.path ?? "").lowercased()
                guard let self, self.webViews[tab] === wv, self.currentPathByTab[tab] != path else { return }
                self.currentPathByTab[tab] = path
                if tab != .stories && tab != .dms {
                    let hideBottomBar = path.hasPrefix("/direct/t/") || path.hasPrefix("/stories/")
                    let inset: CGFloat = hideBottomBar ? 0 : 94
                    if abs(wv.scrollView.contentInset.bottom - inset) > 0.5 {
                        wv.scrollView.contentInset.bottom = inset
                        wv.scrollView.verticalScrollIndicatorInsets.bottom = inset
                    }
                }
            }
        }

        observations[tab] = [loadingObs, progressObs, backObs, urlObs]
        webViews[tab] = webView

        webView.load(URLRequest(url: resolvedEntryURL(for: tab)))
        return webView
    }

    func resolvedEntryURL(for tab: InstagramTab) -> URL {
        if tab == .profile, let path = profilePath, !path.isEmpty,
           let url = URL(string: "https://www.instagram.com\(path)") {
            return url
        }
        return tab.entryURL
    }

    func reload(tab: InstagramTab) {
        webViews[tab]?.reload()
    }

    func reloadAll() {
        for tab in webViews.keys {
            webViews[tab]?.reload()
        }
    }

    func goBack(tab: InstagramTab) {
        webViews[tab]?.goBack()
    }

    func goHome(tab: InstagramTab) {
        if tab == .following {
            if let sv = webViews[.following]?.scrollView {
                sv.setContentOffset(CGPoint(x: 0, y: -sv.contentInset.top), animated: true)
            }
            if (currentPathByTab[.following] ?? "/") != "/" {
                webViews[.following]?.load(URLRequest(url: tab.entryURL))
            }
            if (currentPathByTab[.stories] ?? "/") != "/" {
                webViews[.stories]?.load(URLRequest(url: InstagramTab.stories.entryURL))
            }
            storiesOverlayOpen = false
        } else {
            // Avoid redundant full page reloads if already at the tab's root screen;
            // smoothly scroll to top instead, and only navigate if deeper in the stack.
            let currentPath = (currentPathByTab[tab] ?? "").lowercased()
            let targetPath = resolvedEntryURL(for: tab).path.lowercased()
            let isAtRoot =
                currentPath == targetPath ||
                currentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ==
                targetPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if isAtRoot {
                webViews[tab]?.scrollView.setContentOffset(.zero, animated: true)
            } else {
                webViews[tab]?.load(URLRequest(url: resolvedEntryURL(for: tab)))
            }
        }
    }

    var isStoriesExpanded: Bool {
        if storiesOverlayOpen { return true }
        let path = currentPathByTab[.stories] ?? "/"
        return !path.isEmpty && path != "/"
    }

    /// Clears only Instagram / Meta cookies so signing out of Instagram leaves X signed in.
    func clearSessionCookies() {
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { [weak self] records in
            let igRecords = records.filter {
                let name = $0.displayName.lowercased()
                return SocialPlatformID.instagram.owns(host: name) || name == "fbcdn.net"
            }
            dataStore.removeData(ofTypes: types, for: igRecords) {
                Task { @MainActor in
                    guard let self else { return }
                    self.teardownTabWebViews()
                    self.teardownLoginWebView()
                    self.isAuthenticated = false
                    self.showToast("Signed out of Instagram")
                }
            }
        }
    }

    func showToast(_ message: String) {
        guard !message.isEmpty else { return }
        toastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Private

    private func customUserAgent(for tab: InstagramTab) -> String? {
        if tab == .dms && settings.useDesktopUAForDMs {
            return InstagramScriptLoader.desktopSafariUserAgent
        }
        // Returning nil uses WebKit's genuine OS-matched User-Agent + applicationNameForUserAgent.
        return nil
    }

    private func tab(for webView: WKWebView) -> InstagramTab {
        for (tab, wv) in webViews where wv === webView {
            return tab
        }
        return .following
    }

    private func observeSettingsChanges() {
        let filterChanges = Publishers.MergeMany(
            settings.$blockReelsAndExplore.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$photosOnlyInFeed.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$hideSuggestedAndAds.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$hideAppBanners.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$hideInstagramNavBar.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$allowSingleDMReel.dropFirst().map { _ in () }.eraseToAnyPublisher()
        )

        filterChanges
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] in
                self?.pushLiveConfigToAllWebViews()
            }
            .store(in: &settingsCancellables)

        settings.$useDesktopUAForDMs
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let dmWebView = self.webViews[.dms] else { return }
                dmWebView.customUserAgent = self.customUserAgent(for: .dms)
                dmWebView.reload()
            }
            .store(in: &settingsCancellables)
    }

    private func pushLiveConfigToAllWebViews() {
        for (tab, webView) in webViews {
            let json = settings.scriptConfigJSON(for: tab)
            let js = "window.__SOCIALITE_UPDATE_CONFIG__ && window.__SOCIALITE_UPDATE_CONFIG__(\(json));"
            webView.evaluateJavaScript(js, completionHandler: nil)

            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            for script in InstagramScriptLoader.makeUserScripts(configJSON: json) {
                controller.addUserScript(script)
            }
        }
    }

    @objc private func handlePullToRefresh(_ sender: UIRefreshControl) {
        guard let selectedTab = webViews.first(where: { $0.value.scrollView.refreshControl === sender })?.key else { return }
        if selectedTab == .following {
            webViews[.following]?.reload()
            webViews[.stories]?.reload()
        } else {
            webViews[selectedTab]?.reload()
        }
    }
}

// MARK: - WKHTTPCookieStoreObserver

extension InstagramWebViewStore: WKHTTPCookieStoreObserver {
    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in
            self.refreshAuthState()
        }
    }
}

// MARK: - WKNavigationDelegate

extension InstagramWebViewStore: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true

        Task { @MainActor in
            let activeTab = self.tab(for: webView)
            let options = InstagramURLPolicy.Options(
                blockReelsAndExplore: self.settings.blockReelsAndExplore,
                allowSingleDMReel: self.settings.allowSingleDMReel
            )
            let decision = InstagramURLPolicy.evaluate(
                url: url,
                tab: activeTab,
                options: options,
                isMainFrame: isMainFrame
            )

            switch decision {
            case .allow:
                decisionHandler(.allow)
            case .redirect(let targetURL, _):
                decisionHandler(.cancel)
                webView.load(URLRequest(url: targetURL))
            case .block(let reason):
                decisionHandler(.cancel)
                self.settings.recordBlocked(.navigation)
                if reason != "Blocked Open-in-App redirect" {
                    self.showToast(reason)
                }
            }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in
            self.logger.warning("WebContent process terminated by iOS -> recovering")
            webView.reload()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            let activeTab = self.tab(for: webView)
            let owner: InstagramTab = activeTab == .stories ? .following : activeTab
            if self.visibleTab != owner { webView.setSurfaceVisible(false) }
        }
    }
}

// MARK: - WKUIDelegate

extension InstagramWebViewStore: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            Task { @MainActor in
                let activeTab = self.tab(for: webView)
                let options = InstagramURLPolicy.Options(
                    blockReelsAndExplore: self.settings.blockReelsAndExplore,
                    allowSingleDMReel: self.settings.allowSingleDMReel
                )
                switch InstagramURLPolicy.evaluate(url: url, tab: activeTab, options: options) {
                case .allow:
                    webView.load(navigationAction.request)
                case .redirect(let target, _):
                    webView.load(URLRequest(url: target))
                case .block(let reason):
                    self.settings.recordBlocked(.navigation)
                    self.showToast(reason)
                }
            }
        }
        return nil
    }
}

// MARK: - WKScriptMessageHandler

extension InstagramWebViewStore: WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "socialite", message.frameInfo.isMainFrame,
              SocialPlatformID.instagram.owns(host: message.frameInfo.securityOrigin.host),
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }

        if type == "storyUnavailable" || type == "storyReady" {
            guard let source = message.webView, source === webViews[.stories], visibleTab == .following else { return }
            if type == "storyReady" {
                if storyRecovery != nil { dismissStoryRecovery() }
            } else if let name = body["name"] as? String, !name.isEmpty, name.count <= 100 {
                if retryStoryName == name {
                    storyRetry?.cancel()
                    storyRecovery = .unavailable
                } else {
                    retryStoryName = name
                    retryStory()
                }
            }
            return
        }
        if type == "inboxCount" {
            guard let source = message.webView, source === webViews[.following],
                  visibleTab == .following, let count = body["count"] as? Int, (0...100).contains(count) else { return }
            if count != inboxCount { inboxCount = count }
            return
        }
        if type == "blocked" {
            let rawCategory = body["category"] as? String ?? ""
            let reason = body["reason"] as? String ?? ""
            Task { @MainActor in
                if let category = BlockedCategory(rawValue: rawCategory) {
                    self.settings.recordBlocked(category)
                    if category == .navigation && !reason.isEmpty {
                        self.showToast(reason)
                    }
                }
            }
        } else if type == "storiesHeight", let height = body["height"] as? Double {
            Task { @MainActor in
                let clamped = min(max(CGFloat(height), 120), 220)
                self.storiesTrayHeight = clamped
            }
        } else if type == "storiesOverlay", let isOpen = body["open"] as? Bool {
            Task { @MainActor in
                self.storiesOverlayOpen = isOpen
            }
        } else if type == "profilePath", let path = body["path"] as? String, Self.isValidProfilePath(path) {
            Task { @MainActor in
                let changed = self.profilePath != path
                guard changed else { return }
                self.profilePath = path
                UserDefaults.standard.set(path, forKey: Self.profilePathDefaultsKey)
                // Resolve a profile opened before the username was available.
                if let profileWV = self.webViews[.profile] {
                    let current = (profileWV.url?.path ?? "").lowercased()
                    if changed && (current.hasPrefix("/accounts/edit") || current == "/" || current.hasPrefix("/notifications")) {
                        profileWV.load(URLRequest(url: self.resolvedEntryURL(for: .profile)))
                    }
                }
            }
        }
    }
}
