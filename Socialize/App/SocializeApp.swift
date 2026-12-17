import SwiftUI

@main
struct SocializeApp: App {
    @StateObject private var settings: FilterSettings
    @StateObject private var instagramStore: InstagramWebViewStore
    @StateObject private var xStore: XWebViewStore

    init() {
        let settings = FilterSettings()
        _settings = StateObject(wrappedValue: settings)
        _instagramStore = StateObject(wrappedValue: InstagramWebViewStore(settings: settings))
        _xStore = StateObject(wrappedValue: XWebViewStore(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                settings: settings,
                instagramStore: instagramStore,
                xStore: xStore
            )
            .onOpenURL { url in
                if let route = Self.parseDeepLink(url) {
                    NotificationCenter.default.post(name: .socialiteNavigateToRoute, object: route)
                }
            }
        }
    }

    static func parseDeepLink(_ url: URL) -> AppRoute? {
        // Only the app's own shortcuts can change tabs. Never consume a URL
        // passed as a query, fragment, encoded path or unknown route.
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "socialize",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil,
              let host = parts.percentEncodedHost?.lowercased() else { return nil }

        var path = parts.percentEncodedPath.lowercased()
        if path.count > 1, path.hasSuffix("/"), !path.hasSuffix("//") { path.removeLast() }
        if ["instagram", "ig", "x", "twitter"].contains(host) {
            let platform: SocialPlatformID = (host == "x" || host == "twitter") ? .x : .instagram
            let section: AppSection
            switch path {
            case "", "/", "/feed", "/following": section = .feed
            case "/dms", "/direct", "/messages": section = .dms
            case "/profile", "/me": section = .profile
            case "/controls", "/settings": section = .controls
            default: return nil
            }
            return AppRoute(platform: platform, section: section)
        }
        guard path.isEmpty || path == "/" else { return nil }
        switch host {
        case "dms", "direct", "messages": return AppRoute(platform: .instagram, section: .dms)
        case "profile", "me": return AppRoute(platform: .instagram, section: .profile)
        case "following", "feed", "stories": return AppRoute(platform: .instagram, section: .feed)
        default: return nil
        }
    }
}
