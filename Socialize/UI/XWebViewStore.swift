import Foundation
import Combine
import WebKit
import UIKit
import os

private final class WeakXScriptMessageHandler: NSObject, WKScriptMessageHandler {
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

/// Dedicated untouched delegate for X authentication so OAuth popups (preserving window.opener),
/// 2FA, and challenges work cleanly.
private final class XLoginNavigationDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var store: XWebViewStore?
    private let logger = Logger(subsystem: "com.giovanifarias.socialize", category: "XLogin")

    init(store: XWebViewStore) {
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
        if scheme == "twitter" || scheme == "x" || scheme == "itms-apps" || scheme == "itms-appss" {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.targetFrame?.isMainFrame ?? true {
            logger.debug("X login nav -> \(url.host ?? "", privacy: .private)")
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
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.allowsBackForwardNavigationGestures = true
        popup.backgroundColor = .systemBackground
        Task { @MainActor in
            self.store?.presentLoginPopup(popup)
        }
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        Task { @MainActor in
            self.store?.dismissLoginPopup(webView)
            self.store?.refreshAuthState()
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        presentAlert(title: "X", message: message, includeCancel: false) { _ in
            completionHandler()
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        presentAlert(title: "X", message: message, includeCancel: true, completion: completionHandler)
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

/// A separate, lazily created page per tab preserves each navigation and scroll stack.
@MainActor
final class XWebViewStore: NSObject, ObservableObject {
    @Published var isAuthenticated: Bool = false
    @Published var isCheckingAuth: Bool = true
    @Published var toastMessage: String?
    @Published private(set) var inboxCount = 0
    @Published private(set) var composeTabs: Set<XTab> = []
    @Published private(set) var paths: [XTab: String] = [:]
    @Published private(set) var loadingProgress: [XTab: Double] = [:]
    @Published var profilePath: String?
    @Published var ownUserID: String?
    @Published var loginIsLoading: Bool = false
    @Published var loginProgress: Double = 0
    @Published var loginCanGoBack: Bool = false
    @Published var activeLoginPopup: WKWebView?

    let settings: FilterSettings

    private static let profilePathDefaultsKey = "socialite.x.profilePath"
    nonisolated private static let reservedSlugs: Set<String> = [
        "", "home", "explore", "notifications", "messages", "search", "compose",
        "settings", "i", "intent", "login", "logout", "signup", "tos", "privacy",
        "jobs", "lists", "bookmarks", "communities"
    ]

    private let logger = Logger(subsystem: "com.giovanifarias.socialize", category: "XWebViewStore")
    private var webViews: [XTab: WKWebView] = [:]
    private var observations: [XTab: [NSKeyValueObservation]] = [:]
    private var pendingEntry: Set<XTab> = []
    private var visibleTab: XTab?
    private var loginWebView: WKWebView?
    private var loginObservations: [NSKeyValueObservation] = []
    private lazy var loginDelegate = XLoginNavigationDelegate(store: self)
    private var toastDismissTask: Task<Void, Never>?
    private var settingsCancellables: Set<AnyCancellable> = []
    init(settings: FilterSettings) {
        self.settings = settings
        let cached = UserDefaults.standard.string(forKey: Self.profilePathDefaultsKey)
        if let cached, Self.isValidProfilePath(cached) {
            self.profilePath = cached
        } else {
            self.profilePath = nil
            UserDefaults.standard.removeObject(forKey: Self.profilePathDefaultsKey)
        }
        super.init()
        observeSettingsChanges()
        WKWebsiteDataStore.default().httpCookieStore.add(self)
        refreshAuthState()
    }

    isolated deinit {
        WKWebsiteDataStore.default().httpCookieStore.remove(self)
    }

    nonisolated static func isValidProfilePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard !trimmed.isEmpty, !trimmed.contains("/"), !reservedSlugs.contains(trimmed) else {
            return false
        }
        return path.range(of: #"^/[a-zA-Z0-9_]{1,20}/?$"#, options: .regularExpression) != nil
    }

    nonisolated static func extractNumericUserID(fromTwid raw: String) -> String? {
        let decoded = (raw.removingPercentEncoding ?? raw)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        let stripped = decoded.replacingOccurrences(of: "u=", with: "")
        guard !stripped.isEmpty, stripped.allSatisfy(\.isNumber) else { return nil }
        return stripped
    }

    // MARK: - Auth

    func refreshAuthState() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let xCookies = cookies.filter {
                let domain = $0.domain.lowercased()
                return SocialPlatformID.x.owns(host: domain)
            }
            let hasSession = xCookies.contains { $0.name == "auth_token" && !$0.value.isEmpty }
            let rawTwid = xCookies.first(where: { $0.name == "twid" })?.value ?? ""
            let parsedUserID = Self.extractNumericUserID(fromTwid: rawTwid)

            Task { @MainActor in
                guard let self else { return }
                let wasAuth = self.isAuthenticated
                if self.isCheckingAuth { self.isCheckingAuth = false }
                if let parsedUserID, parsedUserID != self.ownUserID {
                    self.ownUserID = parsedUserID
                }

                if hasSession && !wasAuth {
                    let currentPath = (self.loginWebView?.url?.path ?? "").lowercased()
                    let inFlow = currentPath.hasPrefix("/i/flow/") || currentPath.hasPrefix("/account/")
                    if !inFlow {
                        self.logger.info("X auth_token detected -> activating filtered X mode")
                        self.activeLoginPopup = nil
                        self.isAuthenticated = true
                        self.teardownLoginWebView()
                    }
                } else if !hasSession && wasAuth {
                    self.isAuthenticated = false
                    self.teardownTabs()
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

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = loginDelegate
        webView.uiDelegate = loginDelegate
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground

        let loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.loginIsLoading = wv.isLoading }
        }
        let progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.loginProgress = wv.estimatedProgress }
        }
        let backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.loginCanGoBack = wv.canGoBack }
        }
        let urlObs = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshAuthState() }
        }

