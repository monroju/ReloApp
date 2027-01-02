import Foundation
import PostHog

/// Named analytics events for GoThere. Centralized so adding/renaming an event happens in
/// one place, and so a future SDK swap (Firebase Analytics, Amplitude, etc.) only touches
/// this file. Names follow the canonical list in `Projects/growth-plan/02-metrics.md`,
/// shared with Localista and Android, so one PostHog dashboard template works everywhere.
enum AnalyticsEvent: String {
    // Onboarding and identity
    case guestStarted = "guest_started"
    case signupCompleted = "signup_completed"
    case loginCompleted = "login_completed"
    case installAttributed = "install_attributed"

    // Funnel. `destination` and `visa_pathway` also ride on every event as super properties.
    // iOS has no intro screens: started = login screen seen, completed = main tabs reached.
    case onboardingStarted = "onboarding_started"
    case onboardingCompleted = "onboarding_completed"
    case destinationSelected = "destination_selected"   // props `destination`, `previous`, `placement`
    case affiliateClicked = "affiliate_clicked"         // props `partner_id`, `placement`, `destination`
    case guideOpened = "guide_opened"                   // props `cc`, `guide`

    // Wizard funnel
    case wizardStarted = "wizard_started"
    case wizardCompleted = "wizard_completed"

    // Activation. `activated` fires once, on the first of the candidate events below.
    case activated = "activated"
    case ancestryResultViewed = "ancestry_result_viewed"
    case visaCompareViewed = "visa_compare_viewed"

    // Paywall funnel
    case paywallViewed = "paywall_viewed"
    case paywallDismissed = "paywall_dismissed"
    case bundleSavingsDisplayed = "bundle_savings_displayed"
    case purchaseStarted = "purchase_started"
    case purchaseCompleted = "purchase_completed"
    case purchaseFailed = "purchase_failed"
    case purchaseRestored = "purchase_restored"
    case countryUnlocked = "country_unlocked"
    case legacyInstallConfirmed = "legacy_install_confirmed"

    // Feature usage
    case costCalcCompleted = "cost_calc_completed"
    case decisionTreeCompleted = "decision_tree_completed"
    case documentsTabOpened = "documents_tab_opened"
    case calendarOpened = "calendar_opened"
    case documentScanCompleted = "document_scan_completed"
    case referralRedeemed = "referral_redeemed"
    case conciergeWaitlistJoined = "concierge_waitlist_joined"
    case reviewPromptRequested = "review_prompt_requested"
    case partnerLinkTapped = "partner_link_tapped" // props `partner`, `country_id`, `is_partner`
    case crossPromoTapped = "cross_promo_tapped"   // props `app`, `placement`, `country_id`
    case deepLinkOpened = "deep_link_opened"       // prop `route`, from gothere:// URLs (In-App Events)
    case notificationOpened = "notification_opened" // props `type`, `source` (local/push), `id`, `topic`, `platform`

    // Wave 2 — AI conversational entry point
    case aiConversationOpened = "ai_conversation_opened"
    case aiMessageSent = "ai_message_sent"
    case aiToolCalled = "ai_tool_called"
    case freeLimitReached = "free_limit_reached"   // prop `limit`: ai, document_scan
    case aiErrorReturned = "ai_error_returned"

    // Differentiation Wave — the chatbot-proof operational features
    case coPilotOpened = "copilot_opened"
    case citaMonitorOpened = "cita_monitor_opened"
    case citaPortalOpened = "cita_portal_opened"
    case documentExpirySet = "document_expiry_set"

    // Plan B (growth/PLAN_B_SPEC.md section 6). Country code, kind and state only, never names or dates.
    case planbIntentSelected = "planb_intent_selected"   // prop `source`
    case planbPathTracked = "planb_path_tracked"         // props `cc`, `type`, `ancestor`
    case planbDocState = "planb_doc_state"               // props `cc`, `kind`, `state`
    case planbScoreViewed = "planb_score_viewed"         // prop `score_bucket`
    case planbPaywallShown = "planb_paywall_shown"       // prop `reason`

