import Foundation

// Settled mode (post move). Twin of Android settled/SettledModels.kt + SettledEngine.kt +
// DaysTracker.kt. Rule facts live only in Settled/es_rules.json (canonical copy in
// monroju/GoThere app/src/main/assets/settled/, synced by scripts/sync_settled.sh).
// Both engines must pass GoThereTests/Fixtures/settled_es_vectors.json.

/// A calendar day with no time or zone. All Settled math uses Gregorian UTC.
struct SDay: Comparable, Hashable, Codable, CustomStringConvertible {
    let year: Int, month: Int, day: Int

    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

    /// "2025-02-28"
    init?(iso: String) {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), p[2] >= 1, p[2] <= SDay.daysIn(p[0], p[1]) else { return nil }
        self.init(year: p[0], month: p[1], day: p[2])
    }

    /// The local calendar day of a Date (what the user sees as "today").
    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    static func today() -> SDay { SDay(Date()) }

    var date: Date { SDay.cal.date(from: DateComponents(year: year, month: month, day: day))! }
    var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    static func daysIn(_ year: Int, _ month: Int) -> Int {
        let d = cal.date(from: DateComponents(year: year, month: month, day: 1))!
        return cal.range(of: .day, in: .month, for: d)!.count
    }

    /// Month offset clamped to the month end (31 Jan + 1 month = 28/29 Feb), same as java.time.
    func plusMonths(_ n: Int) -> SDay {
        let total = year * 12 + (month - 1) + n
        let y = Int((Double(total) / 12).rounded(.down)), m = total - y * 12 + 1
        return SDay(year: y, month: m, day: min(day, SDay.daysIn(y, m)))
    }

    func plusDays(_ n: Int) -> SDay { SDay(SDay.cal.date(byAdding: .day, value: n, to: date)!, calendar: SDay.cal) }

    func days(until other: SDay) -> Int { SDay.cal.dateComponents([.day], from: date, to: other.date).day! }

    static func < (a: SDay, b: SDay) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

enum PermitType: String, Codable, CaseIterable { case NLV, DNV, STUDENT, OTHER }
enum Nationality: String, Codable, CaseIterable { case US, UK, OTHER }
enum LicenceCountry: String, Codable, CaseIterable { case US, UK, EU, OTHER, NONE }
enum AgeBracket: String, Codable, CaseIterable { case UNDER_65, AGE_65_PLUS }
enum SettledTier: String, Codable { case FREE, PAID }
enum SettledCategory: String, Codable { case RESIDENCY, PADRON, DRIVING, HEALTHCARE, CITIZENSHIP, TAX_ES, TAX_US, DIGITAL_ID, LETTER }
/// FNMT certificate key type. FNMT limits RSA certificates to the date in the rule (not_after).
enum FnmtKind: String, Codable, CaseIterable { case RSA, ECC, UNKNOWN }

struct SettledProfile: Codable, Equatable {
    var country: String = "ES"
    var permitType: PermitType
    var permitIssue: SDay?
    var permitExpiry: SDay?
    var arrival: SDay
    var padron: SDay?
    var socialSecurity: SDay?
    var nationality: Nationality
    var licenceCountry: LicenceCountry = .NONE
    var ageBracket: AgeBracket = .UNDER_65
    var usTaxpayer: Bool = false
    var beckham: Bool = false
    /// FNMT digital certificate. Optional so older saved profiles decode. Device only, never in the bridge doc.
    var fnmtExpiry: SDay? = nil
    var fnmtKind: FnmtKind? = nil
    /// Family members moving with the applicant (funds check). Optional so older profiles decode. Device only.
    var familyMembers: Int? = nil
}

enum SettledTrigger: Equatable {
    /// notAfter caps the anchor date itself (FNMT limits RSA certificates to 2028-12-31).
    case anchor(anchor: String, years: Int, months: Int, days: Int, repeatMonths: Int, alignYearEnd: Bool, notAfter: SDay? = nil)
    case annual(month: Int, day: Int)
    case info
}

struct SettledAppliesTo: Equatable {
    var permitTypes: Set<PermitType>?
    var nationalities: Set<Nationality>?
    var licenceCountries: Set<LicenceCountry>?
    var ageBrackets: Set<AgeBracket>?
    var usTaxpayer: Bool?
    var beckham: Bool?
    var requiresAnchors: Set<String> = []
    var fnmtKinds: Set<FnmtKind>? = nil
}

