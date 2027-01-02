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

    // MARK: Spanish (twin of Android SettledSpanishTest)

    func testSpanishRulesSwapTextButKeepFacts() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("GoThere/Settled/es_rules.json"))
        let en = try SettledEngine.parse(data)
        let es = try SettledEngine.parse(data, lang: "es")
        XCTAssertEqual(en.rules.count, es.rules.count)
        for (a, b) in zip(en.rules, es.rules) {
            XCTAssertEqual(a.id, b.id)
            XCTAssertNotEqual(a.title, b.title, "\(a.id) title not translated")
            XCTAssertEqual(a.trigger, b.trigger)
            XCTAssertEqual(a.sourceUrl, b.sourceUrl)
            XCTAssertEqual(a.checklist.count, b.checklist.count, "\(a.id) checklist length")
        }
        XCTAssertEqual(es.rules.first { $0.id == "es_permit_renewal_nlv" }?.title, "Caduca tu autorización de residencia no lucrativa")
        XCTAssertTrue(es.values["renta_campaign"]?.hasPrefix("del 8 de abril") == true)
        XCTAssertTrue(en.values["renta_campaign"]?.hasPrefix("8 April") == true)
        XCTAssertEqual(en.rules.map(\.title), try SettledEngine.parse(data, lang: "de").rules.map(\.title))

        let p = SettledProfile(permitType: .NLV, permitIssue: nil, permitExpiry: SDay(iso: "2026-01-20"), arrival: SDay(iso: "2025-01-10")!,
                               padron: SDay(iso: "2025-02-01"), socialSecurity: nil, nationality: .US, licenceCountry: .US,
                               ageBracket: .UNDER_65, usTaxpayer: true, beckham: false)
        let today = SDay(iso: "2025-11-01")!
        let ta = SettledEngine.timeline(p, rules: en, today: today), tb = SettledEngine.timeline(p, rules: es, today: today)
        XCTAssertEqual(ta.map { "\($0.rule.id) \(String(describing: $0.date))" }, tb.map { "\($0.rule.id) \(String(describing: $0.date))" })
        for d in tb { XCTAssertNil(d.explanation.range(of: #"\{[a-z0-9_]+\}"#, options: .regularExpression), "\(d.rule.id) unfilled placeholder") }
    }

    func testCatalogHasSpanishForSettledStrings() throws {
        let url = repoRoot.appendingPathComponent("GoThere/Localizable.xcstrings")
        let strings = (try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any])["strings"] as! [String: Any]
        for key in ["Settled in Spain", "Your timeline", "%@ in Spain in %@", "%lld days", "in %lld days", "%lld days ago",
                    "Due in %lld days. Tap for details.", "Unlock Settled in Spain", "Leave Settled mode",
                    "Compare health insurance", "Digital certificate (FNMT) expiry date", "Certificate type", "Not sure", "Money you need to show", "%lld of %lld ready", "Family members moving with you", "4 or more", "Quarterly check-up", "%lld of %lld in order", "To sort out", "Add to my Settled timeline", "From a letter you scanned", "What the letter says"] {
            let loc = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            XCTAssertNotNil(loc?["es"], "no Spanish for \(key)")
        }
    }

    func testInsuranceCtaOnResidencyRenewals() throws {
        let all = try rules().rules
        for id in ["es_permit_renewal_nlv", "es_permit_renewal_dnv", "es_renewal_window_opens"] {
            XCTAssertEqual(all.first { $0.id == id }?.insuranceCta?.partnerIds, ["feather_es", "genki"], id)
        }
        XCTAssertNil(all.first { $0.id == "es_modelo_100" }?.insuranceCta)
        XCTAssertEqual(all.first { $0.id == "es_permit_renewal_nlv" }?.partnerCta?.partnerIds, ["grupo_abrazo"])
    }

    func testPartnerCtaPickWindowAndLiveFeed() {
        let cta = SettledPartnerCta(partnerIds: ["grupo_abrazo", "feather_es", "genki"], showFromDaysBefore: 90)
        let live: [String: URL] = ["feather_es": URL(string: "https://f")!, "genki": URL(string: "https://g")!]
        XCTAssertEqual(SettledPartnerCta.pick(cta, daysUntil: 60) { live[$0] }?.0, "feather_es")
        XCTAssertEqual(SettledPartnerCta.pick(cta, daysUntil: 90) { live[$0] }?.0, "feather_es")
        XCTAssertNil(SettledPartnerCta.pick(cta, daysUntil: 91) { live[$0] })
        XCTAssertEqual(SettledPartnerCta.pick(cta, daysUntil: nil) { live[$0] }?.0, "feather_es")
        XCTAssertNil(SettledPartnerCta.pick(cta, daysUntil: 10) { _ in nil })
        XCTAssertNil(SettledPartnerCta.pick(nil, daysUntil: 10) { live[$0] })
        let always = SettledPartnerCta(partnerIds: ["genki"], showFromDaysBefore: 0)
        XCTAssertEqual(SettledPartnerCta.pick(always, daysUntil: 400) { live[$0] }?.1, URL(string: "https://g"))
    }

    // MARK: FNMT digital certificate (twin of Android SettledPlumbingTest)

    private let fnmtBase = SettledProfile(permitType: .NLV, arrival: SDay(year: 2025, month: 1, day: 10), nationality: .US, licenceCountry: .US)

    private func fnmtRows(_ p: SettledProfile) throws -> [SettledDeadline] {
        SettledEngine.timeline(p, rules: try rules(), today: SDay(year: 2026, month: 12, day: 21)).filter { $0.rule.category == .DIGITAL_ID }
    }

    func testFnmtRsaIsCappedAtFnmtLimit() throws {
        var p = fnmtBase; p.fnmtExpiry = SDay(year: 2030, month: 3, day: 1); p.fnmtKind = .RSA
        let late = try fnmtRows(p)
        XCTAssertEqual(late.map(\.rule.id), ["es_fnmt_renewal_rsa"])
        XCTAssertEqual(late.first?.date, SDay(year: 2028, month: 12, day: 31))
        XCTAssertEqual(late.first?.reminderDates.first, SDay(year: 2028, month: 11, day: 1))
        p.fnmtExpiry = SDay(year: 2027, month: 5, day: 1)
        XCTAssertEqual(try fnmtRows(p).first?.date, SDay(year: 2027, month: 5, day: 1))
    }

    func testFnmtEccAndUnknownAreNotCapped() throws {
        for kind in [FnmtKind.ECC, .UNKNOWN, nil] {
            var p = fnmtBase; p.fnmtExpiry = SDay(year: 2030, month: 3, day: 1); p.fnmtKind = kind
            let rows = try fnmtRows(p)
            XCTAssertEqual(rows.map(\.rule.id), ["es_fnmt_renewal"], "\(String(describing: kind))")
            XCTAssertEqual(rows.first?.date, SDay(year: 2030, month: 3, day: 1))
        }
        XCTAssertTrue(try fnmtRows(fnmtBase).isEmpty)
    }

    func testFnmtStaysOnDevice() throws {
        var p = fnmtBase; p.fnmtExpiry = SDay(year: 2027, month: 1, day: 10); p.fnmtKind = .ECC
        XCTAssertEqual(p, try JSONDecoder().decode(SettledProfile.self, from: JSONEncoder().encode(p)))
        let tl = SettledEngine.timeline(p, rules: try rules(), today: SDay(year: 2026, month: 12, day: 21))
        XCTAssertTrue(tl.contains { $0.rule.category == .DIGITAL_ID })
        XCTAssertFalse(SettledEngine.bridgeRows(tl).contains { $0.rule.category == .DIGITAL_ID })
        // A profile saved before this change (no fnmt keys) still decodes.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fnmtBase)) as! [String: Any]
        old.removeValue(forKey: "fnmtExpiry"); old.removeValue(forKey: "fnmtKind")
        XCTAssertEqual(fnmtBase, try JSONDecoder().decode(SettledProfile.self, from: JSONSerialization.data(withJSONObject: old)))
    }

    // MARK: Renewal funds + readiness (twin of Android SettledPlumbingTest)

    func testFundsNlvHousehold() throws {
        let f = try XCTUnwrapShim(try rules().funds[.NLV])
        XCTAssertEqual(f.basis, "monthly")
        for (n, monthly) in [(0, 2400.0), (1, 3000.0), (2, 3600.0), (3, 4200.0)] {
            let need = SettledEngine.fundsNeeded(f, familyMembers: n)
            XCTAssertEqual(need.monthlyEur, monthly, "\(n)")
            XCTAssertEqual(need.annualEur, monthly * 12, "\(n)")
        }
        XCTAssertEqual(SettledEngine.fundsNeeded(f, familyMembers: -1).monthlyEur, 2400.0)
    }

    func testFundsDnvHousehold() throws {
        let f = try XCTUnwrapShim(try rules().funds[.DNV])
        XCTAssertTrue(f.disputed)
        XCTAssertEqual(f.basis, "monthly")
        // 200% of the 2027 monthly minimum wage (1,286), the same figure the visa pages show.
        for (n, monthly) in [(0, 2572.0), (1, 3536.5), (2, 3858.0), (3, 4179.5)] {
            XCTAssertEqual(SettledEngine.fundsNeeded(f, familyMembers: n).monthlyEur, monthly, "\(n)")
        }
        XCTAssertEqual(Set(try rules().funds.keys), [.NLV, .DNV])
    }

    func testReadinessCountsAndKeys() {
        // Same value as Kotlin "Passport".hashCode(), so keys match Android.
        XCTAssertEqual(SettledEngine.stableHash("Passport"), 1281421362)
        XCTAssertEqual(SettledEngine.readinessKey("r", " Passport "), "r|1281421362")
        let list = ["Passport", "Proof of funds", "Health insurance"]
        let ticked: Set<String> = [SettledEngine.readinessKey("r", "Passport"), SettledEngine.readinessKey("r", "Health insurance"),
                                   SettledEngine.readinessKey("other", "Proof of funds")]
        let r = SettledEngine.readiness("r", list, ticked: ticked)
        XCTAssertEqual(r.ready, 2); XCTAssertEqual(r.total, 3)
        XCTAssertEqual(SettledEngine.readiness("r", ["Passport (new)"], ticked: ticked).ready, 0)
    }

    func testFamilyMembersOptional() throws {
        var p = fnmtBase; p.familyMembers = 2
        XCTAssertEqual(p, try JSONDecoder().decode(SettledProfile.self, from: JSONEncoder().encode(p)))
        XCTAssertNil(fnmtBase.familyMembers)
    }

    /// XCTUnwrap without depending on it (the Mac mini shim has no XCTest).
    private func XCTUnwrapShim<T>(_ v: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        guard let v else { XCTFail("nil", file: file, line: line); throw NSError(domain: "unwrap", code: 1) }
        return v
    }

    // MARK: Quarterly check-up (twin of Android SettledPlumbingTest review tests)

    private let reviewBase = SettledProfile(permitType: .NLV, permitIssue: SDay(year: 2025, month: 1, day: 20),
                                            permitExpiry: SDay(year: 2026, month: 1, day: 20), arrival: SDay(year: 2025, month: 1, day: 10),
                                            padron: SDay(year: 2025, month: 2, day: 1), nationality: .US, licenceCountry: .US, usTaxpayer: true)

    // MARK: Letter deadlines (twin of Android SettledPlumbingTest letter tests)

    private let scanToday = SDay(year: 2026, month: 12, day: 21)
    private let letterQuote = "Dispone de un plazo de diez días hábiles para aportar la documentación."

    func testLetterIdMatchesAndroid() {
        let d = SDay(year: 2027, month: 1, day: 15)
        // Same value as Kotlin Integer.toHexString("2027-01-15|<quote>".hashCode()).
        XCTAssertEqual(SettledEngine.letterId(d, letterQuote), "d8aa8fe9")
        XCTAssertEqual(SettledEngine.letterId(d, "  \(letterQuote) "), "d8aa8fe9")
        XCTAssertNotEqual(SettledEngine.letterId(d.plusDays(1), letterQuote), "d8aa8fe9")
        XCTAssertEqual(SettledDeepLinkParser.rule(from: URL(string: "gothere://settled/rule/letter_d8aa8fe9")!), "letter_d8aa8fe9")
    }

    func testLetterFromFiltersBadDates() throws {
        XCTAssertNil(SettledEngine.letterFrom(dateIso: nil, action: "a", quote: letterQuote, sender: nil, today: scanToday))
        XCTAssertNil(SettledEngine.letterFrom(dateIso: "", action: "a", quote: letterQuote, sender: nil, today: scanToday))
        XCTAssertNil(SettledEngine.letterFrom(dateIso: "10 días hábiles", action: "a", quote: letterQuote, sender: nil, today: scanToday))
        XCTAssertNil(SettledEngine.letterFrom(dateIso: "2027-02-30", action: "a", quote: letterQuote, sender: nil, today: scanToday))
        XCTAssertNil(SettledEngine.letterFrom(dateIso: "2026-12-20", action: "a", quote: letterQuote, sender: nil, today: scanToday))
        XCTAssertNil(SettledEngine.letterFrom(dateIso: "2027-01-15", action: "a", quote: "  ", sender: nil, today: scanToday))
        let l = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: " 2027-01-15 ", action: "Send the missing documents",
                                                           quote: letterQuote, sender: " Oficina de Extranjería ", today: scanToday))
        XCTAssertEqual(l.date, SDay(year: 2027, month: 1, day: 15))
        XCTAssertEqual(l.title, "Send the missing documents")
        XCTAssertEqual(l.sender, "Oficina de Extranjería")
        XCTAssertEqual(l.addedOn, scanToday)
        let noAction = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: "2027-01-15", action: "", quote: letterQuote, sender: "", today: scanToday))
        XCTAssertEqual(noAction.title, letterQuote)
        XCTAssertNil(noAction.sender)
        let long = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: "2027-01-15", action: String(repeating: "x", count: 300),
                                                              quote: letterQuote, sender: nil, today: scanToday))
        XCTAssertEqual(long.title.count, 120)
    }

    func testLettersMergeIntoTimeline() throws {
        let l = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: "2026-12-28", action: "Pay the fine", quote: letterQuote, sender: "DGT", today: scanToday))
        let tl = SettledEngine.timeline(reviewBase, rules: try rules(), today: scanToday, letters: [l])
        let rows = tl.filter { $0.rule.category == .LETTER }
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrapShim(rows.first)
        XCTAssertEqual(row.rule.id, "letter_\(l.id)")
        XCTAssertEqual(row.rule.tier, .FREE)
        XCTAssertEqual(row.daysUntil, 7)
        XCTAssertEqual(row.explanation, letterQuote)
        XCTAssertEqual(row.reminderDates, [SDay(year: 2026, month: 12, day: 14), SDay(year: 2026, month: 12, day: 21), SDay(year: 2026, month: 12, day: 27)])
        let dated = tl.compactMap(\.date)
        XCTAssertEqual(dated, dated.sorted())
        XCTAssertEqual(tl.count, SettledEngine.timeline(reviewBase, rules: try rules(), today: scanToday).count + 1)
        XCTAssertEqual(SettledReminderPlan.plan(tl, today: scanToday).filter { $0.ruleId == row.rule.id }.map(\.daysBefore), [7, 1])
    }

    func testLettersNeverBridge() throws {
        let l = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: "2026-12-28", action: "Pay the fine", quote: letterQuote, sender: "DGT", today: scanToday))
        let tl = SettledEngine.timeline(reviewBase, rules: try rules(), today: scanToday, letters: [l])
        XCTAssertTrue(SettledEngine.bridgeRows(tl).allSatisfy { $0.rule.category != .LETTER })
    }

    func testLettersRoundTrip() throws {
        let a = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: "2027-01-15", action: "Send the documents", quote: letterQuote, sender: "Extranjería", today: scanToday))
        let b = try XCTUnwrapShim(SettledEngine.letterFrom(dateIso: "2027-03-01", action: "Pay", quote: "Fecha límite: 1 de marzo", sender: nil, today: scanToday))
        XCTAssertEqual([a, b], try JSONDecoder().decode([SettledLetter].self, from: JSONEncoder().encode([a, b])))
    }

    func testReviewSeasonEdges() {
        XCTAssertEqual(SettledEngine.reviewSeason(SDay(year: 2027, month: 1, day: 1)), "Q1")
        XCTAssertEqual(SettledEngine.reviewSeason(SDay(year: 2027, month: 3, day: 31)), "Q1")
        XCTAssertNil(SettledEngine.reviewSeason(SDay(year: 2027, month: 4, day: 1)))
        XCTAssertNil(SettledEngine.reviewSeason(SDay(year: 2027, month: 9, day: 30)))
        XCTAssertEqual(SettledEngine.reviewSeason(SDay(year: 2026, month: 10, day: 1)), "Q4")
        XCTAssertEqual(SettledEngine.reviewPeriod(SDay(year: 2026, month: 12, day: 31)), "2026-Q4")
        XCTAssertNil(SettledEngine.reviewPeriod(SDay(year: 2026, month: 6, day: 15)))
    }

    func testReviewQuestionsFollowProfile() throws {
        let r = try rules()
        XCTAssertEqual(SettledEngine.reviewQuestions(r, reviewBase, season: "Q4").map(\.id),
                       ["rv_health_cover", "rv_days", "rv_funds", "rv_assets_abroad", "rv_fbar_balances", "rv_padron",
                        "rv_digital_id", "rv_licence"])
        let q1 = SettledEngine.reviewQuestions(r, reviewBase, season: "Q1").map(\.id)
        XCTAssertTrue(q1.contains("rv_renta_docs") && !q1.contains("rv_days"))
        var uk = reviewBase; uk.permitType = .DNV; uk.nationality = .UK; uk.licenceCountry = .UK; uk.usTaxpayer = false
        XCTAssertFalse(SettledEngine.reviewQuestions(r, uk, season: "Q4").map(\.id).contains("rv_fbar_balances"))
        var student = reviewBase; student.permitType = .STUDENT; student.nationality = .OTHER; student.licenceCountry = .NONE; student.usTaxpayer = false
        XCTAssertEqual(SettledEngine.reviewQuestions(r, student, season: "Q4").map(\.id), ["rv_days", "rv_assets_abroad", "rv_padron", "rv_digital_id"])
        let health = try XCTUnwrapShim(r.review.first { $0.id == "rv_health_cover" })
        XCTAssertEqual(SettledEngine.reviewRule(r, uk, health)?.id, "es_permit_renewal_dnv")
    }

    func testReviewResultScoreAndGaps() throws {
        let qs = SettledEngine.reviewQuestions(try rules(), reviewBase, season: "Q4")
        let partial = SettledEngine.reviewResult(qs, answers: ["rv_padron": false, "rv_health_cover": true])
        XCTAssertEqual(partial.yes, 1); XCTAssertEqual(partial.answered, 2); XCTAssertFalse(partial.complete)
        var answers = Dictionary(uniqueKeysWithValues: qs.map { ($0.id, true) })
        answers["rv_padron"] = false; answers["rv_funds"] = false; answers["rv_licence"] = false
        let res = SettledEngine.reviewResult(qs, answers: answers)
        XCTAssertTrue(res.complete)
        XCTAssertEqual(res.yes, 5); XCTAssertEqual(res.total, 8); XCTAssertEqual(res.scorePct, 62)
        XCTAssertEqual(res.gaps.map(\.id), ["rv_funds", "rv_padron", "rv_licence"])
        XCTAssertEqual(SettledEngine.reviewResult([], answers: [:]).scorePct, 0)
    }

    func testReviewRulesAreValid() throws {
        let en = try rules()
        let es = try SettledEngine.parse(Data(contentsOf: repoRoot.appendingPathComponent("GoThere/Settled/es_rules.json")), lang: "es")
        let ids = Set(en.rules.map(\.id))
        XCTAssertEqual(en.review.count, 9)
        XCTAssertEqual(Set(en.review.map(\.id)).count, en.review.count)
        for (a, b) in zip(en.review, es.review) {
            XCTAssertTrue(!a.ruleIds.isEmpty && a.ruleIds.allSatisfy { ids.contains($0) }, a.id)
            XCTAssertTrue(!a.seasons.isEmpty && a.seasons.isSubset(of: ["Q1", "Q4"]), a.id)
            XCTAssertTrue(!a.text.isEmpty && !a.task.isEmpty, a.id)
            XCTAssertNotEqual(a.text, b.text, a.id)
            XCTAssertNotEqual(a.task, b.task, a.id)
            XCTAssertEqual(a.ruleIds, b.ruleIds, a.id)
        }
    }
}
