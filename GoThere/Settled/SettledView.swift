import SwiftUI

private let countryId = "spain"

private func formatted(_ d: SDay) -> String {
    let f = DateFormatter()
    f.dateStyle = .medium
    f.timeStyle = .none
    return f.string(from: Calendar.current.date(from: DateComponents(year: d.year, month: d.month, day: d.day)) ?? Date())
}

/// Settled mode home: the move complete form when there is no profile, otherwise the
/// timeline, renewal pack, tax calendar, days tracker and Localista card. Twin of
/// Android SettledScreen. `highlightRule` comes from gothere://settled/rule/<id>.
struct SettledView: View {
    var highlightRule: String?
    @EnvironmentObject var purchaseManager: PurchaseManager
    @ObservedObject private var store = SettledStore.shared
    @ObservedObject private var partners = PartnerLinks.shared
    @State private var editing = false
    @State private var showPaywall = false
    @State private var expanded: Set<String> = []

    private var paid: Bool { purchaseManager.hasSettledAccess }

    var body: some View {
        Group {
            if let p = store.profile, !editing {
                timeline(p)
            } else {
                SettledProfileForm(initial: store.profile) { saved in
                    store.save(saved)
                    editing = false
                } onCancel: { if store.profile != nil { editing = false } }
            }
        }
        .navigationTitle(Text("Settled in Spain"))
        .sheet(isPresented: $showPaywall) { PaywallView(source: Analytics.paywallSource).environmentObject(purchaseManager) }
        .task { await partners.refresh() }
        .onAppear { if let r = highlightRule, !r.isEmpty { expanded.insert(r) } }
    }

    private func openPaywall(_ source: String) {
        Analytics.paywallSource = source
        showPaywall = true
    }

