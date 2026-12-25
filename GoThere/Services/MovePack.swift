import Foundation

/// Free vs paid line for countries anyone can open but whose full plan is sold (Spain).
/// Phase 1, the visa comparison and the wizard stay free. Later steps that WE wrote (seed or
/// wizard) need the pack. Steps people add themselves, and steps already done, never lock.
/// Same rules as Android `MovePack.kt`.
enum MovePack {
    /// Open to everyone, full plan sold to installs that started after Spain stopped being free.
    static let paidPlanCountries: Set<String> = ["spain"]

    /// 2027-01-15 00:00 UTC. Accounts created before this keep Spain free, so a reinstall or a
    /// new phone never takes it away.
    /// ⚠️ Must not be EARLIER than the day this version reaches everyone. Review it at release,
    /// together with Android's `ACCOUNT_CUTOFF_MS`.
    static let accountCutoff = Date(timeIntervalSince1970: 1_799_971_200)

    private static let existingInstallKey = "move_pack_existing_install"
    private static let offerShownKey = "move_pack_pathway_offer_shown"

    static func isLocked(_ task: TaskItem, hasFullPlan: Bool) -> Bool {
        !hasFullPlan && !task.completed && task.source != nil
            && Phases.categoryToPhaseId(task.category) != Phases.phase1Plan
    }

    static func isGrandfathered(existingInstall: Bool, accountCreatedAt: Date?) -> Bool {
        if existingInstall { return true }
        guard let accountCreatedAt else { return false }
        return accountCreatedAt < accountCutoff
    }

    /// Decides once, on this version's first run, whether the install predates the paid Spain plan.
    /// Call before `FirstWeekTrialService.bootstrap()`, which writes the marker read here.
    static func bootstrap(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: existingInstallKey) == nil else { return }
        defaults.set(FirstWeekTrialService.installedAt(defaults) > 0, forKey: existingInstallKey)
    }

    /// Before `bootstrap` has run nothing is known, so nothing is taken away.
    static func isExistingInstall(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: existingInstallKey) as? Bool ?? true
    }

    /// The offer opens by itself only once per install, after a visa pathway is saved.
    static var wasOfferShown: Bool { UserDefaults.standard.bool(forKey: offerShownKey) }
    static func markOfferShown() { UserDefaults.standard.set(true, forKey: offerShownKey) }
}
