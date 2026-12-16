import XCTest
@testable import Socialize

final class XPlatformTests: XCTestCase {
    private let strictOptions = XURLPolicy.Options(blockExploreAndGrok: true)

    func testBlocksExploreTrendsGrokAndAppLinks() {
        let blockedURLs = [
            "https://x.com/explore",
            "https://x.com/explore/tabs/for-you",
            "https://x.com/i/trends",
            "https://x.com/i/grok",
            "https://x.com/i/premium_sign_up",
            "https://x.com/i/verified-orgs-signup",
            "https://x.com/i/connect_people",
            "twitter://timeline",
            "x://home",
            "https://apps.apple.com/app/x/id333903271"
        ]

        for raw in blockedURLs {
            let decision = XURLPolicy.evaluate(url: URL(string: raw)!, options: strictOptions)
            if case .block = decision {
                // expected
            } else {
                XCTFail("Expected .block for \(raw), got \(decision)")
            }
        }
    }

    func testAllowsFollowingDMsProfilesComposeAndAuth() {
        let allowedURLs = [
            "https://x.com/home",
            "https://x.com/messages",
            "https://x.com/messages/123456-789012",
            "https://x.com/giovanifarias",
            "https://x.com/giovanifarias/status/1234567890",
            "https://x.com/compose/post",
            "https://x.com/i/flow/login",
            "https://accounts.google.com/o/oauth2/auth"
        ]

        for raw in allowedURLs {
            let decision = XURLPolicy.evaluate(url: URL(string: raw)!, options: strictOptions)
            XCTAssertEqual(decision, .allow, "Expected .allow for \(raw)")
        }
    }

    func testXProfilePathValidationRejectsReservedSlugs() {
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/home"))
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/explore"))
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/notifications"))
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/messages"))
        XCTAssertTrue(XWebViewStore.isValidProfilePath("/giovanifarias"))
        XCTAssertEqual(XWebViewStore.extractNumericUserID(fromTwid: "u%3D123456789"), "123456789")
        XCTAssertEqual(XWebViewStore.extractNumericUserID(fromTwid: "\"u=987654321\""), "987654321")
        XCTAssertNil(XWebViewStore.extractNumericUserID(fromTwid: ""))
    }

    func testDeepLinkParsingForInstagramAndX() {
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://x")!),
            AppRoute(platform: .x, section: .feed)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://x/dms")!),
            AppRoute(platform: .x, section: .dms)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://instagram/profile")!),
            AppRoute(platform: .instagram, section: .profile)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://instagram")!),
            AppRoute(platform: .instagram, section: .feed)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialite://x/dms")!),
            AppRoute(platform: .x, section: .dms)
        )
    }

    func testHomeScreenIconRendererProducesValidImages() {
        let igIcon = HomeScreenIconGenerator.renderIcon(for: .instagram, size: 128)
        let xIcon = HomeScreenIconGenerator.renderIcon(for: .x, size: 128)
        XCTAssertEqual(igIcon.size, CGSize(width: 128, height: 128))
        XCTAssertEqual(xIcon.size, CGSize(width: 128, height: 128))
    }
}
