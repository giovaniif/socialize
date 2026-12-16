import Foundation
import WebKit

/// Loads and prepares the bundled XFilter.js script with live configuration.
enum XScriptLoader {
    static func loadFilterScriptSource(bundle: Bundle = .main) -> String {
        guard let url = bundle.url(forResource: "XFilter", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("Missing XFilter.js in app bundle")
            return ""
        }
        return source
    }

    static func makeUserScripts(configJSON: String, bundle: Bundle = .main) -> [WKUserScript] {
        let bootstrap = WKUserScript(
            source: "window.__SOCIALITE_X_CONFIG__ = \(configJSON);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        let filter = WKUserScript(
            source: loadFilterScriptSource(bundle: bundle),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        return [bootstrap, filter]
    }
}
