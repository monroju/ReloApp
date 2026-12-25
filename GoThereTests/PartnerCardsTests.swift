import XCTest
@testable import GoThere

final class PartnerCardsTests: XCTestCase {
    private func wants(_ title: String, done: Bool = false) -> Bool {
        PartnerCards.wantsInsurer(title: title, completed: done)
    }

    func testPrivateInsuranceStepsGetACard() {
        XCTAssertTrue(wants("Secure Spanish-compliant health insurance"))
        XCTAssertTrue(wants("Obtain international health insurance for Portugal"))
    }

    func testPublicLocalAndFinishedStepsDoNot() {
        XCTAssertFalse(wants("Research IMSS Voluntario or private health insurance"))
        XCTAssertFalse(wants("Enroll in provincial health insurance (3-month wait in most provinces)"))
        XCTAssertFalse(wants("Obtain Mexican-recognised private health insurance"))
        XCTAssertFalse(wants("Review insurance coverage annually"))
        XCTAssertFalse(wants("Secure Spanish-compliant health insurance", done: true))
    }

    func testPlacementSaysWhenTheDeadlineIsNear() {
        let now = Date(timeIntervalSince1970: 0)
        let day: TimeInterval = 24 * 3600
        XCTAssertEqual(PartnerCards.placement(dueAt: now.addingTimeInterval(10 * day), now: now), "task_due_soon")
        XCTAssertEqual(PartnerCards.placement(dueAt: now.addingTimeInterval(60 * day), now: now), "task_insurance")
        XCTAssertEqual(PartnerCards.placement(dueAt: nil, now: now), "task_insurance")
    }
}
