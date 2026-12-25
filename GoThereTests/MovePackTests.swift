import XCTest
@testable import GoThere

@MainActor
final class MovePackTests: XCTestCase {
    private let laterPhases = [
        "Phase 2: Documentation", "Phase 3: Application",
        "Phase 4: Arrival & Setup", "Phase 5: Residency Follow-up"
    ]

    private func step(_ category: String, source: String? = "seed", done: Bool = false) -> TaskItem {
        TaskItem(title: "t", category: category, completed: done, countryId: "spain", source: source)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "MovePackTests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testLaterStepsWeWroteLockWithoutThePlan() {
        for phase in laterPhases {
            XCTAssertTrue(MovePack.isLocked(step(phase), hasFullPlan: false), phase)
            XCTAssertTrue(MovePack.isLocked(step(phase, source: "wizard"), hasFullPlan: false), phase)
            XCTAssertFalse(MovePack.isLocked(step(phase), hasFullPlan: true), phase)
        }
    }

    func testPhase1OwnAndFinishedStepsNeverLock() {
        XCTAssertFalse(MovePack.isLocked(step("Phase 1: Research & Planning"), hasFullPlan: false))
        for phase in laterPhases {
            XCTAssertFalse(MovePack.isLocked(step(phase, source: nil), hasFullPlan: false), phase)
            XCTAssertFalse(MovePack.isLocked(step(phase, done: true), hasFullPlan: false), phase)
        }
    }

    func testExistingInstallsAndOldAccountsKeepSpainFree() {
        let cutoff = MovePack.accountCutoff
        XCTAssertTrue(MovePack.isGrandfathered(existingInstall: true, accountCreatedAt: nil))
        XCTAssertTrue(MovePack.isGrandfathered(existingInstall: false, accountCreatedAt: cutoff.addingTimeInterval(-1)))
        XCTAssertFalse(MovePack.isGrandfathered(existingInstall: false, accountCreatedAt: cutoff))
        XCTAssertFalse(MovePack.isGrandfathered(existingInstall: false, accountCreatedAt: nil))
    }

    func testInstallMarkerIsDecidedOnce() {
        let fresh = freshDefaults()
        XCTAssertTrue(MovePack.isExistingInstall(defaults: fresh), "unknown must not lock")
        MovePack.bootstrap(defaults: fresh)
        XCTAssertFalse(MovePack.isExistingInstall(defaults: fresh))
        // The trial marker is written right after; the next launch must not flip the answer.
        fresh.set(Date().timeIntervalSince1970, forKey: "first_install_timestamp")
        MovePack.bootstrap(defaults: fresh)
        XCTAssertFalse(MovePack.isExistingInstall(defaults: fresh))

        let old = freshDefaults()
        old.set(1_780_000_000.0, forKey: "first_install_timestamp")
        MovePack.bootstrap(defaults: old)
        XCTAssertTrue(MovePack.isExistingInstall(defaults: old))
    }

    func testCountriesFollowOwnedProducts() {
        XCTAssertEqual(PurchaseManager.countries(for: []), ["spain", "canada"])
        XCTAssertEqual(PurchaseManager.countries(for: [PurchaseManager.productSpain]), ["spain", "canada"])
        XCTAssertEqual(PurchaseManager.countries(for: [PurchaseManager.productMexico]), ["spain", "canada", "mexico"])
        XCTAssertTrue(PurchaseManager.countries(for: [PurchaseManager.productAllCountries])
            .isSuperset(of: PurchaseManager.allPaidCountries))
    }

    func testSpainPlanProducts() {
        let map = PurchaseManager.countriesBySKU
        XCTAssertEqual(map[PurchaseManager.productSpain], ["spain"])
        XCTAssertEqual(map[PurchaseManager.productEuropeBundle]?.contains("spain"), true)
        XCTAssertEqual(map[PurchaseManager.productAmericasBundle]?.contains("spain"), false)
        XCTAssertEqual(PurchaseManager.packProduct(for: "spain"), PurchaseManager.productSpain)
        XCTAssertNil(PurchaseManager.packProduct(for: "canada"))
    }

    func testGracePeriodKeepsAccessAndBillingRetryDoesNot() {
        XCTAssertTrue(SubscriptionStatus.gracePeriod.isActive)
        XCTAssertFalse(SubscriptionStatus.billingRetry.isActive)
    }

    func testWizardStepsAreMarkedAsOurs() throws {
        let repo = WizardRepository.shared
        let track = try XCTUnwrap(repo.tracksForCountry("spain").first?.1)
        let tasks = repo.generateTasks(track: track, answers: [:], targetWeeksFromNow: 26)
        XCTAssertFalse(tasks.isEmpty)
        XCTAssertTrue(tasks.allSatisfy { $0.source == "wizard" })
    }
}
