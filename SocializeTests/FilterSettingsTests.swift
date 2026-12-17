import XCTest
@testable import Socialize

@MainActor
final class FilterSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.socialite.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testStrictDefaultsEnabledOutOfTheBox() {
        let settings = FilterSettings(defaults: defaults)
        XCTAssertTrue(settings.blockReelsAndExplore)
        XCTAssertFalse(settings.photosOnlyInFeed)
        XCTAssertTrue(settings.hideSuggestedAndAds)
        XCTAssertTrue(settings.hideAppBanners)
        XCTAssertTrue(settings.hideInstagramNavBar)
        XCTAssertFalse(settings.allowSingleDMReel)
        XCTAssertFalse(settings.useDesktopUAForDMs)
    }

    func testStatsIncrementAndPersist() {
        let settings = FilterSettings(defaults: defaults)
        settings.recordBlocked(.reel, count: 2)
        settings.recordBlocked(.suggested, count: 3)
        settings.recordBlocked(.video, count: 1)
        settings.recordBlocked(.navigation, count: 1)

        XCTAssertEqual(settings.totalBlocked, 7)

        let reloaded = FilterSettings(defaults: defaults)
        XCTAssertEqual(reloaded.totalBlocked, 7)
        XCTAssertEqual(reloaded.reelsBlocked, 2)
        XCTAssertEqual(reloaded.suggestedHidden, 3)

        reloaded.resetStats()
        XCTAssertEqual(reloaded.totalBlocked, 0)
    }

    func testScriptConfigJSONIncludesActiveMode() {
        let settings = FilterSettings(defaults: defaults)
        let json = settings.scriptConfigJSON(for: .stories)
        XCTAssertTrue(json.contains("\"mode\":\"stories\""))
        XCTAssertTrue(json.contains("\"photosOnlyInFeed\":false"))
        XCTAssertTrue(json.contains("\"blockReelsAndExplore\":true"))
    }
}

extension FilterSettingsTests {
    func testRepostPreferenceSurvivesRelaunchAndReset() {
        let settings = FilterSettings(defaults: defaults)
        XCTAssertEqual(settings.xRepostLimit, .best)
        for limit in RepostLimit.allCases {
            settings.xRepostLimit = limit
            let reloaded = FilterSettings(defaults: defaults)
            XCTAssertEqual(reloaded.xRepostLimit, limit)
            XCTAssertEqual(reloaded.xScriptConfig(for: .following).repostLimit, limit.rawValue)
        }
        settings.resetDefaults()
        XCTAssertEqual(settings.xRepostLimit, .best)
    }
}