    // Settled mode (post move). Same names as Android. Never log dates or profile values.
    case settledModeEntered = "settled_mode_entered"         // props `permit_type`, `source`
    case deadlineReminderOpened = "deadline_reminder_opened" // props `rule_id`, `days_before`
    case renewalPackOpened = "renewal_pack_opened"           // props `permit_type`, `locked`
    case renewalItemReady = "renewal_item_ready"             // props `permit_type`, `ready`, `total`
    case reviewCompleted = "review_completed"                 // props `season`, `score`, `gaps`, `locked`
    case letterDeadlineAdded = "letter_deadline_added"       // props `category`, `days_until`
    case letterDeadlineRemoved = "letter_deadline_removed"
    case partnerCtaClicked = "partner_cta_clicked"           // props `partner`, `rule_id`, `placement`, `is_partner`, `kind`
    case partnerCtaShown = "partner_cta_shown"               // props `partner`, `rule_id`, `placement`, `kind`
    case daysTrackerTripAdded = "days_tracker_trip_added"    // prop `open_trip`
    case localistaCardClicked = "localista_card_clicked"     // prop `placement`
}

enum Analytics {
    private static let firstOpenKey = "analytics_first_open_at"
    private static let activatedKey = "analytics_activated_v1"

    /// Events that count as activation (02-metrics.md). The first one fired also fires `activated`.
    private static let activationEvents: Set<AnalyticsEvent> = [
        .wizardCompleted, .decisionTreeCompleted, .ancestryResultViewed, .visaCompareViewed
    ]

    /// Which screen opened the paywall currently on screen. Purchase events carry it so
    /// paywall-to-purchase conversion can be split by trigger.
    static var paywallSource = "unknown"
    private static var lastPurchaseAt: Date?

    /// True when a purchase completed after `date` (so closing the paywall then is not a dismissal).
    static func purchased(since date: Date) -> Bool {
        guard let lastPurchaseAt else { return false }
        return lastPurchaseAt >= date
    }

    /// Fire-and-forget. Captures via PostHog. Caller never blocks.
    static func log(_ event: AnalyticsEvent, properties: [String: Any] = [:]) {
        let props = enrich(event, properties)
        PostHogSDK.shared.capture(event.rawValue, properties: props)
        if isInternalBuild { record(event.rawValue, props) }
        if event == .purchaseCompleted { lastPurchaseAt = Date() }
        if activationEvents.contains(event) { markActivated(via: event) }
    }

    /// Paywall and purchase events: `source` is also sent as `paywall_placement` (same as Android).
    private static let placementEvents: Set<AnalyticsEvent> = [
        .paywallViewed, .paywallDismissed, .purchaseStarted, .purchaseCompleted, .purchaseFailed
    ]

    /// Pure, unit tested.
    static func enrich(_ event: AnalyticsEvent, _ properties: [String: Any]) -> [String: Any] {
        guard placementEvents.contains(event), properties["paywall_placement"] == nil,
              let source = properties["source"] else { return properties }
        var props = properties
        props["paywall_placement"] = source
        return props
    }

    // MARK: - Funnel context

    private static let destinationKey = "analytics_destination"
    private static let pathwayKey = "analytics_visa_pathway"
    private static let onboardingKey = "analytics_onboarding_v1"

    /// Country now in use. Sent with every later event.
    static func setDestination(_ id: String) {
        UserDefaults.standard.set(id, forKey: destinationKey)
        PostHogSDK.shared.register(["destination": id])
    }

    /// Visa track chosen in the wizard. Sent with every later event.
    static func setVisaPathway(_ trackId: String) {
        UserDefaults.standard.set(trackId, forKey: pathwayKey)
        PostHogSDK.shared.register(["visa_pathway": trackId])
    }

    static func destinationSelected(_ id: String, previous: String, placement: String) {
        guard id != previous else { return }
        setDestination(id)
        log(.destinationSelected, properties: ["destination": id, "previous": previous, "placement": placement])
    }

