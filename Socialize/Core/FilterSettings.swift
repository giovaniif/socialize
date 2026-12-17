import Foundation
import Combine

/// JSON payload serialized into InstagramFilter.js for live DOM/SPA filtering.
struct FilterScriptConfig: Encodable, Equatable {
    var mode: String
    let blockReelsAndExplore: Bool
    let photosOnlyInFeed: Bool
    let hideSuggestedAndAds: Bool
    let hideAppBanners: Bool
    let hideInstagramNavBar: Bool
    let allowSingleDMReel: Bool
}

enum RepostLimit: Int, CaseIterable, Identifiable {
    case all = -1, none = 0, best = 1, two = 2

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .none: "None"
        case .best: "Top 1"
        case .two: "Top 2"
        }
    }
}

/// JSON payload serialized into XFilter.js for live DOM/SPA filtering.
struct XFilterScriptConfig: Encodable, Equatable {
    var mode: String
    let forceFollowingOnly: Bool
    let blockExploreAndGrok: Bool
    let hidePromotedAndWhoToFollow: Bool
    let hideAppBanners: Bool
    let hideXNavBar: Bool
    let repostLimit: Int
}

enum BlockedCategory: String {
    case reel
    case video
    case suggested
    case navigation
    case appBanner
}

/// Persisted user preferences and live blocking statistics.
@MainActor
final class FilterSettings: ObservableObject {
    private enum Keys {
        static let blockReelsAndExplore = "socialite.blockReelsAndExplore"
        static let photosOnlyInFeed = "socialite.photosOnlyInFeed"
        static let hideSuggestedAndAds = "socialite.hideSuggestedAndAds"
        static let hideAppBanners = "socialite.hideAppBanners"
        static let hideInstagramNavBar = "socialite.hideInstagramNavBar"
        static let allowSingleDMReel = "socialite.allowSingleDMReel"
        static let useDesktopUAForDMs = "socialite.useDesktopUAForDMs"
        static let totalReelsBlocked = "socialite.stats.reelsBlocked"
        static let totalSuggestedHidden = "socialite.stats.suggestedHidden"
        static let totalVideosHidden = "socialite.stats.videosHidden"
        static let totalNavigationsBlocked = "socialite.stats.navigationsBlocked"
        // X (Twitter) settings
        static let xRepostLimit = "socialize.x.repostLimit"
        static let xForceFollowingOnly = "socialite.x.forceFollowingOnly"
        static let xBlockExploreAndGrok = "socialite.x.blockExploreAndGrok"
        static let xHidePromotedAndWhoToFollow = "socialite.x.hidePromotedAndWhoToFollow"
        static let xHideAppBanners = "socialite.x.hideAppBanners"
        static let xHideXNavBar = "socialite.x.hideXNavBar"
        static let activePlatform = "socialite.activePlatform"
    }

    private let defaults: UserDefaults

    @Published var blockReelsAndExplore: Bool {
        didSet { defaults.set(blockReelsAndExplore, forKey: Keys.blockReelsAndExplore) }
    }

    @Published var photosOnlyInFeed: Bool {
        didSet { defaults.set(photosOnlyInFeed, forKey: Keys.photosOnlyInFeed) }
    }

    @Published var hideSuggestedAndAds: Bool {
        didSet { defaults.set(hideSuggestedAndAds, forKey: Keys.hideSuggestedAndAds) }
    }

    @Published var hideAppBanners: Bool {
        didSet { defaults.set(hideAppBanners, forKey: Keys.hideAppBanners) }
    }

    @Published var hideInstagramNavBar: Bool {
        didSet { defaults.set(hideInstagramNavBar, forKey: Keys.hideInstagramNavBar) }
    }

    @Published var allowSingleDMReel: Bool {
        didSet { defaults.set(allowSingleDMReel, forKey: Keys.allowSingleDMReel) }
    }

    @Published var useDesktopUAForDMs: Bool {
        didSet { defaults.set(useDesktopUAForDMs, forKey: Keys.useDesktopUAForDMs) }
    }

    @Published var showInboxBadges: Bool {
        didSet { defaults.set(showInboxBadges, forKey: "socialize.inboxBadges") }
    }

    // X (Twitter) filters
    @Published var xRepostLimit: RepostLimit {
        didSet { defaults.set(xRepostLimit.rawValue, forKey: Keys.xRepostLimit) }
    }

    @Published var xForceFollowingOnly: Bool {
        didSet { defaults.set(xForceFollowingOnly, forKey: Keys.xForceFollowingOnly) }
    }

    @Published var xBlockExploreAndGrok: Bool {
        didSet { defaults.set(xBlockExploreAndGrok, forKey: Keys.xBlockExploreAndGrok) }
    }

    @Published var xHidePromotedAndWhoToFollow: Bool {
        didSet { defaults.set(xHidePromotedAndWhoToFollow, forKey: Keys.xHidePromotedAndWhoToFollow) }
    }

    @Published var xHideAppBanners: Bool {
        didSet { defaults.set(xHideAppBanners, forKey: Keys.xHideAppBanners) }
    }

    @Published var xHideXNavBar: Bool {
        didSet { defaults.set(xHideXNavBar, forKey: Keys.xHideXNavBar) }
    }

    @Published var activePlatform: SocialPlatformID {
        didSet { defaults.set(activePlatform.rawValue, forKey: Keys.activePlatform) }
    }

    @Published private(set) var reelsBlocked: Int
    @Published private(set) var suggestedHidden: Int
    @Published private(set) var videosHidden: Int
    @Published private(set) var navigationsBlocked: Int