struct SettledPartnerCta: Equatable {
    let partnerIds: [String]
    let showFromDaysBefore: Int

    /// Partner to show: nil outside the window or when no listed partner is live ([urlFor] returns nil).
    static func pick(_ cta: SettledPartnerCta?, daysUntil: Int?, urlFor: (String) -> URL?) -> (String, URL)? {
        guard let cta else { return nil }
        let inWindow = daysUntil == nil || cta.showFromDaysBefore == 0 || daysUntil! <= cta.showFromDaysBefore
        guard inWindow else { return nil }
        for id in cta.partnerIds { if let url = urlFor(id) { return (id, url) } }
        return nil
    }
}

struct SettledRule: Identifiable, Equatable {
    let id: String
    let country: String
    let category: SettledCategory
    let topics: [String]
    let appliesTo: SettledAppliesTo
    let trigger: SettledTrigger
    let remindersDaysBefore: [Int]
    let tier: SettledTier
    let title: String
    let explanation: String
    let checklist: [String]
    let sourceUrl: String
    let secondaryUrl: String?
    let lastVerified: SDay
    let disputed: Bool
    let variesByRegion: Bool
    let partnerCta: SettledPartnerCta?
    /// Health insurance partners, shown next to residency renewals.
    var insuranceCta: SettledPartnerCta? = nil
    let action: String?
}

struct SettledTrackerConfig: Equatable {
    let taxThresholdDays: Int
    let warnDaysInCountry: Int
    let dnvAbsenceLimitDays: Int
    let warnAbsenceDays: Int
    let generalAbsenceLimitDays: Int
    let warnTotalAbsenceDays: Int
}

struct SettledRules {
    let version: Int
    let country: String
    let values: [String: String]
    let tracker: SettledTrackerConfig
    let rules: [SettledRule]
    let skus: [String: String]
    var funds: [PermitType: SettledFundsRule] = [:]
    var review: [SettledReviewQuestion] = []
}

/// Money a permit asks for (rules file `funds` block). Twin of Android FundsRule.
struct SettledFundsRule: Equatable {
    let index: String
    let indexMonthlyEur: Double
    let indexAnnualEur: Double
    let applicantPct: Int
    let firstFamilyPct: Int
    let otherFamilyPct: Int
    let basis: String
    let sourceUrl: String
    let lastVerified: SDay
    let disputed: Bool
}

/// One quarterly check-up question (rules `review` block). Twin of Android ReviewQuestion.
struct SettledReviewQuestion: Equatable, Identifiable {
    let id: String
    let ruleIds: [String]
    let seasons: Set<String>
    let priority: Int
    let text: String
    /// Short action shown for a "no" answer and used as the task title.
    let task: String
}

struct SettledReviewResult: Equatable {
    let yes: Int, answered: Int, total: Int
    let gaps: [SettledReviewQuestion]
    var complete: Bool { total > 0 && answered == total }
    var scorePct: Int { total == 0 ? 0 : yes * 100 / total }
}

struct SettledFundsNeeded: Equatable { let monthlyEur: Double; let annualEur: Double; let basis: String; let disputed: Bool }

struct SettledDeadline: Identifiable {
    let rule: SettledRule
    let date: SDay?
    let daysUntil: Int?
    let reminderDates: [SDay]
    let explanation: String
    var id: String { rule.id }
    var isPast: Bool { (daysUntil ?? 0) < 0 }
    var deepLink: String { SettledEngine.deepLink(rule.id) }
}

enum SettledEngine {
    static let deepLinkPrefix = "gothere://settled/rule/"
    static func deepLink(_ ruleId: String) -> String { deepLinkPrefix + ruleId }

    static func anchors(_ p: SettledProfile) -> [String: SDay] {
        var out: [String: SDay] = ["arrival": p.arrival]
        if let d = p.permitIssue { out["permit_issue"] = d }
        if let d = p.permitExpiry { out["permit_expiry"] = d }
        if let d = p.padron { out["padron"] = d }
        if let d = p.socialSecurity { out["social_security"] = d }
        if let d = p.fnmtExpiry { out["fnmt_expiry"] = d }
        // Licence clock runs from becoming a resident; earliest known date so the reminder is never late.
        out["residency_start"] = [p.arrival, p.permitIssue].compactMap { $0 }.min()!
        return out
    }