    /// Only for links that carry our tracking code.
    static func affiliateClicked(_ partnerId: String, placement: String, destination: String) {
        log(.affiliateClicked, properties: ["partner_id": partnerId, "placement": placement, "destination": destination])
    }

    /// A country guide screen opened (Resources tab destinations, visa comparison).
    static func guideOpened(_ guide: String, cc: String) {
        log(.guideOpened, properties: ["cc": cc, "guide": guide])
    }

    /// Fires each onboarding step once per install. People who installed before this version
    /// existed are skipped, so they do not look like new users.
    static func onboardingStep(_ event: AnalyticsEvent) {
        let defaults = UserDefaults.standard
        let key = "\(onboardingKey)_\(event.rawValue)"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        let age = Date().timeIntervalSince1970 - defaults.double(forKey: firstOpenKey)
        guard isNewInstall(age: age) else { return }
        log(event, properties: ["flow": "auth"])
    }

    static func isNewInstall(age: TimeInterval) -> Bool { age < 7 * 24 * 60 * 60 }

    // MARK: - Debug log (simulator and TestFlight builds only)

    struct LoggedEvent: Identifiable {
        let id = UUID()
        let at = Date()
        let name: String
        let properties: String
    }

    private static let recentLock = NSLock()
    private static var recent: [LoggedEvent] = []

    /// Newest first.
    static func recentEvents() -> [LoggedEvent] {
        recentLock.lock(); defer { recentLock.unlock() }
        return recent.reversed()
    }

    private static func record(_ name: String, _ properties: [String: Any]) {
        let text = properties.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        print("GTAnalytics \(name) \(text.replacingOccurrences(of: "\n", with: ", "))")
        recentLock.lock(); defer { recentLock.unlock() }
        recent.append(LoggedEvent(name: name, properties: text))
        if recent.count > 200 { recent.removeFirst() }
    }

    /// Convenience for the very common country_id property shape.
    static func log(_ event: AnalyticsEvent, country: String, extra: [String: Any] = [:]) {
        var props = extra
        props["country_id"] = country
        log(event, properties: props)
    }

    private static func markActivated(via event: AnalyticsEvent) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: activatedKey) else { return }
        defaults.set(true, forKey: activatedKey)
        PostHogSDK.shared.capture(AnalyticsEvent.activated.rawValue, properties: [
            "via": event.rawValue,
            "$set_once": ["activated_at": ISO8601DateFormatter().string(from: Date())]
        ])
    }

    // MARK: - Super properties and identity

    /// Registers the properties every event carries. Call once at launch, after PostHog setup.
    static func registerSuperProperties() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: firstOpenKey) == nil {
            defaults.set(Date().timeIntervalSince1970, forKey: firstOpenKey)
        }
        let firstOpen = Date(timeIntervalSince1970: defaults.double(forKey: firstOpenKey))
        PostHogSDK.shared.register([
            "app": "gothere",
            "platform": "ios",
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            "install_week": isoWeek(firstOpen),
            "acq_source": InstallAttribution.storedSource,
            "is_internal": isInternalBuild
        ])
        if let id = defaults.string(forKey: destinationKey) { PostHogSDK.shared.register(["destination": id]) }
        if let id = defaults.string(forKey: pathwayKey) { PostHogSDK.shared.register(["visa_pathway": id]) }
    }

    static func setAcquisitionSource(_ source: String) {
        PostHogSDK.shared.register(["acq_source": source])
    }

    /// Ties events to the Firebase uid so web, server (IAP notifications) and app events join.
    static func identify(uid: String) {
        guard PostHogSDK.shared.getDistinctId() != uid else { return }
        PostHogSDK.shared.identify(uid, userPropertiesSetOnce: [
            "acq_source": InstallAttribution.storedSource
        ])
    }

    static func reset() {
        PostHogSDK.shared.reset()
        registerSuperProperties()
    }

    /// Simulator (Appetize) and TestFlight/dev-signed builds, so tester traffic can be filtered out.
    static var isInternalBuild: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    private static func isoWeek(_ date: Date) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", c.yearForWeekOfYear ?? 0, c.weekOfYear ?? 0)
    }
}
