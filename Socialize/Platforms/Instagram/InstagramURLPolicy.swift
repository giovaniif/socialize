import Foundation

/// Pure navigation decision engine for Instagram URLs inside WKWebView.
struct InstagramURLPolicy {
    enum Decision: Equatable {
        case allow
        case redirect(URL, reason: String)
        case block(reason: String)
    }

    struct Options: Equatable {
        var blockReelsAndExplore: Bool = true
        var allowSingleDMReel: Bool = false
    }

    private static let authPathPrefixes: [String] = [
        "/accounts/",
        "/auth_platform",
        "/challenge",
        "/checkpoint",
        "/two_factor",
        "/login",
        "/fxcal",
        "/consent",
        "/privacy",
        "/session",
        "/oauth",
        "/api/",
        "/graphql"
    ]

    private static let blockedExternalSchemes: Set<String> = [
        "instagram",
        "fb",
        "itms-apps",
        "itms-appss",
        "itmss",
        "threads"
    ]

    private static let passthroughSchemes: Set<String> = [
        "about",
        "blob",
        "data",
        "javascript"
    ]

    static func evaluate(
        url: URL,
        tab: InstagramTab,
        options: Options,
        isMainFrame: Bool = true
    ) -> Decision {
        let scheme = (url.scheme ?? "").lowercased()

        if passthroughSchemes.contains(scheme) {
            return .allow
        }

        if blockedExternalSchemes.contains(scheme) {
            return .block(reason: "Blocked Open-in-App redirect")
        }

        guard scheme == "http" || scheme == "https" else {
            return .block(reason: "Blocked unsupported link")
        }

        guard isMainFrame else {
            return .allow
        }

        let host = (url.host ?? "").lowercased()
        let isInstagramHost = host == "instagram.com" || host == "www.instagram.com" || host == "m.instagram.com"

        // Allow OAuth/login helpers (Facebook, Apple, Google) and CDN assets.
        guard isInstagramHost else {
            if host == "apps.apple.com" || host == "itunes.apple.com" {
                return .block(reason: "Blocked App Store prompt")
            }
            return .allow
        }

        let path = normalizedPath(from: url)

        // Never block login, 2FA, consent, or API calls.
        if authPathPrefixes.contains(where: { path.hasPrefix($0) }) {
            return .allow
        }

        if options.blockReelsAndExplore {
            // Block Reels feed (/reels or /reels/...)
            if path == "/reels" || path.hasPrefix("/reels/") {
                return .block(reason: "Reels are blocked")
            }

            // Block Explore / For You (/explore or /discover)
            if path == "/explore" || path.hasPrefix("/explore/") ||
               path == "/discover" || path.hasPrefix("/discover/") {
                return .block(reason: "Explore is blocked")
            }

            // Block Profile Reels tab (/<username>/reels or /<username>/reels/)
            let components = path.split(separator: "/").map(String.init)
            if components.count >= 2 && components[1] == "reels" {
                return .block(reason: "Profile Reels are blocked")
            }

            // Individual Reel link (/reel/<shortcode>)
            if path == "/reel" || path.hasPrefix("/reel/") {
                if options.allowSingleDMReel && tab == .dms {
                    return .allow
                }
                return .block(reason: "Reels are blocked")
            }
        }

        // Enforce chronological Following feed on the Following tab.
        if tab == .following && path == "/" {
            let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let hasFollowingVariant = queryItems.contains { $0.name == "variant" && $0.value == "following" }
            if !hasFollowingVariant {
                let target = URL(string: "https://www.instagram.com/?variant=following")!
                return .redirect(target, reason: "Switched to Following feed")
            }
        }

        return .allow
    }

    private static func normalizedPath(from url: URL) -> String {
        let raw = url.path.lowercased()
        if raw.isEmpty {
            return "/"
        }
        return raw
    }
}