        loginObservations = [loadingObs, progressObs, backObs, urlObs]
        loginWebView = webView

        webView.load(URLRequest(url: URL(string: "https://x.com/login")!))
        return webView
    }

    func presentLoginPopup(_ popup: WKWebView) {
        activeLoginPopup = popup
    }

    func dismissLoginPopup(_ popup: WKWebView? = nil) {
        if let popup, activeLoginPopup !== popup { return }
        activeLoginPopup?.stopLoading()
        activeLoginPopup = nil
    }

    func reloadLogin() {
        dismissLoginPopup()
        loginWebView?.load(URLRequest(url: URL(string: "https://x.com/login")!))
    }

    func goBackLogin() { loginWebView?.goBack() }

    func forceEnterFilteredMode() {
        isAuthenticated = true
        teardownLoginWebView()
    }

    private func teardownLoginWebView() {
        loginObservations.removeAll()
        loginWebView?.stopLoading()
        loginWebView?.navigationDelegate = nil
        loginWebView?.uiDelegate = nil
        loginWebView = nil
    }

    private func teardownTabs() {
        observations.removeAll()
        for view in webViews.values {
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
        }
        webViews.removeAll()
        inboxCount = 0
        paths.removeAll()
        composeTabs.removeAll()
        loadingProgress.removeAll()
        pendingEntry.removeAll()
        visibleTab = nil
        ownUserID = nil
        profilePath = nil
        UserDefaults.standard.removeObject(forKey: Self.profilePathDefaultsKey)
    }

    func webView(for tab: XTab) -> WKWebView {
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
        let configJSON = settings.xScriptConfigJSON(for: tab)
        for script in XScriptLoader.makeUserScripts(configJSON: configJSON) {
            contentController.addUserScript(script)
        }
        contentController.add(WeakXScriptMessageHandler(target: self), name: "socialiteX")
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

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(handlePullToRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        webView.scrollView.contentInset.bottom = 94
        webView.scrollView.verticalScrollIndicatorInsets.bottom = 94

        let loading = webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in
                guard let self, self.webViews[tab] === view else { return }
                if !view.isLoading {
                    view.scrollView.refreshControl?.endRefreshing()
                    self.loadingProgress[tab] = nil
                }
            }
        }
        let progress = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in
                guard let self, self.webViews[tab] === view, view.isLoading else { return }
                self.loadingProgress[tab] = view.estimatedProgress
            }
        }
        let url = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in
                guard let self, self.webViews[tab] === view, let url = view.url else { return }
                let path = url.path.lowercased()
                if self.paths[tab] != path { self.paths[tab] = path }
                if self.pendingEntry.contains(tab), SocialPlatformID.x.owns(host: url.host ?? "") {
                    if tab == .profile && Self.isValidProfilePath(url.path) {
                        self.rememberProfile(url.path)
                        self.pendingEntry.remove(tab)
                    }
                }
                let inset: CGFloat = Self.isImmersivePath(path) ? 0 : 94
                if view.scrollView.contentInset.bottom != inset {
                    view.scrollView.contentInset.bottom = inset
                    view.scrollView.verticalScrollIndicatorInsets.bottom = inset
                }
            }
        }
        observations[tab] = [loading, progress, url]
        webViews[tab] = webView
        loadRoot(tab, in: webView)
        return webView
    }

    private func rememberProfile(_ path: String) {
        guard Self.isValidProfilePath(path), path != profilePath else { return }
        profilePath = path
        UserDefaults.standard.set(path, forKey: Self.profilePathDefaultsKey)
    }

    private func loadRoot(_ tab: XTab, in view: WKWebView) {
        if tab != .following { pendingEntry.insert(tab) }
        let url = tab.rootURL(profilePath: profilePath, userID: ownUserID)
        view.load(URLRequest(url: url))
    }

    func setVisible(_ visible: Bool, tab: XTab) {
        if visible { visibleTab = tab }
        else if visibleTab == tab { visibleTab = nil }
        webViews[tab]?.setSurfaceVisible(visible)
    }

    nonisolated static func isInbox(_ path: String) -> Bool {
        ["/messages", "/messages/", "/i/chat", "/i/chat/"].contains(path)
    }

    nonisolated static func isImmersivePath(_ path: String) -> Bool {
        if path.hasPrefix("/compose/") { return true }
        // X keeps inline videos on the feed and pushes this route for its full-screen player.
        if path.contains("/status/") {
            let parts = path.split(separator: "/")
            if let status = parts.lastIndex(of: "status"), parts.count >= status + 3,
               parts[status + 1].allSatisfy(\.isNumber) {
                let media = parts[status + 2]
                return media == "mediaviewer" || media == "video" || media == "photo"
            }
        }
        // Setup, PIN recovery and requests have no chat composer and may
        // have no back button. Keep native tabs reachable on those screens.
        for prefix in ["/messages/", "/i/chat/"] where path.hasPrefix(prefix) {
            let id = path.dropFirst(prefix.count).split(separator: "/").first
            return id?.first?.isNumber == true
        }
        return false
    }

    func composePost(in tab: XTab) {
        guard composeTabs.contains(tab), let view = webViews[tab],
              SocialPlatformID.x.owns(host: view.url?.host ?? "") else { return }
        view.evaluateJavaScript("window.__SOCIALITE_X_COMPOSE__?.()") { [weak self] result, _ in
            if result as? Bool != true { self?.showToast("Post editor unavailable") }
        }
    }

    func goHome(tab: XTab) {
        guard let view = webViews[tab] else { return }
        let path = paths[tab] ?? ""
        let atRoot: Bool
        switch tab {
        case .following: atRoot = path == "/home" || path == "/"
        case .dms: atRoot = Self.isInbox(path)
        case .profile: atRoot = path == profilePath?.lowercased()
        }
        if atRoot && SocialPlatformID.x.owns(host: view.url?.host ?? "") {
            view.scrollView.setContentOffset(.zero, animated: true)
        } else {
            loadRoot(tab, in: view)
        }
    }

    func reloadAll() {
        for view in webViews.values { view.reload() }
    }

    func clearSessionCookies() {
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { [weak self] records in
            let xRecords = records.filter {
                let name = $0.displayName.lowercased()
                return SocialPlatformID.x.owns(host: name) || name == "twimg.com"
            }
            dataStore.removeData(ofTypes: types, for: xRecords) {
                Task { @MainActor in
                    guard let self else { return }
                    self.teardownTabs()
                    self.teardownLoginWebView()
                    self.isAuthenticated = false
                    self.showToast("Signed out of X")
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

    private func observeSettingsChanges() {
        let changes = Publishers.MergeMany(
            settings.$xRepostLimit.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$xForceFollowingOnly.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$xBlockExploreAndGrok.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$xHidePromotedAndWhoToFollow.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$xHideAppBanners.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$xHideXNavBar.dropFirst().map { _ in () }.eraseToAnyPublisher()
        )

        changes
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] in
                self?.pushLiveConfig()
            }
            .store(in: &settingsCancellables)
    }

    private func pushLiveConfig() {
        for (tab, view) in webViews {
            let json = settings.xScriptConfigJSON(for: tab)
            view.evaluateJavaScript("window.__SOCIALITE_X_UPDATE_CONFIG__?.(\(json))", completionHandler: nil)
            let controller = view.configuration.userContentController
            controller.removeAllUserScripts()
            for script in XScriptLoader.makeUserScripts(configJSON: json) {
                controller.addUserScript(script)
            }
        }
    }

    @objc private func handlePullToRefresh(_ sender: UIRefreshControl) {
        webViews.values.first { $0.scrollView.refreshControl === sender }?.reload()
    }

}

extension XWebViewStore: WKHTTPCookieStoreObserver {
    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in
            self.refreshAuthState()
        }
    }
}