    @ViewBuilder
    private func timeline(_ p: SettledProfile) -> some View {
        let tl = store.timeline()
        let main = tl.filter { $0.rule.category != .TAX_ES && $0.rule.category != .TAX_US }
        let tax = tl.filter { $0.rule.category == .TAX_ES || $0.rule.category == .TAX_US }
        ScrollViewReader { proxy in
            List {
                Section {
                    Text("General information, not legal or tax advice. Rules change; check the source or a professional before you act.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Edit details") { editing = true }
                    if !paid {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("See your full timeline, renewal pack, tax calendar and days tracker. Reminders stay free.")
                            Button("Unlock Settled") { openPaywall("settled") }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                Section("Your timeline") {
                    ForEach(main) { d in
                        Group {
                            if d.rule.category == .LETTER { letterRow(d) } else { deadlineRow(d) }
                        }.id(d.rule.id)
                    }
                    if p.permitExpiry == nil {
                        Text("Add your TIE / permit expiry date to see more deadlines.").font(.footnote)
                    } else if p.padron == nil {
                        Text("Add your padrón registration date to see more deadlines.").font(.footnote)
                    }
                }
                Section("Renewal pack") { RenewalPackView(profile: p, timeline: tl, paid: paid, openPaywall: openPaywall) }
                Section("Tax calendar") { ForEach(tax) { d in deadlineRow(d).id(d.rule.id) } }
                Section("Days in Spain") { DaysTrackerView(profile: p, paid: paid, openPaywall: openPaywall) }
                if let rules = store.rules, let period = SettledEngine.reviewPeriod(.today()),
                   !SettledEngine.reviewQuestions(rules, p, season: String(period.suffix(2))).isEmpty {
                    Section("Quarterly check-up") {
                        ReviewView(profile: p, rules: rules, period: period, paid: paid, openPaywall: openPaywall)
                    }
                }
                Section { LocalistaCard(placement: "settled") }
                Section {
                    Button("Leave Settled mode", role: .destructive) { store.clear() }
                }
            }
            .onAppear {
                if let r = highlightRule, !r.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { withAnimation { proxy.scrollTo(r, anchor: .top) } }
                }
            }
        }
    }

    private func whenText(_ d: SettledDeadline) -> String {
        guard let date = d.date, let days = d.daysUntil else { return String(localized: "Ongoing") }
        let when: String
        if days == 0 { when = String(localized: "Today") }
        else if days > 0 { when = String(localized: "in \(days) days") }
        else { when = String(localized: "\(-days) days ago") }
        return "\(formatted(date)) · \(when)"
    }

    /// A deadline added from a scanned letter: the letter's own words, no official source link.
    private func letterRow(_ d: SettledDeadline) -> some View {
        let sender = store.letters.first { "letter_\($0.id)" == d.rule.id }?.sender
        return VStack(alignment: .leading, spacing: 6) {
            Text(d.rule.title).font(.subheadline.weight(.semibold))
            Text(whenText(d)).font(.footnote).foregroundStyle(d.isPast ? .red : .secondary)
            Text("From a letter you scanned").font(.caption).foregroundStyle(.tint)
            if let sender { Text("From: \(sender)").font(.footnote) }
            Text("What the letter says").font(.caption)
            Text("“\(d.explanation)”").font(.footnote).italic()
            Text("Added from your scan. Check the letter itself before you act: GoThere does not verify it. Kept on this phone only.")
                .font(.caption2).foregroundStyle(.secondary)
            Button("Remove", role: .destructive) {
                store.removeLetter(String(d.rule.id.dropFirst("letter_".count)))
                Analytics.log(.letterDeadlineRemoved)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func deadlineRow(_ d: SettledDeadline) -> some View {
        let locked = d.rule.tier == .PAID && !paid
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(d.rule.title).font(.subheadline.weight(.semibold))
                Spacer()
                if locked { Image(systemName: "lock.fill").accessibilityLabel(Text("Unlock with GoThere Settled")) }
            }
            if locked {
                Text("Unlock with GoThere Settled").font(.caption).foregroundStyle(Color.accentColor)
            } else {
                Text(whenText(d)).font(.callout).foregroundStyle(d.isPast ? .red : .secondary)
                if d.rule.disputed || d.rule.variesByRegion {
                    Label("Varies / check with a professional", systemImage: "info.circle")
                        .font(.caption).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                }
                if expanded.contains(d.rule.id) { details(d) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if locked { openPaywall("settled_\(d.rule.id)") }
            else if expanded.contains(d.rule.id) { expanded.remove(d.rule.id) } else { expanded.insert(d.rule.id) }
        }
        .listRowBackground(d.rule.id == highlightRule ? Color.accentColor.opacity(0.08) : nil)
    }

    @ViewBuilder
    private func details(_ d: SettledDeadline) -> some View {
        if d.isPast {
            Text("This date has passed. Update your dates if you already did this.").font(.caption).foregroundStyle(.red)
        }
        Text(d.explanation).font(.callout)
        Text("Last checked: \(formatted(d.rule.lastVerified))").font(.caption2).foregroundStyle(.secondary)
        HStack {
            if let u = URL(string: d.rule.sourceUrl) { Link("Official source", destination: u) }
            if let s = d.rule.secondaryUrl, let u = URL(string: s) { Link("More info", destination: u) }
        }.font(.footnote)
        if d.rule.action == "passdgt" {
            Button("Practice the DGT test with PassDGT") { CrossPromo.open(.passdgt, placement: .settled, countryId: countryId) }
                .buttonStyle(.bordered)
        }
        PartnerCtaButton(deadline: d, label: "Get help with this", placement: "timeline")
        Text("General information, not legal or tax advice. Rules change; check the source or a professional before you act.")
            .font(.caption2).foregroundStyle(.secondary)
    }
}

/// Help (gestor/tax) CTA, then health insurance CTA, for one deadline. Each hides itself when not live.
struct PartnerCtaButton: View {
    let deadline: SettledDeadline
    let label: LocalizedStringKey
    let placement: String

    var body: some View {
        PartnerCtaSingle(deadline: deadline, cta: deadline.rule.partnerCta, label: label, placement: placement, kind: "help")
        PartnerCtaSingle(deadline: deadline, cta: deadline.rule.insuranceCta, label: "Compare health insurance", placement: placement, kind: "insurance")
    }
}

/// First live partner for one CTA, inside its window. Hidden when none is live in the app feed.
private struct PartnerCtaSingle: View {
    let deadline: SettledDeadline
    let cta: SettledPartnerCta?
    let label: LocalizedStringKey
    let placement: String
    let kind: String
    @ObservedObject private var partners = PartnerLinks.shared

    var body: some View {
        if let hit = SettledPartnerCta.pick(cta, daysUntil: deadline.daysUntil, urlFor: { partners.url(forPartnerId: $0, countryId: countryId) }) {
            let props: [String: Any] = ["partner": hit.0, "rule_id": deadline.rule.id, "placement": placement, "kind": kind]
            VStack(alignment: .leading, spacing: 2) {
                Button(label) {
                    Analytics.log(.partnerCtaClicked, properties: props.merging(["is_partner": true]) { $1 })
                    Analytics.affiliateClicked(hit.0, placement: "settled_\(placement)", destination: countryId)
                    UIApplication.shared.open(hit.1)
                }.buttonStyle(.borderedProminent)
                Text("Partner link: GoThere may earn a commission at no extra cost to you.").font(.caption2).foregroundStyle(.secondary)
            }
            .onAppear { Analytics.log(.partnerCtaShown, properties: props) }
        }
    }
}

struct RenewalPackView: View {
    let profile: SettledProfile
    let timeline: [SettledDeadline]
    let paid: Bool
    let openPaywall: (String) -> Void
    @State private var added = false
    @ObservedObject private var store = SettledStore.shared

    private var renewal: SettledDeadline? { timeline.first { $0.rule.id.hasPrefix("es_permit_renewal_") } }

    var body: some View {
        Group {
            if let renewal {
                FundsLineView(profile: profile, funds: store.rules?.funds[profile.permitType])
                if paid {
                    Text("What you need for your renewal. Add it to your task list to tick things off.").font(.footnote)
                    let r = SettledEngine.readiness(renewal.rule.id, renewal.rule.checklist, ticked: store.readyKeys)
                    Text("\(r.ready) of \(r.total) ready").font(.subheadline.bold())
                    ProgressView(value: r.total == 0 ? 0 : Double(r.ready), total: Double(max(r.total, 1)))
                    ForEach(renewal.rule.checklist, id: \.self) { item in
                        let key = SettledEngine.readinessKey(renewal.rule.id, item)
                        let on = store.readyKeys.contains(key)
                        Button {
                            store.setReady(key, !on)
                            if !on {
                                let n = SettledEngine.readiness(renewal.rule.id, renewal.rule.checklist, ticked: store.readyKeys)
                                Analytics.log(.renewalItemReady, properties: ["permit_type": profile.permitType.rawValue, "ready": n.ready, "total": n.total])
                            }
                        } label: {
                            Label(item, systemImage: on ? "checkmark.square.fill" : "square")
                        }.buttonStyle(.plain)
                    }
                    Button(added ? "Added to your tasks" : "Add to my tasks") { addTasks(renewal) }.disabled(added)
                    PartnerCtaButton(deadline: renewal, label: "Get help with your renewal", placement: "renewal_pack")
                } else {
                    Button { openPaywall("settled_renewal_pack") } label: { Label("Unlock with GoThere Settled", systemImage: "lock.fill") }
                }
            } else {
                Text("Add your permit expiry date to build your renewal pack.").font(.footnote)
            }
        }
        .onAppear {
            if renewal != nil { Analytics.log(.renewalPackOpened, properties: ["permit_type": profile.permitType.rawValue, "locked": !paid]) }
        }
    }

    private func addTasks(_ r: SettledDeadline) {
        guard let date = r.date else { return }
        let due = date.plusMonths(-2).date
        let tasks = r.rule.checklist.map {
            TaskItem(title: $0, category: "Phase 5: Residency Follow-up", dueAt: due, countryId: countryId,
                     links: [AppLink(label: "Source", url: r.rule.sourceUrl)])
        }
        Task {
            do { try await TaskRepository.shared.insertTasks(tasks); added = true } catch { }
        }
    }
}

/// Quarterly check-up (Q1 / Q4). Twin of Android ReviewSection. Free shows the 3 most urgent gaps;
/// paid shows every gap and can add them to tasks. Answers stay on the device.
struct ReviewView: View {
    let profile: SettledProfile
    let rules: SettledRules
    let period: String
    let paid: Bool
    let openPaywall: (String) -> Void
    @ObservedObject private var store = SettledStore.shared
    @State private var added = false

    private var season: String { String(period.suffix(2)) }
    private var questions: [SettledReviewQuestion] { SettledEngine.reviewQuestions(rules, profile, season: season) }

    var body: some View {
        let answers = store.reviewAnswers(period)
        let result = SettledEngine.reviewResult(questions, answers: answers)
        Text("A few quick questions to catch problems before they become deadlines. Your answers stay on this phone.").font(.footnote)
        ForEach(questions) { q in
            VStack(alignment: .leading, spacing: 6) {
                Text(q.text)
                Picker(q.text, selection: Binding(
                    get: { answers[q.id] },
                    set: { v in if let v { answer(q.id, v) } })) {
                    Text("Yes").tag(Bool?.some(true)); Text("No").tag(Bool?.some(false))
                }
                .pickerStyle(.segmented).labelsHidden()
            }
        }
        if result.complete {
            Text("\(result.yes) of \(result.total) in order").font(.subheadline.bold())
            ProgressView(value: Double(result.scorePct), total: 100)
            if result.gaps.isEmpty {
                Text("All in order. See you next quarter.")
            } else {
                Text("To sort out").font(.subheadline.bold())
                let shown = paid ? result.gaps : Array(result.gaps.prefix(3))
                ForEach(shown) { q in
                    HStack {
                        Text("• \(q.task)")
                        Spacer()
                        if let r = SettledEngine.reviewRule(rules, profile, q), let u = URL(string: r.sourceUrl) {
                            Link("Official source", destination: u).font(.footnote)
                        }
                    }
                }
                if !paid, result.gaps.count > shown.count {
                    Button { openPaywall("settled_review") } label: {
                        Label("\(result.gaps.count - shown.count) more with GoThere Settled", systemImage: "lock.fill")
                    }
                } else if paid {
                    Button(added ? "Added to your tasks" : "Add to my tasks") { addTasks(result.gaps) }.disabled(added)
                }
            }
        }
    }

    private func answer(_ id: String, _ yes: Bool) {
        store.setReviewAnswer(period, id: id, yes: yes)
        let r = SettledEngine.reviewResult(questions, answers: store.reviewAnswers(period))
        if r.complete, store.markReviewLogged(period) {
            Analytics.log(.reviewCompleted, properties: ["season": season, "score": r.scorePct, "gaps": r.gaps.count, "locked": !paid])
        }
    }

    private func addTasks(_ gaps: [SettledReviewQuestion]) {
        let today = SDay.today()
        let quarterEnd = SDay(year: today.year, month: season == "Q1" ? 3 : 12, day: 31)
        let tasks = gaps.map { q in
            TaskItem(title: q.task, category: "Phase 5: Residency Follow-up", dueAt: quarterEnd.date, countryId: countryId,
                     links: SettledEngine.reviewRule(rules, profile, q).map { [AppLink(label: "Source", url: $0.sourceUrl)] } ?? [])
        }
        Task {
            do { try await TaskRepository.shared.insertTasks(tasks); added = true } catch { }
        }
    }
}

/// Money the NLV / DNV renewal asks for, for this household. Free. Hidden for other permits.
struct FundsLineView: View {
    let profile: SettledProfile
    let funds: SettledFundsRule?

    private func eur(_ v: Double, _ decimals: Int) -> String {
        v.formatted(.currency(code: "EUR").precision(.fractionLength(decimals)))
    }

    var body: some View {
        if let f = funds {
            let family = profile.familyMembers ?? 0
            let need = SettledEngine.fundsNeeded(f, familyMembers: family)
            let d = (need.annualEur.truncatingRemainder(dividingBy: 1) == 0 && need.monthlyEur.truncatingRemainder(dividingBy: 1) == 0) ? 0 : 2
            VStack(alignment: .leading, spacing: 4) {
                Text("Money you need to show").font(.subheadline.bold())
                if need.basis == "annual" {
                    Text("At least \(eur(need.annualEur, d)) a year for you and \(family) family members.")
                } else if need.disputed {
                    // Offices count the year differently, so show only the monthly figure the source states.
                    Text("At least \(eur(need.monthlyEur, d)) a month for you and \(family) family members.")
                } else {
                    Text("At least \(eur(need.monthlyEur, d)) a month (\(eur(need.annualEur, d)) a year) for you and \(family) family members.")
                }
                if need.disputed {
                    Text("The rule is a percentage of the minimum wage. Offices differ on whether they check it per month or per year, so ask yours before you apply.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let url = URL(string: f.sourceUrl) { Link("Official source", destination: url).font(.footnote) }
            }
        }
    }
}

struct DaysTrackerView: View {
    let profile: SettledProfile
    let paid: Bool

    /// "1 day" / "N days" (plural variations in Localizable.xcstrings, key "%lld days").
    private func days(_ n: Int) -> String { String(localized: "\(n) days") }
    let openPaywall: (String) -> Void
    @ObservedObject private var store = SettledStore.shared
    @State private var adding = false

    var body: some View {
        if !paid {
            Button { openPaywall("settled_days_tracker") } label: { Label("Unlock with GoThere Settled", systemImage: "lock.fill") }
        } else if let config = store.rules?.tracker {
            let today = SDay.today()
            let s = DaysTracker.summary(trips: store.trips, arrival: profile.arrival, year: today.year, today: today, config: config, permitType: profile.permitType)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(days(s.daysInCountry)) in Spain in \(String(s.year))").font(.headline)
                Text("Tax residency starts above \(config.taxThresholdDays) days.").font(.caption)
                Text("\(days(s.daysAbroad)) abroad this year")
                Text("Longest absence: \(days(s.longestAbsence))")
                if let cur = s.currentAbsence { Text("Away now: \(days(cur))") }
                ForEach(Array(s.warnings).sorted { $0.rawValue < $1.rawValue }, id: \.self) { w in
                    Text(warningText(w)).font(.caption).foregroundStyle(.red)
                }
                Text("The days you leave and come back count as days in Spain.").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(store.trips) { t in
                HStack {
                    Text("\(formatted(t.left)) → \(t.returned.map(formatted) ?? String(localized: "Still away"))")
                    Spacer()
                    Button(role: .destructive) { store.deleteTrip(t.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).accessibilityLabel(Text("Delete trip"))
                }
            }
            Button("Add a trip") { adding = true }
                .sheet(isPresented: $adding) { TripForm { store.addTrip($0) } }
            Toggle(isOn: Binding(get: { store.backupOn }, set: { store.setBackup($0) })) {
                VStack(alignment: .leading) {
                    Text("Back up trips to my account")
                    Text("Off: trips stay on this phone only.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func warningText(_ w: TrackerWarning) -> String {
        switch w {
        case .NEAR_TAX_THRESHOLD: return String(localized: "You're close to the tax residency threshold. Check your tax position.")
        case .LONG_ABSENCE_DNV: return String(localized: "An absence is close to 90 days. Digital nomad guidance limits long absences; check before you travel more.")
        case .TOTAL_ABSENCE_HIGH: return String(localized: "You've spent a lot of this year abroad. Non-lucrative renewals need more than 183 days a year in Spain.")
        }
    }
}

struct TripForm: View {
    let onSave: (SettledTrip) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var left = Date()
    @State private var stillAway = false
    @State private var back = Date()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Left Spain", selection: $left, displayedComponents: .date)
                Toggle("Still away", isOn: $stillAway)
                if !stillAway { DatePicker("Back in Spain", selection: $back, displayedComponents: .date) }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(Text("Add a trip"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let t = SettledTrip(left: SDay(left), returned: stillAway ? nil : SDay(back))
                        switch onSave(t) {
                        case "overlap": error = String(localized: "This trip overlaps another one.")
                        case "return_before_leave": error = String(localized: "The return date is before the leave date.")
                        default: dismiss()
                        }
                    }
                }
            }
        }
    }
}

struct LocalistaCard: View {
    let placement: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Get Spain news in plain English").font(.subheadline.weight(.semibold))
            Text("Localista explains new rules, trámites and local news for your city.").font(.footnote)
            Button("Get Localista") {
                Analytics.log(.localistaCardClicked, properties: ["placement": placement])
                CrossPromo.open(.localista, placement: .settled, countryId: countryId)
            }.buttonStyle(.bordered)
        }
    }
}

// MARK: - Profile form

struct SettledProfileForm: View {
    let initial: SettledProfile?
    let onSaved: (SettledProfile) -> Void
    let onCancel: () -> Void

    @State private var permit: PermitType = .NLV
    @State private var arrival = Date()
    @State private var issue: Date?
    @State private var expiry: Date?
    @State private var padron: Date?
    @State private var ss: Date?
    @State private var nat: Nationality = .US
    @State private var lic: LicenceCountry = .US
    @State private var age: AgeBracket = .UNDER_65
    @State private var usTax = true
    @State private var beckham = false
    @State private var fnmtExpiry: Date?
    @State private var fnmtKind: FnmtKind = .UNKNOWN
    @State private var family = 0
    @State private var loaded = false

    init(initial: SettledProfile?, onSaved: @escaping (SettledProfile) -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial; self.onSaved = onSaved; self.onCancel = onCancel
    }

    var body: some View {
        Form {
            Section {
                Text("We use these dates only to work out your deadlines. Optional dates can be added later.").font(.footnote)
            }
            Section("Permit type") {
                Picker("Permit type", selection: $permit) {
                    Text("Non-lucrative").tag(PermitType.NLV)
                    Text("Digital nomad").tag(PermitType.DNV)
                    Text("Student").tag(PermitType.STUDENT)
                    Text("Other").tag(PermitType.OTHER)
                }.pickerStyle(.menu)
            }
            Section("Dates") {
                DatePicker("Arrival date in Spain", selection: $arrival, displayedComponents: .date)
                OptionalDate(label: "TIE / permit issue date", value: $issue)
                OptionalDate(label: "TIE / permit expiry date", value: $expiry)
                OptionalDate(label: "Padrón registration date", value: $padron)
                OptionalDate(label: "Social Security registration date", value: $ss)
            }
            Section("About you") {
                Picker("Nationality", selection: $nat) {
                    Text("US").tag(Nationality.US); Text("UK").tag(Nationality.UK); Text("Other").tag(Nationality.OTHER)
                }
                Picker("Driving licence from", selection: $lic) {
                    Text("US").tag(LicenceCountry.US); Text("UK").tag(LicenceCountry.UK); Text("EU").tag(LicenceCountry.EU)
                    Text("Other").tag(LicenceCountry.OTHER); Text("No licence").tag(LicenceCountry.NONE)
                }
                Picker("Age", selection: $age) {
                    Text("Under 65").tag(AgeBracket.UNDER_65); Text("65 or over").tag(AgeBracket.AGE_65_PLUS)
                }
                Toggle("I file US taxes (US citizen or green card)", isOn: $usTax)
                if permit == .DNV { Toggle("I'm on the Beckham regime", isOn: $beckham) }
                Picker("Family members moving with you", selection: $family) {
                    Text("None").tag(0); Text("1").tag(1); Text("2").tag(2); Text("3").tag(3); Text("4 or more").tag(4)
                }
            }
            Section {
                OptionalDate(label: "Digital certificate (FNMT) expiry date", value: $fnmtExpiry)
                if fnmtExpiry != nil {
                    Picker("Certificate type", selection: $fnmtKind) {
                        Text("RSA").tag(FnmtKind.RSA); Text("ECC").tag(FnmtKind.ECC); Text("Not sure").tag(FnmtKind.UNKNOWN)
                    }
                }
            } header: {
                Text("Digital certificate")
            } footer: {
                Text("Your browser shows the type in the certificate details. Certificates issued before 2026 are RSA. Kept on this phone only.")
            }
            Section {
                Button(initial == nil ? "Save and switch to Settled mode" : "Save") {
                    onSaved(SettledProfile(
                        permitType: permit, permitIssue: issue.map { SDay($0) }, permitExpiry: expiry.map { SDay($0) },
                        arrival: SDay(arrival), padron: padron.map { SDay($0) }, socialSecurity: ss.map { SDay($0) },
                        nationality: nat, licenceCountry: lic, ageBracket: age, usTaxpayer: usTax,
                        beckham: beckham && permit == .DNV,
                        fnmtExpiry: fnmtExpiry.map { SDay($0) }, fnmtKind: fnmtExpiry == nil ? nil : fnmtKind,
                        familyMembers: family))
                }.buttonStyle(.borderedProminent)
                if initial != nil { Button("Cancel", action: onCancel) }
            } footer: {
                Text("General information, not legal or tax advice. Rules change; check the source or a professional before you act.")
            }
        }
        .onChange(of: nat) { if nat == .US { usTax = true } }
        .onAppear {
            guard !loaded, let p = initial else { return }
            loaded = true
            permit = p.permitType; arrival = p.arrival.localDate; issue = p.permitIssue?.localDate; expiry = p.permitExpiry?.localDate
            padron = p.padron?.localDate; ss = p.socialSecurity?.localDate; nat = p.nationality; lic = p.licenceCountry
            age = p.ageBracket; usTax = p.usTaxpayer; beckham = p.beckham
            fnmtExpiry = p.fnmtExpiry?.localDate; fnmtKind = p.fnmtKind ?? .UNKNOWN; family = min(p.familyMembers ?? 0, 4)
        }
    }
}

private struct OptionalDate: View {
    let label: LocalizedStringKey
    @Binding var value: Date?
    var body: some View {
        if let v = value {
            HStack {
                DatePicker(label, selection: Binding(get: { v }, set: { value = $0 }), displayedComponents: .date)
                Button { value = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
            }
        } else {
            Button { value = Date() } label: { HStack { Text(label); Spacer(); Text("Not set").foregroundStyle(.secondary) } }
        }
    }
}

extension SDay {
    /// Noon local time on this day, for DatePicker bindings (avoids zone edge flips).
    var localDate: Date { Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date() }
}

/// Tasks screen entry card (flag on, Spain only).
struct SettledEntryCard: View {
    @ObservedObject private var store = SettledStore.shared
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.profile == nil {
                Text("Already living in Spain?").font(.subheadline.weight(.semibold))
                Text("Switch to Settled mode: we track your permit renewal, padrón, licence and tax dates and remind you before each one.")
                    .font(.footnote)
                Button("I've moved", action: onOpen).buttonStyle(.borderedProminent)
            } else {
                Text("Settled in Spain").font(.subheadline.weight(.semibold))
                if let next = SettledEngine.nextDeadlines(store.timeline().filter { $0.rule.tier == .FREE }, n: 1).first, let d = next.date {
                    Text("Next: \(next.rule.title), \(formatted(d))").font(.footnote)
                }
                Button("Open", action: onOpen).buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.1)))
    }
}
