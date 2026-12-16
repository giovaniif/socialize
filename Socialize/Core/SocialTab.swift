import Foundation

/// Supported social platforms in Socialite.
enum SocialPlatformID: String, CaseIterable, Identifiable {
    case instagram
    case x

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .instagram: return "Instagram"
        case .x: return "X"
        }
    }

    var shortBadge: String {
        switch self {
        case .instagram: return "IG"
        case .x: return "X"
        }
    }

    var systemImage: String {
        switch self {
        case .instagram: return "camera.aperture"
        case .x: return "xmark"
        }
    }
}

/// Top-level bottom bar sections shared across platforms.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case feed
    case dms
    case profile
    case controls

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feed: return "Feed"
        case .dms: return "DMs"
        case .profile: return "Profile"
        case .controls: return "Controls"
        }
    }

    var systemImage: String {
        switch self {
        case .feed: return "house"
        case .dms: return "paperplane"
        case .profile: return "person"
        case .controls: return "slider.horizontal.3"
        }
    }
}

/// Unified routing destination used by AppIntents and `socialite://` deep links.
struct AppRoute: Equatable {
    let platform: SocialPlatformID
    let section: AppSection
}

/// Internal WebView surfaces managed by Socialite for Instagram.
enum InstagramTab: String, CaseIterable, Identifiable {
    case following
    case stories
    case dms
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .following: return "Feed"
        case .stories: return "Stories"
        case .dms: return "DMs"
        case .profile: return "Profile"
        }
    }

    var systemImage: String {
        switch self {
        case .following: return "house"
        case .stories: return "circle.dashed.inset.filled"
        case .dms: return "paperplane"
        case .profile: return "person"
        }
    }

    var entryURL: URL {
        switch self {
        case .following:
            return URL(string: "https://www.instagram.com/?variant=following")!
        case .stories:
            return URL(string: "https://www.instagram.com/")!
        case .dms:
            return URL(string: "https://www.instagram.com/direct/inbox/")!
        case .profile:
            return URL(string: "https://www.instagram.com/accounts/edit/")!
        }
    }

    var scriptMode: String {
        rawValue
    }
}

/// Internal WebView surfaces managed by Socialite for X (Twitter).
enum XTab: String, CaseIterable, Identifiable {
    case following
    case dms
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .following: return "Feed"
        case .dms: return "DMs"
        case .profile: return "Profile"
        }
    }

    var entryURL: URL {
        switch self {
        case .following:
            return URL(string: "https://x.com/home")!
        case .dms:
            return URL(string: "https://x.com/messages")!
        case .profile:
            return URL(string: "https://x.com/home")!
        }
    }

    var scriptMode: String {
        rawValue
    }
}
