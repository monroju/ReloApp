import XCTest
@testable import GoThere

final class SeedCorrectionsTests: XCTestCase {

    private let oldTitles = [
        "Exchange US driver's license for Spanish one (within 6 months)",
        "Exchange US driver's license for Spanish one (if applicable, within 6 months)",
    ]

    func testSavedLicenseTaskIsCorrectedAndKeepsUserFields() {
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        for title in oldTitles {
            var saved = TaskItem(title: title, completed: true, dueAt: due, countryId: "spain")
            saved.id = "abc"
            saved.notes = "my note"
            let fixed = SeedCorrections.fix(saved)
            XCTAssertEqual(fixed.title, SeedCorrections.licenseTitle)
            XCTAssertEqual(fixed.description, SeedCorrections.licenseDescription)
            XCTAssertEqual(fixed.links, SeedCorrections.licenseLinks)
            XCTAssertEqual(fixed.id, "abc")
            XCTAssertTrue(fixed.completed)
            XCTAssertEqual(fixed.dueAt, due)
            XCTAssertEqual(fixed.notes, "my note")
        }
    }

    func testLegacyTaskWithoutCountryIsSpain() {
        XCTAssertEqual(SeedCorrections.fix(TaskItem(title: oldTitles[1])).title, SeedCorrections.licenseTitle)
    }

    func testDestinationTaskIsCorrected() {
        var saved = DestinationTask()
        saved.destinationId = "spain"
        saved.title = oldTitles[0]
        XCTAssertEqual(SeedCorrections.fix(saved).title, SeedCorrections.licenseTitle)
    }

    func testLongTermDrivingTextIsCorrected() {
        let saved = TaskItem(
            title: "Plan driving",
            description: "Confirm whether you must exchange, re-test, or obtain a Spanish license depending on your situation and bilateral agreements.",
            countryId: "spain"
        )
        let fixed = SeedCorrections.fix(saved)
        XCTAssertEqual(fixed.description, SeedCorrections.longTermDescription)
        XCTAssertEqual(fixed.title, "Plan driving")
    }

    func testOtherTasksAreUntouched() {
        let own = TaskItem(title: "Buy a car", countryId: "spain")
        XCTAssertEqual(SeedCorrections.fix(own), own)
        let elsewhere = TaskItem(title: oldTitles[0], countryId: "portugal")
        XCTAssertEqual(SeedCorrections.fix(elsewhere), elsewhere)
    }

    func testSpainSeedMatchesTheCorrection() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let seed = try String(contentsOf: root.appendingPathComponent("GoThere/Seeds/spain_tasks.json"), encoding: .utf8)
        XCTAssertTrue(seed.contains(SeedCorrections.licenseTitle))
        XCTAssertTrue(seed.contains(SeedCorrections.licenseDescription))
        for title in oldTitles { XCTAssertFalse(seed.contains(title)) }
    }
}
