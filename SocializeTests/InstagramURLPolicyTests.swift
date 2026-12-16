import XCTest
@testable import Socialize

final class InstagramURLPolicyTests: XCTestCase {
    private let strictOptions = InstagramURLPolicy.Options(
        blockReelsAndExplore: true,
        allowSingleDMReel: false
    )

    func testBlocksReelsAndExploreRoutes() {
        let blockedURLs = [
            "https://www.instagram.com/reels/",
            "https://www.instagram.com/reels/C9abc123/",
            "https://www.instagram.com/reel/C9abc123/",
            "https://www.instagram.com/explore/",
            "https://www.instagram.com/explore/tags/travel/",
            "https://www.instagram.com/discover/",
            "https://www.instagram.com/nike/reels/",
            "https://www.instagram.com/nike/reels",
            "instagram://reels",
            "https://apps.apple.com/app/instagram/id389801252"
        ]

        for raw in blockedURLs {
            let url = URL(string: raw)!
            let decision = InstagramURLPolicy.evaluate(
                url: url,
                tab: .following,
                options: strictOptions
            )
            if case .block = decision {
                // expected
            } else {
                XCTFail("Expected .block for \(raw), got \(decision)")
            }
        }
    }

    func testAllowsStoriesFollowingDMsProfilesAndAuth() {
        let allowedPairs: [(String, InstagramTab)] = [
            ("https://www.instagram.com/?variant=following", .following),
            ("https://www.instagram.com/", .stories),
            ("https://www.instagram.com/stories/friend/123456/", .stories),
            ("https://www.instagram.com/direct/inbox/", .dms),
            ("https://www.instagram.com/direct/t/1234567890/", .dms),
            ("https://www.instagram.com/p/C9photo123/", .following),
            ("https://www.instagram.com/friend_profile/", .following),
            ("https://www.instagram.com/accounts/login/", .following),
            ("https://www.instagram.com/accounts/onetap/?next=%2F", .following),
            ("https://www.instagram.com/challenge/123/", .following),
            ("https://www.facebook.com/login.php", .following),
        ]

        for (raw, tab) in allowedPairs {
            let url = URL(string: raw)!
            let decision = InstagramURLPolicy.evaluate(
                url: url,
                tab: tab,
                options: strictOptions
            )
            XCTAssertEqual(decision, .allow, "Expected .allow for \(raw) on \(tab)")
        }
    }

    func testRedirectsHomeToFollowingVariantOnFollowingTab() {
        let rootURL = URL(string: "https://www.instagram.com/")!
        let decision = InstagramURLPolicy.evaluate(
            url: rootURL,
            tab: .following,
            options: strictOptions
        )

        XCTAssertEqual(
            decision,
            .redirect(
                URL(string: "https://www.instagram.com/?variant=following")!,
                reason: "Switched to Following feed"
            )
        )
    }

    func testSingleDMReelOptionAllowsSingleReelOnlyInDMsTab() {
        let reelURL = URL(string: "https://www.instagram.com/reel/ABC123/")!
        let dmReelOptions = InstagramURLPolicy.Options(
            blockReelsAndExplore: true,
            allowSingleDMReel: true
        )

        XCTAssertEqual(
            InstagramURLPolicy.evaluate(url: reelURL, tab: .dms, options: dmReelOptions),
            .allow
        )

        // Still blocked in Following tab and /reels/ feed is still blocked in DMs
        if case .block = InstagramURLPolicy.evaluate(url: reelURL, tab: .following, options: dmReelOptions) {
            // expected
        } else {
            XCTFail("Expected /reel/ to stay blocked on Following tab")
        }

        let reelsFeedURL = URL(string: "https://www.instagram.com/reels/")!
        if case .block = InstagramURLPolicy.evaluate(url: reelsFeedURL, tab: .dms, options: dmReelOptions) {
            // expected
        } else {
            XCTFail("Expected /reels/ feed to stay blocked even in DMs")
        }
    }

    @MainActor
    func testProfilePathValidationRejectsNotificationsAndReservedRoutes() {
        XCTAssertFalse(InstagramWebViewStore.isValidProfilePath("/notifications/"))
        XCTAssertFalse(InstagramWebViewStore.isValidProfilePath("/activity/"))
        XCTAssertFalse(InstagramWebViewStore.isValidProfilePath("/explore/"))
        XCTAssertFalse(InstagramWebViewStore.isValidProfilePath("/reels/"))
        XCTAssertFalse(InstagramWebViewStore.isValidProfilePath("/direct/inbox/"))
        XCTAssertTrue(InstagramWebViewStore.isValidProfilePath("/giovanifarias/"))
        XCTAssertTrue(InstagramWebViewStore.isValidProfilePath("/john.doe_99/"))
    }
}
