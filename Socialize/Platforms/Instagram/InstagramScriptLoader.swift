import Foundation
import WebKit

/// Loads and prepares the bundled InstagramFilter.js script with live configuration.
enum InstagramScriptLoader {
    /// Appended to WebKit's real OS/device User-Agent so there is no OS version fingerprint mismatch.
    static let safariApplicationName = "Version/18.0 Mobile/15E148 Safari/604.1"

    static let desktopSafariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static func loadFilterScriptSource(bundle: Bundle = .main) -> String {
        guard let url = bundle.url(forResource: "InstagramFilter", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("Missing InstagramFilter.js in app bundle")
            return ""
        }
        return source
    }

    static func makeUserScripts(configJSON: String, bundle: Bundle = .main) -> [WKUserScript] {
        let bootstrapSource = "window.__SOCIALITE_CONFIG__ = \(configJSON);"
        let bootstrapScript = WKUserScript(
            source: bootstrapSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )

        let filterSource = loadFilterScriptSource(bundle: bundle)
        let filterScript = WKUserScript(
            source: filterSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )

        return [bootstrapScript, filterScript]
    }
}