extension XWebViewStore: WKNavigationDelegate {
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
            let options = XURLPolicy.Options(blockExploreAndGrok: self.settings.xBlockExploreAndGrok)
            switch XURLPolicy.evaluate(url: url, options: options, isMainFrame: isMainFrame) {
            case .allow:
                decisionHandler(.allow)
            case .redirect(let target, _):
                decisionHandler(.cancel)
                webView.load(URLRequest(url: target))
            case .block(let reason):
                decisionHandler(.cancel)
                self.settings.recordBlocked(.navigation)
                if reason != "Blocked Open-in-App redirect" {
                    self.showToast(reason)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let tab = webViews.first(where: { $0.value === webView })?.key {
            composeTabs.remove(tab)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in
            webView.reload()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            guard let tab = self.webViews.first(where: { $0.value === webView })?.key else { return }
            if self.visibleTab != tab { webView.setSurfaceVisible(false) }
            // X can redirect a cold inbox or profile request to home. Only recover
            // the initial navigation, never override a user's later browsing.
            guard self.pendingEntry.contains(tab), let url = webView.url,
                  SocialPlatformID.x.owns(host: url.host ?? "") else { return }
            self.pendingEntry.remove(tab)
            guard url.path == "/home" || url.path == "/" else { return }
            let section = tab == .dms ? "dms" : "profile"
            webView.callAsyncJavaScript(
                "window.__SOCIALITE_X_NAVIGATE__?.(section, profile, uid)",
                arguments: ["section": section, "profile": self.profilePath ?? "", "uid": self.ownUserID ?? ""],
                in: nil, in: .page, completionHandler: nil
            )
        }
    }
}

extension XWebViewStore: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            Task { @MainActor in
                let options = XURLPolicy.Options(blockExploreAndGrok: self.settings.xBlockExploreAndGrok)
                switch XURLPolicy.evaluate(url: url, options: options) {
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

extension XWebViewStore: WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "socialiteX", message.frameInfo.isMainFrame,
              SocialPlatformID.x.owns(host: message.frameInfo.securityOrigin.host),
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }

        if type == "inboxCount" {
            guard let source = message.webView, source === webViews[.following],
                  visibleTab == .following, let count = body["count"] as? Int, (0...100).contains(count) else { return }
            if count > inboxCount, body["increased"] as? Bool == true, settings.showInboxAlerts,
               UIApplication.shared.applicationState == .active {
                showToast("New message on X")
            }
            if count != inboxCount { inboxCount = count }
            return
        }
        if type == "composeAvailable", let available = body["available"] as? Bool,
           let tab = webViews.first(where: { $0.value === message.webView })?.key {
            if available { composeTabs.insert(tab) } else { composeTabs.remove(tab) }
        } else if type == "blocked" {
            let rawCategory = body["category"] as? String ?? ""
            let reason = body["reason"] as? String ?? ""
            Task { @MainActor in
                if let category = BlockedCategory(rawValue: rawCategory) {
                    self.settings.recordBlocked(category, count: min(500, body["count"] as? Int ?? 1))
                    if category == .navigation && !reason.isEmpty {
                        self.showToast(reason)
                    }
                }
            }
        } else if type == "xProfilePath", let path = body["path"] as? String, Self.isValidProfilePath(path) {
            Task { @MainActor in
                self.rememberProfile(path)
            }
        }
    }
}