    var totalBlocked: Int {
        reelsBlocked + suggestedHidden + videosHidden + navigationsBlocked
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.showInboxBadges = defaults.object(forKey: "socialize.inboxBadges") as? Bool ?? true
        self.blockReelsAndExplore = defaults.object(forKey: Keys.blockReelsAndExplore) as? Bool ?? true
        self.photosOnlyInFeed = defaults.object(forKey: Keys.photosOnlyInFeed) as? Bool ?? false
        self.hideSuggestedAndAds = defaults.object(forKey: Keys.hideSuggestedAndAds) as? Bool ?? true
        self.hideAppBanners = defaults.object(forKey: Keys.hideAppBanners) as? Bool ?? true
        self.hideInstagramNavBar = defaults.object(forKey: Keys.hideInstagramNavBar) as? Bool ?? true
        self.allowSingleDMReel = defaults.object(forKey: Keys.allowSingleDMReel) as? Bool ?? false
        self.useDesktopUAForDMs = defaults.object(forKey: Keys.useDesktopUAForDMs) as? Bool ?? false

        self.xRepostLimit = (defaults.object(forKey: Keys.xRepostLimit) as? Int)
            .flatMap(RepostLimit.init(rawValue:)) ?? .best
        self.xForceFollowingOnly = defaults.object(forKey: Keys.xForceFollowingOnly) as? Bool ?? true
        self.xBlockExploreAndGrok = defaults.object(forKey: Keys.xBlockExploreAndGrok) as? Bool ?? true
        self.xHidePromotedAndWhoToFollow = defaults.object(forKey: Keys.xHidePromotedAndWhoToFollow) as? Bool ?? true
        self.xHideAppBanners = defaults.object(forKey: Keys.xHideAppBanners) as? Bool ?? true
        self.xHideXNavBar = defaults.object(forKey: Keys.xHideXNavBar) as? Bool ?? true

        if let savedPlatform = defaults.string(forKey: Keys.activePlatform),
           let parsed = SocialPlatformID(rawValue: savedPlatform) {
            self.activePlatform = parsed
        } else {
            self.activePlatform = .instagram
        }

        self.reelsBlocked = defaults.integer(forKey: Keys.totalReelsBlocked)
        self.suggestedHidden = defaults.integer(forKey: Keys.totalSuggestedHidden)
        self.videosHidden = defaults.integer(forKey: Keys.totalVideosHidden)
        self.navigationsBlocked = defaults.integer(forKey: Keys.totalNavigationsBlocked)
    }

    func scriptConfig(for tab: InstagramTab) -> FilterScriptConfig {
        FilterScriptConfig(
            mode: tab.scriptMode,
            blockReelsAndExplore: blockReelsAndExplore,
            photosOnlyInFeed: photosOnlyInFeed,
            hideSuggestedAndAds: hideSuggestedAndAds,
            hideAppBanners: hideAppBanners,
            hideInstagramNavBar: hideInstagramNavBar,
            allowSingleDMReel: allowSingleDMReel
        )
    }

    func scriptConfigJSON(for tab: InstagramTab, searching: Bool = false) -> String {
        var config = scriptConfig(for: tab)
        if searching { config.mode = "search" }
        guard let data = try? JSONEncoder().encode(config),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    func xScriptConfig(for tab: XTab) -> XFilterScriptConfig {
        XFilterScriptConfig(
            mode: tab.scriptMode,
            forceFollowingOnly: xForceFollowingOnly,
            blockExploreAndGrok: xBlockExploreAndGrok,
            hidePromotedAndWhoToFollow: xHidePromotedAndWhoToFollow,
            hideAppBanners: xHideAppBanners,
            hideXNavBar: xHideXNavBar,
            repostLimit: xRepostLimit.rawValue
        )
    }

    func xScriptConfigJSON(for tab: XTab, searching: Bool = false) -> String {
        var config = xScriptConfig(for: tab)
        if searching { config.mode = "search" }
        guard let data = try? JSONEncoder().encode(config),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    func recordBlocked(_ category: BlockedCategory, count: Int = 1) {
        guard count > 0 else { return }
        switch category {
        case .reel:
            reelsBlocked += count
            defaults.set(reelsBlocked, forKey: Keys.totalReelsBlocked)
        case .suggested:
            suggestedHidden += count
            defaults.set(suggestedHidden, forKey: Keys.totalSuggestedHidden)
        case .video:
            videosHidden += count
            defaults.set(videosHidden, forKey: Keys.totalVideosHidden)
        case .navigation:
            navigationsBlocked += count
            defaults.set(navigationsBlocked, forKey: Keys.totalNavigationsBlocked)
        case .appBanner:
            break
        }
    }

    func resetStats() {
        reelsBlocked = 0
        suggestedHidden = 0
        videosHidden = 0
        navigationsBlocked = 0
        defaults.set(0, forKey: Keys.totalReelsBlocked)
        defaults.set(0, forKey: Keys.totalSuggestedHidden)
        defaults.set(0, forKey: Keys.totalVideosHidden)
        defaults.set(0, forKey: Keys.totalNavigationsBlocked)
    }

    func resetDefaults() {
        blockReelsAndExplore = true
        photosOnlyInFeed = false
        hideSuggestedAndAds = true
        hideAppBanners = true
        hideInstagramNavBar = true
        allowSingleDMReel = false
        useDesktopUAForDMs = false
        xRepostLimit = .best
        xForceFollowingOnly = true
        xBlockExploreAndGrok = true
        xHidePromotedAndWhoToFollow = true
        xHideAppBanners = true
        xHideXNavBar = true
    }
}
