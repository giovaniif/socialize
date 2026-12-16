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
            logger.debug("X login nav -> \(url.absoluteString, privacy: .public)")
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

/// Manages authentication state and a single fast, live SPA WKWebView for X (Twitter).
/// Routing Feed / DMs / Profile through X's own SPA React Router avoids X's mobile web
/// cold-load redirects back to `/home` and makes tab switches instantaneous (~30ms).
@MainActor
final class XWebViewStore: NSObject, ObservableObject {
    @Published var isAuthenticated: Bool = false
    @Published var isCheckingAuth: Bool = true
    @Published var selectedTab: XTab = .following
    @Published var toastMessage: String?
    @Published var isLoading: Bool = false
    @Published var progress: Double = 0
    @Published var currentPath: String = "/home"
    @Published var profilePath: String?
    @Published var ownUserID: String?
    @Published var isNavBarCompact: Bool = false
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
    private var mainWebView: WKWebView?
    private var mainObservations: [NSKeyValueObservation] = []
    private var loginWebView: WKWebView?
    private var loginObservations: [NSKeyValueObservation] = []
    private lazy var loginDelegate = XLoginNavigationDelegate(store: self)
    private var toastDismissTask: Task<Void, Never>?
    private var settingsCancellables: Set<AnyCancellable> = []
    private var lastScrollY: CGFloat?
    private var scrollDeltaAccumulator: CGFloat = 0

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

    deinit {
        WKWebsiteDataStore.default().httpCookieStore.remove(self)
    }

