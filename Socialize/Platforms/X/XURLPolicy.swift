import Foundation

/// Pure navigation decision engine for X (Twitter) URLs inside WKWebView.
struct XURLPolicy {
    enum Decision: Equatable {
        case allow
        case redirect(URL, reason: String)
        case block(reason: String)
    }

    struct Options: Equatable {
        var blockExploreAndGrok: Bool = true
    }

    private static let authPathPrefixes: [String] = [
        "/i/flow/",
        "/login",
        "/logout",
        "/account/",
        "/oauth",
        "/sessions",
        "/i/oauth"
    ]

    private static let blockedExternalSchemes: Set<String> = [
        "twitter",
        "x",
        "itms-apps",
        "itms-appss",
        "itmss"
    ]

    private static let passthroughSchemes: Set<String> = [
        "about",
        "blob",
        "data",
        "javascript"
    ]

    static func evaluate(
        url: URL,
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
        let isXHost =
            host == "x.com" ||
            host == "www.x.com" ||
            host == "mobile.x.com" ||
            host == "twitter.com" ||
            host == "www.twitter.com" ||
            host == "mobile.twitter.com"

        guard isXHost else {
            if host == "apps.apple.com" || host == "itunes.apple.com" {
                return .block(reason: "Blocked App Store prompt")
            }
            return .allow
        }

        let path = normalizedPath(from: url)

        if authPathPrefixes.contains(where: { path.hasPrefix($0) }) {
            return .allow
        }

        if options.blockExploreAndGrok {
            if path == "/explore" || path.hasPrefix("/explore/") || path.hasPrefix("/i/trends") {
                return .block(reason: "Explore & Trends are blocked")
            }
            if path == "/i/grok" || path.hasPrefix("/i/grok/") {
                return .block(reason: "Grok is blocked")
            }
            if path.hasPrefix("/i/premium") || path.hasPrefix("/i/verified-orgs") {
                return .block(reason: "Promos are blocked")
            }
            if path.hasPrefix("/i/connect_people") {
                return .block(reason: "Suggested accounts are blocked")
            }
        }

        return .allow
    }

    private static func normalizedPath(from url: URL) -> String {
        let raw = url.path.lowercased()
        return raw.isEmpty ? "/" : raw
    }
}
