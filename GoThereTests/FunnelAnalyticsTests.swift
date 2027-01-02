import XCTest
@testable import GoThere

final class FunnelAnalyticsTests: XCTestCase {
    func testPaywallAndPurchaseEventsCarryPlacement() {
        for event in [AnalyticsEvent.paywallViewed, .purchaseStarted, .purchaseCompleted, .purchaseFailed] {
            XCTAssertEqual(Analytics.enrich(event, ["source": "top_bar"])["paywall_placement"] as? String, "top_bar")
        }
    }

    func testOtherEventsAreUntouched() {
        XCTAssertNil(Analytics.enrich(.notificationOpened, ["source": "push"])["paywall_placement"])
    }

    func testGuideOpenedEventName() {
        // Name is shared with Android and the Q1 2027 PostHog decision query.
        XCTAssertEqual(AnalyticsEvent.guideOpened.rawValue, "guide_opened")
        XCTAssertNil(Analytics.enrich(.guideOpened, ["cc": "spain", "guide": "healthcare"])["paywall_placement"])
    }

    func testExplicitPlacementWins() {
        let props = Analytics.enrich(.paywallViewed, ["source": "a", "paywall_placement": "b"])
        XCTAssertEqual(props["paywall_placement"] as? String, "b")
    }

    func testOldInstallsDoNotCountAsOnboarding() {
        XCTAssertTrue(Analytics.isNewInstall(age: 60))
        XCTAssertFalse(Analytics.isNewInstall(age: 30 * 24 * 60 * 60))
    }

    func testGenkiHiddenForSpainOnly() {
        func ids(_ country: String) -> [String] {
            MoneyInsuranceProviders.insurance(forRegion: "Europe", countryId: country).map(\.id)
        }
        XCTAssertFalse(ids("spain").contains("genki"))
        XCTAssertTrue(ids("spain").contains("feather"))
        XCTAssertTrue(ids("portugal").contains("genki"))
    }
}