    nonisolated static func isValidProfilePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard !trimmed.isEmpty, !trimmed.contains("/"), !reservedSlugs.contains(trimmed) else {
            return false
        }
        return true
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
                return domain.contains("x.com") || domain.contains("twitter.com")
            }
            let hasSession = xCookies.contains { $0.name == "auth_token" && !$0.value.isEmpty }
            let rawTwid = xCookies.first(where: { $0.name == "twid" })?.value ?? ""
            let parsedUserID = Self.extractNumericUserID(fromTwid: rawTwid)

            Task { @MainActor in
                guard let self else { return }
                let wasAuth = self.isAuthenticated
                self.isCheckingAuth = false
                if let parsedUserID {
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
                    self.teardownMainWebView()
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

    private func teardownMainWebView() {
        mainObservations.removeAll()
        mainWebView?.stopLoading()
        mainWebView?.navigationDelegate = nil
        mainWebView?.uiDelegate = nil
        mainWebView = nil
    }

    // MARK: - Unified X SPA WebView

    func sharedWebView() -> WKWebView {
        if let existing = mainWebView {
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
        let configJSON = settings.xScriptConfigJSON(for: .following)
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
        webView.scrollView.contentInset.bottom = 84
        webView.scrollView.verticalScrollIndicatorInsets.bottom = 84

        let loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.isLoading = wv.isLoading
                if !wv.isLoading {
                    wv.scrollView.refreshControl?.endRefreshing()
                }
            }
        }
        let progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.progress = wv.estimatedProgress
            }
        }
        let urlObs = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                guard let self else { return }
                let rawPath = wv.url?.path ?? ""
                let path = rawPath.lowercased()
                self.currentPath = path

                // When `/i/user/<id>` resolves to `/<handle>`, cache the real profilePath automatically!
                if self.selectedTab == .profile, Self.isValidProfilePath(rawPath) {
                    let normalized = "/" + rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if self.profilePath != normalized {
                        self.profilePath = normalized
                        UserDefaults.standard.set(normalized, forKey: Self.profilePathDefaultsKey)
                    }
                }

                let hideBottomBar = self.isImmersivePath(path)
                let inset: CGFloat = hideBottomBar ? 0 : 84
                if abs(wv.scrollView.contentInset.bottom - inset) > 0.5 {
                    wv.scrollView.contentInset.bottom = inset
                    wv.scrollView.verticalScrollIndicatorInsets.bottom = inset
                }
                if hideBottomBar {
                    self.isNavBarCompact = false
                }
            }
        }
        let scrollObs = webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
            let y = sv.contentOffset.y
            let minY = -sv.contentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
            Task { @MainActor in
                self?.handleScrollUpdate(y: y, minY: minY, maxY: maxY)
            }
        }

        mainObservations = [loadingObs, progressObs, urlObs, scrollObs]
        mainWebView = webView

        webView.load(URLRequest(url: URL(string: "https://x.com/home")!))
        return webView
    }

    func navigate(to tab: XTab) {
        selectedTab = tab
        isNavBarCompact = false
        lastScrollY = nil

        let wv = sharedWebView()

        if tab == .profile {
            // Guaranteed profile navigation from any page (including /i/chat and /messages):
            // prefer cached /<handle>, otherwise X's official permanent /i/user/<twid> redirect!
            if let path = profilePath, let url = URL(string: "https://x.com\(path)") {
                wv.load(URLRequest(url: url))
                return
            }
            if let uid = ownUserID, let url = URL(string: "https://x.com/i/user/\(uid)") {
                wv.load(URLRequest(url: url))
                return
            }
        }

        let sectionArg: String
        switch tab {
        case .following: sectionArg = "feed"
        case .dms: sectionArg = "dms"
        case .profile: sectionArg = "profile"
        }

        let escapedProfile = (profilePath ?? "")
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "'", with: "")
        let escapedUID = (ownUserID ?? "")
            .filter(\.isNumber)
        let js = "window.__SOCIALITE_X_NAVIGATE__ && window.__SOCIALITE_X_NAVIGATE__('\(sectionArg)', '\(escapedProfile)', '\(escapedUID)');"
        wv.evaluateJavaScript(js, completionHandler: nil)
    }

    func isImmersivePath(_ path: String) -> Bool {
        if path.hasPrefix("/compose/") { return true }
        if path.hasPrefix("/messages/") && path != "/messages/" { return true }
        if path.hasPrefix("/i/chat/") && path != "/i/chat/" { return true }
        return false
    }

    func goHome(tab: XTab) {
        let wv = sharedWebView()
        if (tab == .following && (currentPath == "/home" || currentPath == "/")) ||
           (tab == .dms && (currentPath == "/messages" || currentPath == "/i/chat")) ||
           (tab == .profile && profilePath != nil && currentPath == profilePath?.lowercased()) {
            wv.scrollView.setContentOffset(.zero, animated: true)
        } else {
            navigate(to: tab)
        }
    }

    func reloadAll() {
        mainWebView?.reload()
    }

    func clearSessionCookies() {
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { [weak self] records in
            let xRecords = records.filter {
                let name = $0.displayName.lowercased()
                return name.contains("x.com") || name.contains("twitter") || name.contains("twimg")
            }
            dataStore.removeData(ofTypes: types, for: xRecords) {
                Task { @MainActor in
                    guard let self else { return }
                    self.teardownMainWebView()
                    self.teardownLoginWebView()
                    self.profilePath = nil
                    UserDefaults.standard.removeObject(forKey: Self.profilePathDefaultsKey)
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
        guard let webView = mainWebView else { return }
        let json = settings.xScriptConfigJSON(for: selectedTab)
        let js = "window.__SOCIALITE_X_UPDATE_CONFIG__ && window.__SOCIALITE_X_UPDATE_CONFIG__(\(json));"
        webView.evaluateJavaScript(js, completionHandler: nil)

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        for script in XScriptLoader.makeUserScripts(configJSON: json) {
            controller.addUserScript(script)
        }
    }

    private func handleScrollUpdate(y: CGFloat, minY: CGFloat, maxY: CGFloat) {
        if y <= minY + 12 || (maxY > minY + 120 && y >= maxY - 24) {
            lastScrollY = y
            scrollDeltaAccumulator = 0
            if isNavBarCompact { isNavBarCompact = false }
            return
        }

        guard let prevY = lastScrollY else {
            lastScrollY = y
            return
        }

        let delta = y - prevY
        lastScrollY = y

        if abs(delta) < 0.5 || y < minY || y > maxY { return }

        if (delta > 0 && scrollDeltaAccumulator < 0) || (delta < 0 && scrollDeltaAccumulator > 0) {
            scrollDeltaAccumulator = 0
        }
        scrollDeltaAccumulator += delta

        if scrollDeltaAccumulator > 28 && !isNavBarCompact {
            isNavBarCompact = true
            scrollDeltaAccumulator = 0
        } else if scrollDeltaAccumulator < -18 && isNavBarCompact {
            isNavBarCompact = false
            scrollDeltaAccumulator = 0
        }
    }

    @objc private func handlePullToRefresh(_ sender: UIRefreshControl) {
        mainWebView?.reload()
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
    nonisolated func webView(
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

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in
            webView.reload()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            let json = self.settings.xScriptConfigJSON(for: self.selectedTab)
            let js = "window.__SOCIALITE_X_UPDATE_CONFIG__ && window.__SOCIALITE_X_UPDATE_CONFIG__(\(json));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}

extension XWebViewStore: WKUIDelegate {
    nonisolated func webView(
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
    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "socialiteX",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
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
        } else if type == "xProfilePath", let path = body["path"] as? String, Self.isValidProfilePath(path) {
            Task { @MainActor in
                self.profilePath = path
                UserDefaults.standard.set(path, forKey: Self.profilePathDefaultsKey)
                self.logger.info("Captured X profile path: \(path, privacy: .public)")
            }
        }
    }
}