    static func applies(_ r: SettledRule, _ p: SettledProfile, anchors: [String: SDay]) -> Bool {
        let a = r.appliesTo
        if r.country.uppercased() != p.country.uppercased() { return false }
        if let s = a.permitTypes, !s.contains(p.permitType) { return false }
        if let s = a.nationalities, !s.contains(p.nationality) { return false }
        if let s = a.licenceCountries, !s.contains(p.licenceCountry) { return false }
        if let s = a.ageBrackets, !s.contains(p.ageBracket) { return false }
        if let b = a.usTaxpayer, b != p.usTaxpayer { return false }
        if let b = a.beckham, b != p.beckham { return false }
        if let s = a.fnmtKinds, !s.contains(p.fnmtKind ?? .UNKNOWN) { return false }
        if !a.requiresAnchors.isSubset(of: Set(anchors.keys)) { return false }
        return true
    }

    static func date(for trigger: SettledTrigger, anchors: [String: SDay], today: SDay) -> SDay? {
        switch trigger {
        case .info:
            return nil
        case let .annual(month, day):
            let this = SDay(year: today.year, month: month, day: min(day, SDay.daysIn(today.year, month)))
            if this >= today { return this }
            return SDay(year: today.year + 1, month: month, day: min(day, SDay.daysIn(today.year + 1, month)))
        case let .anchor(anchor, years, months, days, repeatMonths, alignYearEnd, notAfter):
            guard let raw = anchors[anchor] else { return nil }
            let base = notAfter.map { min(raw, $0) } ?? raw
            func occurrence(_ k: Int) -> SDay {
                var d = base.plusMonths(years * 12 + months + k * repeatMonths).plusDays(days)
                if alignYearEnd { d = SDay(year: d.year, month: 12, day: 31) }
                return d
            }
            var d = occurrence(0)
            if repeatMonths > 0 {
                var k = 0
                while d < today && k < 1000 { k += 1; d = occurrence(k) }
            }
            return d
        }
    }

    /// Reminder offsets for letter deadlines: letters usually give short windows.
    static let letterReminders = [14, 7, 1]

    /// Stable id for a letter deadline (same date + quote = same id). Same value as Android.
    static func letterId(_ date: SDay, _ quote: String) -> String {
        String(UInt32(bitPattern: stableHash("\(date)|\(quote.trimmingCharacters(in: .whitespacesAndNewlines))")), radix: 16)
    }

