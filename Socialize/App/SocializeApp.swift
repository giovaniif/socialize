import SwiftUI

@main
struct SocializeApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var settings: FilterSettings
    @StateObject private var instagramStore: InstagramWebViewStore
    @StateObject private var xStore: XWebViewStore
    @StateObject private var notificationManager: DMNotificationManager

    init() {
        let settings = FilterSettings()
        _settings = StateObject(wrappedValue: settings)
        _instagramStore = StateObject(wrappedValue: InstagramWebViewStore(settings: settings))
        _xStore = StateObject(wrappedValue: XWebViewStore(settings: settings))
        _notificationManager = StateObject(wrappedValue: DMNotificationManager())
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                settings: settings,
                instagramStore: instagramStore,
                xStore: xStore,
                notificationManager: notificationManager
            )
            .onOpenURL { url in
                if let route = Self.parseDeepLink(url) {
                    NotificationCenter.default.post(name: .socialiteNavigateToRoute, object: route)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                notificationManager.handleScenePhaseChange(newPhase == .active)
            }
        }
    }

    static func parseDeepLink(_ url: URL) -> AppRoute? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "socialize" || scheme == "socialite" else { return nil }
        let host = (url.host ?? "").lowercased()
        let pathParts = url.pathComponents
            .map { $0.lowercased() }
            .filter { $0 != "/" && !$0.isEmpty }

        switch host {
        case "x", "twitter":
            let section = parseSection(pathParts.first)
            return AppRoute(platform: .x, section: section)
        case "instagram", "ig":
            let section = parseSection(pathParts.first)
            return AppRoute(platform: .instagram, section: section)
        case "dms", "direct", "messages":
            return AppRoute(platform: .instagram, section: .dms)
        case "profile", "me":
            return AppRoute(platform: .instagram, section: .profile)
        case "following", "feed", "stories", "":
            return AppRoute(platform: .instagram, section: .feed)
        default:
            return AppRoute(platform: .instagram, section: .feed)
        }
    }

    private static func parseSection(_ slug: String?) -> AppSection {
        switch slug {
        case "dms", "direct", "messages": return .dms
        case "profile", "me": return .profile
        case "controls", "settings": return .controls
        default: return .feed
        }
    }
}
