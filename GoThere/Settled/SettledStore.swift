import Foundation
import UserNotifications
import FirebaseAuth
import FirebaseFirestore
import PostHog

/// Feature flag `settled_mode` (PostHog), off by default. Debug builds can force it on with
/// gothere://settled?debug_flag=1. Twin of Android SettledFlag.
enum SettledFlag {
    static let key = "settled_mode"
    private static let overrideKey = "settled.debug_flag_override"

    static var isOn: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: overrideKey) { return true }
        #endif
        return PostHogSDK.shared.isFeatureEnabled(key)
    }

    static func setDebugOverride(_ on: Bool) {
        #if DEBUG
        UserDefaults.standard.set(on, forKey: overrideKey)
        #endif
    }
}

/// Settled data. Profile: UserDefaults + Firestore users/{uid}/settled/profile (with
/// nextDeadlines and topics for Localista). Trips: on the device only unless the user
/// turns on backup (off by default). Twin of Android SettledStore.
@MainActor
final class SettledStore: ObservableObject {
    static let shared = SettledStore()

    @Published private(set) var profile: SettledProfile?
    @Published private(set) var trips: [SettledTrip] = []
    @Published private(set) var backupOn: Bool
    /// Renewal checklist items the user has ready (device only). Keys from SettledEngine.readinessKey.
    @Published private(set) var readyKeys: Set<String> = []
    /// Deadlines added from scanned letters (device only, never synced).
    @Published private(set) var letters: [SettledLetter] = []

    let rules: SettledRules?

    private let profileKey = "settled.profile.v1"
    private let tripsKey = "settled.trips.v1"
    private let backupKey = "settled.trips.backup"
    private let readyKey = "settled.renewal.ready.v1"
    private let lettersKey = "settled.letters.v1"

    private init() {
        rules = Bundle.main.url(forResource: "es_rules", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? SettledEngine.parse($0, lang: Bundle.main.preferredLocalizations.first?.hasPrefix("es") == true ? "es" : "en") }
        let d = UserDefaults.standard
        profile = d.data(forKey: profileKey).flatMap { try? JSONDecoder().decode(SettledProfile.self, from: $0) }
        trips = (d.data(forKey: tripsKey).flatMap { try? JSONDecoder().decode([SettledTrip].self, from: $0) } ?? [])
            .sorted { $0.left > $1.left }
        backupOn = d.bool(forKey: backupKey)
        readyKeys = Set(d.stringArray(forKey: readyKey) ?? [])
        letters = d.data(forKey: lettersKey).flatMap { try? JSONDecoder().decode([SettledLetter].self, from: $0) } ?? []
    }

    func timeline(today: SDay = .today()) -> [SettledDeadline] {
        guard let profile, let rules else { return [] }
        return SettledEngine.timeline(profile, rules: rules, today: today, letters: letters)
    }

    // MARK: Profile

