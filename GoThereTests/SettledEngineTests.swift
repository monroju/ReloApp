import XCTest
@testable import GoThere

/// Twin of Android SettledEngineTest / SettledPlumbingTest. Same vectors file
/// (Fixtures/settled_es_vectors.json, copied from monroju/GoThere) and same rules file.
final class SettledEngineTests: XCTestCase {

    private var repoRoot: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    private func rules() throws -> SettledRules {
        try SettledEngine.parse(Data(contentsOf: repoRoot.appendingPathComponent("GoThere/Settled/es_rules.json")))
    }

    private func vectors() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/settled_es_vectors.json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private func day(_ s: Any?) -> SDay? { (s as? String).flatMap(SDay.init(iso:)) }

    private func profile(_ o: [String: Any]) -> SettledProfile {
        SettledProfile(
            permitType: PermitType(rawValue: o["permit_type"] as! String)!,
            permitIssue: day(o["permit_issue"]), permitExpiry: day(o["permit_expiry"]),
            arrival: day(o["arrival"])!, padron: day(o["padron"]), socialSecurity: day(o["social_security"]),
            nationality: Nationality(rawValue: o["nationality"] as! String)!,
            licenceCountry: LicenceCountry(rawValue: o["licence_country"] as! String)!,
            ageBracket: AgeBracket(rawValue: o["age_bracket"] as! String)!,
            usTaxpayer: o["us_taxpayer"] as! Bool, beckham: o["beckham"] as! Bool)
    }

    func testTimelineMatchesSharedVectors() throws {
        let r = try rules()
        let cases = try vectors()["timeline"] as! [[String: Any]]
        XCTAssertGreaterThanOrEqual(cases.count, 3)
        for c in cases {
            let name = c["name"] as! String
            let today = day(c["today"])!
            let tl = SettledEngine.timeline(profile(c["profile"] as! [String: Any]), rules: r, today: today)
            let byId = Dictionary(uniqueKeysWithValues: tl.map { ($0.rule.id, $0) })
            for (id, want) in c["expect"] as! [String: String] {
                XCTAssertEqual(byId[id]?.date, SDay(iso: want), "\(name): \(id)")
            }
            for (id, list) in (c["expect_reminders"] as? [String: [String]]) ?? [:] {
                XCTAssertEqual(byId[id]?.reminderDates, list.compactMap(SDay.init(iso:)), "\(name): reminders \(id)")
            }
            for (id, n) in (c["expect_days_until"] as? [String: Int]) ?? [:] {
                XCTAssertEqual(byId[id]?.daysUntil, n, "\(name): daysUntil \(id)")
                XCTAssertEqual(byId[id]?.isPast, false)
            }
            for id in (c["expect_info"] as? [String]) ?? [] {
                XCTAssertNotNil(byId[id], "\(name): info \(id)")
                XCTAssertNil(byId[id]?.date)
            }
            for id in c["absent"] as! [String] { XCTAssertNil(byId[id], "\(name): \(id) should not apply") }
            if let next = c["next3"] as? [String] {
                XCTAssertEqual(SettledEngine.nextDeadlines(tl).map(\.rule.id), next, "\(name): next3")
            }
        }
    }

    func testTrackerMatchesSharedVectors() throws {
        let r = try rules()
        for c in try vectors()["tracker"] as! [[String: Any]] {
            let name = c["name"] as! String
            let trips = (c["trips"] as! [[Any]]).enumerated().map { i, t in
                SettledTrip(id: "t\(i)", left: day(t[0])!, returned: day(t[1]))
            }
            let s = DaysTracker.summary(trips: trips, arrival: day(c["arrival"])!, year: c["year"] as! Int,
                                        today: day(c["today"])!, config: r.tracker,
                                        permitType: PermitType(rawValue: c["permit_type"] as! String)!)
            let e = c["expect"] as! [String: Any]
            XCTAssertEqual(s.daysInCountry, e["days_in_country"] as? Int, name)
            XCTAssertEqual(s.daysAbroad, e["days_abroad"] as? Int, name)
            XCTAssertEqual(s.longestAbsence, e["longest_absence"] as? Int, name)
            XCTAssertEqual(s.currentAbsence, e["current_absence"] as? Int, name)
            XCTAssertEqual(s.warnings, Set((e["warnings"] as! [String]).compactMap(TrackerWarning.init(rawValue:))), name)
        }
    }

    func testEveryRuleIsCompleteAndOfficial() throws {
        let r = try rules()
        XCTAssertGreaterThanOrEqual(r.rules.count, 15)
        XCTAssertEqual(Set(r.rules.map(\.id)).count, r.rules.count)
        let official = ["boe.es", "gob.es", "irs.gov", "fincen.gov", "seg-social.es", "dgt.es", "europa.eu", "state.gov", "cervantes.es"]
        for rule in r.rules {
            XCTAssertFalse(rule.title.isEmpty, rule.id)
            XCTAssertTrue(rule.sourceUrl.hasPrefix("https://"), rule.id)
            let host = URL(string: rule.sourceUrl)?.host ?? ""
            XCTAssertTrue(official.contains { host == $0 || host.hasSuffix("." + $0) }, "\(rule.id) primary source not official: \(host)")
            XCTAssertFalse(SettledEngine.fill(rule.explanation, r.values).contains("{"), "\(rule.id) unfilled placeholder")
            if rule.trigger == .info { XCTAssertTrue(rule.remindersDaysBefore.isEmpty, rule.id) }
        }
        for k in ["settled_annual", "residency_pass", "bundle_settled_localista"] { XCTAssertNotNil(r.skus[k], k) }
    }