    /// A letter deadline from one scanned deadline, or nil when it can't go on the timeline:
    /// no real ISO date, a date already past, or no verbatim quote to show.
    static func letterFrom(dateIso: String?, action: String, quote: String, sender: String?, today: SDay) -> SettledLetter? {
        guard let iso = dateIso?.trimmingCharacters(in: .whitespacesAndNewlines),
              iso.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
              let date = SDay(iso: iso), date.description == iso, date >= today else { return nil }
        let q = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return nil }
        var title = action.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = q }
        if title.count > 120 {
            title = String(title.prefix(119)).trimmingCharacters(in: .whitespaces) + "…"
        }
        let s = sender?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettledLetter(id: letterId(date, q), date: date, title: title, quote: q,
                             sender: (s?.isEmpty ?? true) ? nil : s, addedOn: today)
    }

    /// Timeline rows for letters the user added from the document scanner.
    static func letterRows(_ letters: [SettledLetter], today: SDay) -> [SettledDeadline] {
        letters.map { l in
            let rule = SettledRule(
                id: "letter_\(l.id)", country: "ES", category: .LETTER, topics: [], appliesTo: SettledAppliesTo(),
                trigger: .info, remindersDaysBefore: letterReminders, tier: .FREE, title: l.title, explanation: l.quote,
                checklist: [], sourceUrl: "", secondaryUrl: nil, lastVerified: l.addedOn, disputed: false,
                variesByRegion: false, partnerCta: nil, action: nil)
            return SettledDeadline(rule: rule, date: l.date, daysUntil: today.days(until: l.date),
                                   reminderDates: letterReminders.sorted(by: >).map { l.date.plusDays(-$0) }, explanation: l.quote)
        }
    }

    static func timeline(_ p: SettledProfile, rules: SettledRules, today: SDay, letters: [SettledLetter] = []) -> [SettledDeadline] {
        let a = anchors(p)
        return (rules.rules
            .filter { applies($0, p, anchors: a) }
            .compactMap { rule -> SettledDeadline? in
                let d = date(for: rule.trigger, anchors: a, today: today)
                if rule.trigger != .info && d == nil { return nil }
                return SettledDeadline(
                    rule: rule, date: d,
                    daysUntil: d.map { today.days(until: $0) },
                    reminderDates: d.map { day in rule.remindersDaysBefore.sorted(by: >).map { day.plusDays(-$0) } } ?? [],
                    explanation: fill(rule.explanation, rules.values))
            } + letterRows(letters, today: today))
            .sorted { x, y in
                switch (x.date, y.date) {
                case (nil, nil): return x.rule.id < y.rule.id
                case (nil, _): return false
                case (_, nil): return true
                case let (a?, b?): return a == b ? x.rule.id < y.rule.id : a < b
                }
            }
    }

    /// Funds a permit asks for, for the applicant plus `familyMembers` people.
    static func fundsNeeded(_ f: SettledFundsRule, familyMembers: Int) -> SettledFundsNeeded {
        let n = max(familyMembers, 0)
        let pct = Double(f.applicantPct + (n >= 1 ? f.firstFamilyPct : 0) + max(n - 1, 0) * f.otherFamilyPct)
        if f.basis == "annual" {
            let annual = f.indexAnnualEur * pct / 100
            return SettledFundsNeeded(monthlyEur: annual / 12, annualEur: annual, basis: f.basis, disputed: f.disputed)
        }
        let monthly = f.indexMonthlyEur * pct / 100
        return SettledFundsNeeded(monthlyEur: monthly, annualEur: monthly * 12, basis: f.basis, disputed: f.disputed)
    }

    /// Java/Kotlin String.hashCode over UTF-16 units. Stable across launches, unlike Swift hashValue.
    static func stableHash(_ s: String) -> Int32 {
        var h: Int32 = 0
        for u in s.utf16 { h = h &* 31 &+ Int32(u) }
        return h
    }

    /// Stable key for one checklist item: a reworded item starts unticked again. Same value as Android.
    static func readinessKey(_ ruleId: String, _ item: String) -> String {
        "\(ruleId)|\(stableHash(item.trimmingCharacters(in: .whitespacesAndNewlines)))"
    }

    static func readiness(_ ruleId: String, _ checklist: [String], ticked: Set<String>) -> (ready: Int, total: Int) {
        (checklist.filter { ticked.contains(readinessKey(ruleId, $0)) }.count, checklist.count)
    }

    /// "Q1" (January to March) or "Q4" (October to December); nil outside check-up season.
    static func reviewSeason(_ today: SDay) -> String? {
        switch today.month {
        case 1...3: return "Q1"
        case 10...12: return "Q4"
        default: return nil
        }
    }

    /// Storage key for one check-up, e.g. "2026-Q4".
    static func reviewPeriod(_ today: SDay) -> String? { reviewSeason(today).map { "\(today.year)-\($0)" } }

    /// Questions for this profile and season, most urgent first.
    static func reviewQuestions(_ rules: SettledRules, _ p: SettledProfile, season: String) -> [SettledReviewQuestion] {
        let a = anchors(p)
        let byId = Dictionary(rules.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rules.review
            .filter { q in q.seasons.contains(season) && q.ruleIds.contains { id in byId[id].map { applies($0, p, anchors: a) } ?? false } }
            .sorted { ($0.priority, $0.id) < ($1.priority, $1.id) }
    }

    /// First rule behind a question that applies to the profile (its source is the question's source).
    static func reviewRule(_ rules: SettledRules, _ p: SettledProfile, _ q: SettledReviewQuestion) -> SettledRule? {
        let a = anchors(p)
        for id in q.ruleIds {
            if let r = rules.rules.first(where: { $0.id == id }), applies(r, p, anchors: a) { return r }
        }
        return nil
    }

    static func reviewResult(_ questions: [SettledReviewQuestion], answers: [String: Bool]) -> SettledReviewResult {
        let answered = questions.filter { answers[$0.id] != nil }
        return SettledReviewResult(yes: answered.filter { answers[$0.id] == true }.count, answered: answered.count,
                                   total: questions.count, gaps: questions.filter { answers[$0.id] == false })
    }

    /// Rows that may go to the Localista bridge doc: Digital ID rows stay on the device.
    static func bridgeRows(_ timeline: [SettledDeadline]) -> [SettledDeadline] {
        timeline.filter { $0.rule.category != .DIGITAL_ID && $0.rule.category != .LETTER }
    }

    static func nextDeadlines(_ timeline: [SettledDeadline], n: Int = 3) -> [SettledDeadline] {
        Array(timeline.filter { $0.date != nil && !$0.isPast }.prefix(n))
    }

    static func topics(_ timeline: [SettledDeadline]) -> [String] {
        Array(Set(timeline.flatMap { $0.rule.topics })).sorted()
    }

    /// Replaces {key} with values from the rules file. Unknown keys stay.
    static func fill(_ text: String, _ values: [String: String]) -> String {
        var out = text
        for (k, v) in values { out = out.replacingOccurrences(of: "{\(k)}", with: v) }
        return out
    }

    // MARK: Parsing

    enum ParseError: Error { case bad(String) }

    /// `lang` is the app language ("es" for Spanish). With "es", each rule's optional "es" block
    /// (title, explanation, checklist) and "values_es" replace the English text; facts stay the same.
    static func parse(_ data: Data, lang: String = "en") throws -> SettledRules {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError.bad("root") }
        let country = o["country"] as? String ?? "ES"
        let es = lang == "es"
        var values = (o["values"] as? [String: Any] ?? [:]).mapValues { "\($0)" }
        if es { values.merge((o["values_es"] as? [String: Any] ?? [:]).mapValues { "\($0)" }) { _, new in new } }
        guard let t = o["tracker"] as? [String: Any] else { throw ParseError.bad("tracker") }
        func int(_ k: String) throws -> Int { guard let v = t[k] as? Int else { throw ParseError.bad("tracker.\(k)") }; return v }
        let tracker = SettledTrackerConfig(
            taxThresholdDays: try int("tax_threshold_days"), warnDaysInCountry: try int("warn_days_in_country"),
            dnvAbsenceLimitDays: try int("dnv_absence_limit_days"), warnAbsenceDays: try int("warn_absence_days"),
            generalAbsenceLimitDays: try int("general_absence_limit_days"), warnTotalAbsenceDays: try int("warn_total_absence_days"))
        let skus = o["skus"] as? [String: String] ?? [:]
        let rules = try (o["rules"] as? [[String: Any]] ?? []).map { try parseRule($0, country, es: es) }
        var funds: [PermitType: SettledFundsRule] = [:]
        for (k, v) in o["funds"] as? [String: Any] ?? [:] where !k.hasPrefix("_") {
            guard let type = PermitType(rawValue: k), let x = v as? [String: Any],
                  let index = x["index"] as? String,
                  let monthly = (x["index_monthly_eur"] as? NSNumber)?.doubleValue,
                  let annual = (x["index_annual_eur"] as? NSNumber)?.doubleValue,
                  let ap = x["applicant_pct"] as? Int, let fp = x["first_family_pct"] as? Int, let op = x["other_family_pct"] as? Int,
                  let basis = x["basis"] as? String, let src = x["source_url"] as? String,
                  let verified = (x["last_verified"] as? String).flatMap(SDay.init(iso:)) else { throw ParseError.bad("funds \(k)") }
            funds[type] = SettledFundsRule(index: index, indexMonthlyEur: monthly, indexAnnualEur: annual, applicantPct: ap,
                                           firstFamilyPct: fp, otherFamilyPct: op, basis: basis, sourceUrl: src,
                                           lastVerified: verified, disputed: x["disputed"] as? Bool ?? false)
        }
        let review = try (o["review"] as? [[String: Any]] ?? []).map { q -> SettledReviewQuestion in
            let tr = es ? q["es"] as? [String: Any] : nil
            guard let id = q["id"] as? String, let ruleIds = q["rule_ids"] as? [String], let seasons = q["seasons"] as? [String],
                  let priority = q["priority"] as? Int, let text = q["text"] as? String, let task = q["task"] as? String
            else { throw ParseError.bad("review") }
            return SettledReviewQuestion(id: id, ruleIds: ruleIds, seasons: Set(seasons), priority: priority,
                                         text: (tr?["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? text,
                                         task: (tr?["task"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? task)
        }
        return SettledRules(version: o["version"] as? Int ?? 1, country: country, values: values, tracker: tracker, rules: rules, skus: skus, funds: funds, review: review)
    }

    private static func parseRule(_ r: [String: Any], _ defaultCountry: String, es: Bool = false) throws -> SettledRule {
        let t = es ? r["es"] as? [String: Any] : nil
        guard let id = r["id"] as? String else { throw ParseError.bad("rule id") }
        guard let tr = r["trigger"] as? [String: Any], let type = tr["type"] as? String else { throw ParseError.bad("\(id) trigger") }
        let trigger: SettledTrigger
        switch type {
        case "anchor":
            guard let anchor = tr["anchor"] as? String else { throw ParseError.bad("\(id) anchor") }
            trigger = .anchor(anchor: anchor, years: tr["years"] as? Int ?? 0, months: tr["months"] as? Int ?? 0,
                              days: tr["days"] as? Int ?? 0, repeatMonths: tr["repeat_months"] as? Int ?? 0,
                              alignYearEnd: tr["align_year_end"] as? Bool ?? false,
                              notAfter: (tr["not_after"] as? String).flatMap(SDay.init(iso:)))
        case "annual":
            guard let m = tr["month"] as? Int, let d = tr["day"] as? Int else { throw ParseError.bad("\(id) annual") }
            trigger = .annual(month: m, day: d)
        case "info":
            trigger = .info
        default:
            throw ParseError.bad("\(id) unknown trigger \(type)")
        }
        let a = r["applies_to"] as? [String: Any] ?? [:]
        func set<T: RawRepresentable & Hashable>(_ k: String, _: T.Type) throws -> Set<T>? where T.RawValue == String {
            guard let arr = a[k] as? [String] else { return nil }
            return Set(try arr.map { guard let v = T(rawValue: $0) else { throw ParseError.bad("\(id) \(k) \($0)") }; return v })
        }
        let applies = SettledAppliesTo(
            permitTypes: try set("permit_types", PermitType.self),
            nationalities: try set("nationalities", Nationality.self),
            licenceCountries: try set("licence_countries", LicenceCountry.self),
            ageBrackets: try set("age_brackets", AgeBracket.self),
            usTaxpayer: a["us_taxpayer"] as? Bool,
            beckham: a["beckham"] as? Bool,
            requiresAnchors: Set(a["requires_anchors"] as? [String] ?? []),
            fnmtKinds: try set("fnmt_kinds", FnmtKind.self))
        guard let cat = (r["category"] as? String).flatMap(SettledCategory.init(rawValue:)),
              let tier = (r["tier"] as? String).flatMap(SettledTier.init(rawValue:)),
              let title = (t?["title"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? r["title"] as? String,
              let explanation = (t?["explanation"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? r["explanation"] as? String,
              let source = r["source_url"] as? String,
              let verified = (r["last_verified"] as? String).flatMap(SDay.init(iso:)) else { throw ParseError.bad("\(id) fields") }
        func ctaOf(_ key: String) -> SettledPartnerCta? { (r[key] as? [String: Any]).flatMap { c -> SettledPartnerCta? in
            guard let ids = c["partner_ids"] as? [String], let from = c["show_from_days_before"] as? Int else { return nil }
            return SettledPartnerCta(partnerIds: ids, showFromDaysBefore: from)
        } }
        let cta = ctaOf("partner_cta")
        let secondary = (r["secondary_url"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let action = (r["action"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return SettledRule(
            id: id, country: r["country"] as? String ?? defaultCountry, category: cat, topics: r["topics"] as? [String] ?? [],
            appliesTo: applies, trigger: trigger, remindersDaysBefore: r["reminders_days_before"] as? [Int] ?? [],
            tier: tier, title: title, explanation: explanation, checklist: t?["checklist"] as? [String] ?? r["checklist"] as? [String] ?? [],
            sourceUrl: source, secondaryUrl: secondary, lastVerified: verified,
            disputed: r["disputed"] as? Bool ?? false, variesByRegion: r["varies_by_region"] as? Bool ?? false,
            partnerCta: cta, insuranceCta: ctaOf("insurance_cta"), action: action)
    }
}

// MARK: - Days in Spain tracker

struct SettledTrip: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var left: SDay
    var returned: SDay?
}

enum TrackerWarning: String, CaseIterable { case NEAR_TAX_THRESHOLD, LONG_ABSENCE_DNV, TOTAL_ABSENCE_HIGH }

struct TrackerSummary: Equatable {
    let year: Int
    let daysInCountry: Int
    let daysAbroad: Int
    let longestAbsence: Int
    let currentAbsence: Int?
    let warnings: Set<TrackerWarning>
}

/// Leaving and return days count as days in Spain; only full days between are abroad.
/// An open trip is abroad from the day after leaving through today. Days before arrival don't count.
enum DaysTracker {
    private static func abroadDays(_ t: SettledTrip, from: SDay, to: SDay, today: SDay) -> Int {
        let firstAway = t.left.plusDays(1)
        let lastAway = t.returned?.plusDays(-1) ?? today
        let start = max(firstAway, from), end = min(lastAway, to)
        return end < start ? 0 : start.days(until: end) + 1
    }

    private static func tripLength(_ t: SettledTrip, today: SDay) -> Int {
        let firstAway = t.left.plusDays(1)
        let lastAway = t.returned?.plusDays(-1) ?? today
        return lastAway < firstAway ? 0 : firstAway.days(until: lastAway) + 1
    }

    static func summary(trips: [SettledTrip], arrival: SDay, year: Int, today: SDay,
                        config: SettledTrackerConfig, permitType: PermitType) -> TrackerSummary {
        let yearStart = max(SDay(year: year, month: 1, day: 1), arrival)
        let yearEnd = min(SDay(year: year, month: 12, day: 31), today)
        let span = yearEnd < yearStart ? 0 : yearStart.days(until: yearEnd) + 1
        let abroad = min(trips.reduce(0) { $0 + abroadDays($1, from: yearStart, to: yearEnd, today: today) }, span)
        let inCountry = span - abroad
        let thisYear = trips.filter { abroadDays($0, from: yearStart, to: yearEnd, today: today) > 0 }
        let longest = thisYear.map { tripLength($0, today: today) }.max() ?? 0
        let open = trips.first { $0.returned == nil && $0.left <= today }.map { tripLength($0, today: today) }
        var w = Set<TrackerWarning>()
        if inCountry >= config.warnDaysInCountry { w.insert(.NEAR_TAX_THRESHOLD) }
        if permitType == .DNV && trips.contains(where: { tripLength($0, today: today) >= config.warnAbsenceDays }) { w.insert(.LONG_ABSENCE_DNV) }
        if abroad >= config.warnTotalAbsenceDays { w.insert(.TOTAL_ABSENCE_HIGH) }
        return TrackerSummary(year: year, daysInCountry: inCountry, daysAbroad: abroad, longestAbsence: longest, currentAbsence: open, warnings: w)
    }

    /// nil when fine, else "return_before_leave" or "overlap".
    static func validate(_ new: SettledTrip, existing: [SettledTrip]) -> String? {
        if let r = new.returned, r < new.left { return "return_before_leave" }
        let far = SDay(year: 9999, month: 12, day: 31)
        let newEnd = new.returned ?? far
        for t in existing where t.id != new.id {
            let end = t.returned ?? far
            if new.left < end && t.left < newEnd { return "overlap" }
        }
        return nil
    }
}

// MARK: - Pure helpers used by SettledStore (kept here so they test without Firebase)

/// Pure deep link parsing: gothere://settled -> "", gothere://settled/rule/<id> -> id, else nil.
enum SettledDeepLinkParser {
    static func rule(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "gothere", url.host?.lowercased() == "settled" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if parts.count >= 2, parts[0] == "rule", parts[1].range(of: "^[a-z0-9_]{1,64}$", options: .regularExpression) != nil {
            return parts[1]
        }
        return ""
    }
}

/// Which local reminders to schedule (future only). Pure, unit tested.
enum SettledReminderPlan {
    static let prefix = "settled_"

    struct Item: Equatable {
        let ruleId: String
        let on: SDay
        let daysBefore: Int
        var identifier: String { "\(SettledReminderPlan.prefix)\(ruleId)_\(daysBefore)" }
    }

    static func plan(_ timeline: [SettledDeadline], today: SDay) -> [Item] {
        timeline.flatMap { d -> [Item] in
            guard let date = d.date else { return [] }
            return d.rule.remindersDaysBefore.compactMap { before in
                let on = date.plusDays(-before)
                return on < today ? nil : Item(ruleId: d.rule.id, on: on, daysBefore: before)
            }
        }
    }
}

/// A deadline the user added from a scanned letter. Device only: never synced, never in the
/// Localista doc. `quote` is the verbatim sentence from the letter. Twin of Android LetterDeadline.
struct SettledLetter: Codable, Equatable, Identifiable {
    let id: String
    let date: SDay
    let title: String
    let quote: String
    let sender: String?
    let addedOn: SDay
}