    func save(_ p: SettledProfile) {
        let first = profile == nil
        profile = p
        UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: profileKey)
        if first { Analytics.log(.settledModeEntered, properties: ["permit_type": p.permitType.rawValue, "source": "form"]) }
        syncProfile()
        rescheduleReminders()
    }

    func setReady(_ key: String, _ ready: Bool) {
        if ready { readyKeys.insert(key) } else { readyKeys.remove(key) }
        UserDefaults.standard.set(Array(readyKeys), forKey: readyKey)
    }

    // MARK: Letter deadlines (device only)

    /// Adds (or replaces, same id) a letter deadline and reschedules reminders.
    func addLetter(_ l: SettledLetter) {
        letters = letters.filter { $0.id != l.id } + [l]
        UserDefaults.standard.set(try? JSONEncoder().encode(letters), forKey: lettersKey)
        rescheduleReminders()
    }

    func removeLetter(_ id: String) {
        letters = letters.filter { $0.id != id }
        UserDefaults.standard.set(try? JSONEncoder().encode(letters), forKey: lettersKey)
        rescheduleReminders()
    }

    // MARK: Quarterly check-up (device only), one dictionary per period such as "2026-Q4"

    private static let reviewPrefix = "settled.review.v1."
    private static let reviewLoggedPrefix = "settled.review.logged."

    func reviewAnswers(_ period: String) -> [String: Bool] {
        UserDefaults.standard.dictionary(forKey: Self.reviewPrefix + period) as? [String: Bool] ?? [:]
    }

    func setReviewAnswer(_ period: String, id: String, yes: Bool) {
        var now = reviewAnswers(period)
        now[id] = yes
        UserDefaults.standard.set(now, forKey: Self.reviewPrefix + period)
        objectWillChange.send()
    }

    /// True the first time it is called for `period`: the completed event fires once per check-up.
    func markReviewLogged(_ period: String) -> Bool {
        let key = Self.reviewLoggedPrefix + period
        if UserDefaults.standard.bool(forKey: key) { return false }
        UserDefaults.standard.set(true, forKey: key)
        return true
    }

    func clear() {
        profile = nil
        trips = []
        backupOn = false
        let d = UserDefaults.standard
        d.removeObject(forKey: profileKey); d.removeObject(forKey: tripsKey); d.removeObject(forKey: backupKey); d.removeObject(forKey: readyKey)
        d.removeObject(forKey: lettersKey); letters = []
        readyKeys = []
        for key in d.dictionaryRepresentation().keys where key.hasPrefix(Self.reviewPrefix) || key.hasPrefix(Self.reviewLoggedPrefix) {
            d.removeObject(forKey: key)
        }
        Self.cancelReminders()
        if let uid = Auth.auth().currentUser?.uid {
            let col = Firestore.firestore().collection("users").document(uid).collection("settled")
            col.document("profile").delete()
            col.document("trips").delete()
        }
    }

    /// Bridge doc for Localista (same Firebase project and uid). Called on save and app open.
    func syncProfile() {
        guard let p = profile, let uid = Auth.auth().currentUser?.uid, let rules else { return }
        // Digital ID rows (FNMT certificate) stay on the device.
        let tl = SettledEngine.bridgeRows(SettledEngine.timeline(p, rules: rules, today: .today()))
        var doc: [String: Any] = [
            "country": p.country, "permitType": p.permitType.rawValue, "arrival": p.arrival.description,
            "nationality": p.nationality.rawValue, "licenceCountry": p.licenceCountry.rawValue,
            "ageBracket": p.ageBracket.rawValue, "usTaxpayer": p.usTaxpayer, "beckham": p.beckham,
            "nextDeadlines": SettledEngine.nextDeadlines(tl).map {
                ["ruleId": $0.rule.id, "title": $0.rule.title, "date": $0.date!.description, "deepLink": $0.deepLink]
            },
            "topics": SettledEngine.topics(tl),
            "rulesVersion": rules.version,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        doc["permitIssue"] = p.permitIssue?.description ?? NSNull()
        doc["permitExpiry"] = p.permitExpiry?.description ?? NSNull()
        doc["padron"] = p.padron?.description ?? NSNull()
        doc["socialSecurity"] = p.socialSecurity?.description ?? NSNull()
        Firestore.firestore().collection("users").document(uid).collection("settled").document("profile").setData(doc, merge: true)
    }

    // MARK: Trips (private by default)

    func addTrip(_ t: SettledTrip) -> String? {
        if let err = DaysTracker.validate(t, existing: trips) { return err }
        trips = (trips + [t]).sorted { $0.left > $1.left }
        persistTrips()
        Analytics.log(.daysTrackerTripAdded, properties: ["open_trip": t.returned == nil])
        return nil
    }

    func deleteTrip(_ id: String) {
        trips.removeAll { $0.id == id }
        persistTrips()
    }

    func setBackup(_ on: Bool) {
        backupOn = on
        UserDefaults.standard.set(on, forKey: backupKey)
        guard let uid = Auth.auth().currentUser?.uid else { return }
        let ref = Firestore.firestore().collection("users").document(uid).collection("settled").document("trips")
        if on { backupTrips() } else { ref.delete() }
    }

    private func persistTrips() {
        UserDefaults.standard.set(try? JSONEncoder().encode(trips), forKey: tripsKey)
        if backupOn { backupTrips() }
    }

    private func backupTrips() {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        let list: [[String: Any]] = trips.map { ["id": $0.id, "left": $0.left.description, "returned": $0.returned?.description ?? NSNull()] }
        Firestore.firestore().collection("users").document(uid).collection("settled").document("trips").setData(["trips": list])
    }

    // MARK: Reminders (free tier)

    /// Clears and reschedules every Settled reminder at 09:00 local. Call on save and app open.
    func rescheduleReminders() {
        Self.cancelReminders {
            Task { @MainActor in
                guard SettledFlag.isOn, self.profile != nil else { return }
                let today = SDay.today()
                let tl = self.timeline(today: today)
                let titles = Dictionary(uniqueKeysWithValues: tl.map { ($0.rule.id, $0.rule.title) })
                let center = UNUserNotificationCenter.current()
                let now = Date()
                for item in SettledReminderPlan.plan(tl, today: today) {
                    let content = UNMutableNotificationContent()
                    content.title = titles[item.ruleId] ?? String(localized: "Settled in Spain")
                    content.body = item.daysBefore == 0
                        ? String(localized: "Due today. Tap for details.")
                        : String(localized: "Due in \(item.daysBefore) days. Tap for details.")
                    content.sound = .default
                    content.userInfo = ["deeplink": SettledEngine.deepLink(item.ruleId), "days_before": item.daysBefore]
                    var comps = DateComponents(year: item.on.year, month: item.on.month, day: item.on.day, hour: 9)
                    if let fire = Calendar.current.date(from: comps), fire < now {
                        guard item.on == today else { continue }
                        let soon = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: now.addingTimeInterval(60))
                        comps = soon
                    }
                    center.add(UNNotificationRequest(identifier: item.identifier, content: content,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                }
            }
        }
    }

    nonisolated static func cancelReminders(then done: (@Sendable () -> Void)? = nil) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(SettledReminderPlan.prefix) }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
            done?()
        }
    }
}