    func testDateMathEdges() {
        // Month end clamps, and repeats count from the anchor (no drift after February).
        XCTAssertEqual(SDay(year: 2024, month: 1, day: 31).plusMonths(1), SDay(year: 2024, month: 2, day: 29))
        XCTAssertEqual(SDay(year: 2025, month: 1, day: 31).plusMonths(1), SDay(year: 2025, month: 2, day: 28))
        XCTAssertEqual(SDay(year: 2025, month: 3, day: 31).plusMonths(-2), SDay(year: 2025, month: 1, day: 31))
        XCTAssertEqual(SDay(year: 2024, month: 2, day: 29).plusMonths(12), SDay(year: 2025, month: 2, day: 28))
        let t = SettledTrigger.anchor(anchor: "padron", years: 0, months: 24, days: 0, repeatMonths: 24, alignYearEnd: false)
        XCTAssertEqual(SettledEngine.date(for: t, anchors: ["padron": SDay(year: 2020, month: 1, day: 31)], today: SDay(year: 2025, month: 6, day: 1)),
                       SDay(year: 2026, month: 1, day: 31))
        XCTAssertEqual(SettledEngine.date(for: .annual(month: 2, day: 29), anchors: [:], today: SDay(year: 2025, month: 1, day: 1)),
                       SDay(year: 2025, month: 2, day: 28))
        XCTAssertEqual(SettledEngine.date(for: .annual(month: 2, day: 29), anchors: [:], today: SDay(year: 2027, month: 3, day: 1)),
                       SDay(year: 2028, month: 2, day: 29))
        XCTAssertNil(SettledEngine.date(for: .anchor(anchor: "permit_expiry", years: 0, months: 0, days: 0, repeatMonths: 0, alignYearEnd: false),
                                        anchors: [:], today: SDay(year: 2026, month: 1, day: 1)))
        XCTAssertEqual(SDay(year: 2024, month: 12, day: 31).days(until: SDay(year: 2025, month: 3, day: 1)), 60)
        XCTAssertNil(SDay(iso: "2025-02-29"))
    }

    func testTripValidation() {
        let a = SettledTrip(id: "a", left: SDay(year: 2025, month: 1, day: 1), returned: SDay(year: 2025, month: 1, day: 10))
        XCTAssertEqual(DaysTracker.validate(SettledTrip(id: "b", left: SDay(year: 2025, month: 2, day: 2), returned: SDay(year: 2025, month: 2, day: 1)), existing: [a]), "return_before_leave")
        XCTAssertEqual(DaysTracker.validate(SettledTrip(id: "b", left: SDay(year: 2025, month: 1, day: 5), returned: SDay(year: 2025, month: 1, day: 20)), existing: [a]), "overlap")
        XCTAssertNil(DaysTracker.validate(SettledTrip(id: "b", left: SDay(year: 2025, month: 1, day: 10), returned: SDay(year: 2025, month: 1, day: 20)), existing: [a]))
    }

    func testReminderPlanAndDeepLinks() throws {
        let r = try rules()
        let p = SettledProfile(permitType: .NLV, permitIssue: SDay(year: 2025, month: 1, day: 20), permitExpiry: SDay(year: 2026, month: 1, day: 20),
                               arrival: SDay(year: 2025, month: 1, day: 10), padron: SDay(year: 2025, month: 2, day: 1),
                               nationality: .US, licenceCountry: .US, usTaxpayer: true)
        let today = SDay(year: 2025, month: 11, day: 1)
        let plan = SettledReminderPlan.plan(SettledEngine.timeline(p, rules: r, today: today), today: today)
        XCTAssertTrue(plan.allSatisfy { $0.on >= today })
        XCTAssertEqual(Set(plan.filter { $0.ruleId == "es_permit_renewal_nlv" }.map(\.daysBefore)), [60, 30, 14])
        XCTAssertEqual(Set(plan.map(\.identifier)).count, plan.count)

        XCTAssertEqual(SettledDeepLinkParser.rule(from: URL(string: "gothere://settled/rule/es_padron_renewal")!), "es_padron_renewal")
        XCTAssertEqual(SettledDeepLinkParser.rule(from: URL(string: "gothere://settled")!), "")
        XCTAssertNil(SettledDeepLinkParser.rule(from: URL(string: "gothere://wizard")!))
    }

    func testProfileRoundTrips() throws {
        let p = SettledProfile(permitType: .DNV, arrival: SDay(year: 2025, month: 1, day: 10), socialSecurity: SDay(year: 2025, month: 2, day: 1),
                               nationality: .UK, licenceCountry: .UK, ageBracket: .AGE_65_PLUS, beckham: true)
        let back = try JSONDecoder().decode(SettledProfile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(p, back)
    }
}
