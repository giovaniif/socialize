import AppIntents
import Foundation

extension Notification.Name {
    static let socialiteNavigateToRoute = Notification.Name("com.giovanifarias.socialite.navigateToRoute")
}

struct OpenInstagramIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Instagram"
    static var description = IntentDescription("Opens Instagram in Socialize (Stories, Following & DMs — no Reels or Explore).")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let route = AppRoute(platform: .instagram, section: .feed)
        NotificationCenter.default.post(name: .socialiteNavigateToRoute, object: route)
        return .result()
    }
}

struct OpenXIntent: AppIntent {
    static var title: LocalizedStringResource = "Open X"
    static var description = IntentDescription("Opens X in Socialize (Following timeline & DMs — no For You, Explore, or Grok).")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let route = AppRoute(platform: .x, section: .feed)
        NotificationCenter.default.post(name: .socialiteNavigateToRoute, object: route)
        return .result()
    }
}

struct OpenInstagramDMsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Instagram DMs"
    static var description = IntentDescription("Opens Instagram Direct Messages in Socialize.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let route = AppRoute(platform: .instagram, section: .dms)
        NotificationCenter.default.post(name: .socialiteNavigateToRoute, object: route)
        return .result()
    }
}

struct OpenXDMsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open X DMs"
    static var description = IntentDescription("Opens X Direct Messages in Socialize.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let route = AppRoute(platform: .x, section: .dms)
        NotificationCenter.default.post(name: .socialiteNavigateToRoute, object: route)
        return .result()
    }
}

struct SocializeAppShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .navy

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenInstagramIntent(),
            phrases: [
                "Open Instagram in \(.applicationName)",
                "Launch Instagram with \(.applicationName)"
            ],
            shortTitle: "Open Instagram",
            systemImageName: "camera.aperture"
        )
        AppShortcut(
            intent: OpenXIntent(),
            phrases: [
                "Open X in \(.applicationName)",
                "Launch X with \(.applicationName)"
            ],
            shortTitle: "Open X",
            systemImageName: "xmark"
        )
        AppShortcut(
            intent: OpenInstagramDMsIntent(),
            phrases: [
                "Open Instagram DMs in \(.applicationName)"
            ],
            shortTitle: "Instagram DMs",
            systemImageName: "paperplane.fill"
        )
        AppShortcut(
            intent: OpenXDMsIntent(),
            phrases: [
                "Open X DMs in \(.applicationName)"
            ],
            shortTitle: "X DMs",
            systemImageName: "envelope.fill"
        )
    }
}
