import Combine
import Foundation
import StoreKit
import FirebaseFirestore

private typealias StoreTransaction = StoreKit.Transaction

/// State machine for the all-access subscription introduced in the freemium pivot.
/// Encoded to Firestore via `dictionaryRepresentation`; decoded by `from(dictionary:)`.
enum SubscriptionStatus: Equatable {
    case none
    case active(expires: Date)
    case billingRetry
    case gracePeriod
    case expired

    /// Grace period: Apple is retrying the payment and the user must keep access meanwhile.
    var isActive: Bool {
        switch self {
        case .active, .gracePeriod: return true
        case .none, .billingRetry, .expired: return false
        }
    }

    /// Firestore-friendly representation. Date is stored as a Unix timestamp so the
    /// document is portable across SDKs (Web admin, server functions, Android client).
    var dictionaryRepresentation: [String: Any] {
        switch self {
        case .none: return ["state": "none"]
        case .expired: return ["state": "expired"]
        case .billingRetry: return ["state": "billingRetry"]
        case .gracePeriod: return ["state": "gracePeriod"]
        case .active(let expires):
            return ["state": "active", "expiresAt": expires.timeIntervalSince1970]
        }
    }

    static func from(dictionary dict: [String: Any]) -> SubscriptionStatus {
        guard let state = dict["state"] as? String else { return .none }
        switch state {
        case "active":
            guard let ts = dict["expiresAt"] as? TimeInterval else { return .expired }
            return .active(expires: Date(timeIntervalSince1970: ts))
        case "billingRetry": return .billingRetry
        case "gracePeriod": return .gracePeriod
        case "expired": return .expired
        default: return .none
        }
    }
}

/// Manages in-app purchases using StoreKit 2.
///
/// Two product families coexist during the freemium pivot:
///   • Legacy per-country one-time IAPs (`com.gothere.<country>_pack`) — pre-freemium
///     users keep their entitlements via the existing `unlockedCountries` path.
///   • New all-access subscriptions (`com.gothere.all_access_*`) and region bundles
///     (`com.gothere.europe_bundle`, `americas_bundle`) — drive `hasAllAccess` and
///     surface in the new PaywallView sections (Item 11).
///
/// Call sites use `isCountryUnlocked(_:)` unchanged — it ORs `hasAllAccess` with the
/// legacy per-country set so existing gates auto-honor the new SKUs.
@MainActor
final class PurchaseManager: ObservableObject {
    static let shared = PurchaseManager()

    // MARK: - Product IDs

    // DEPRECATED 2026-Q3 — kept for owners pre-freemium. Existing buyers continue to
    // unlock the corresponding country via these one-time IAPs. New users see the
    // subscription + bundle SKUs below as the headline offering on PaywallView.
    static let productPortugal = "com.gothere.portugal_pack"
    static let productMexico = "com.gothere.mexico_pack"
    static let productIreland = "com.gothere.ireland_pack"
    static let productItaly = "com.gothere.italy_pack"
    static let productGermany = "com.gothere.germany_pack"
    static let productPoland = "com.gothere.poland_pack"
    static let productArgentina = "com.gothere.argentina_pack"
    static let productHungary = "com.gothere.hungary_pack"
    static let productUkAncestry = "com.gothere.uk_ancestry_pack"
    /// Full Spain plan, for installs that did not get Spain free. See `MovePack`.
    static let productSpain = "com.gothere.spain_pack"
    static let productAllCountries = "com.gothere.all_countries"

    // New SKUs for the freemium pivot. Runtime-safe — `loadProducts` tolerates
    // products that aren't yet configured in ASC; they simply don't appear in
    // `products` until they're created.
    static let productAllAccessMonthly = "com.gothere.all_access_monthly"
    static let productAllAccessAnnual = "com.gothere.all_access_annual"
    static let productEuropeBundle = "com.gothere.europe_bundle"
    static let productAmericasBundle = "com.gothere.americas_bundle"

    // Settled mode (post move). Ids mirror Settled/es_rules.json "skus". Not yet created in
    // ASC: `loadProducts` simply doesn't return them until they are. They unlock Settled paid
    // features only, never country content, and never count as the all-access subscription.
    static let productSettledAnnual = "com.gothere.settled_annual"          // auto-renewable
    static let productResidencyPass = "com.gothere.residency_pass"          // non-consumable, multi year
    static let productBundleSettledLocalista = "com.gothere.bundle_settled_localista" // placeholder, not loaded
    static let settledProducts: Set<String> = [productSettledAnnual, productResidencyPass]

    /// Countries unlocked by the Europe region bundle. Spain is open to all, the bundle adds its full plan.
    static let europeBundleCountries: [String] = [
        "spain", "portugal", "ireland", "italy", "germany", "poland", "hungary", "uk_ancestry"
    ]

    /// Countries unlocked by the Americas region bundle. Excludes Canada (always free).
    static let americasBundleCountries: [String] = ["mexico", "argentina"]

    static let allPaidCountries: [String] = europeBundleCountries + americasBundleCountries

    /// Everyone can open Spain and Canada. Spain's full plan is sold separately (see `MovePack`).
    /// Canada is free for the v1 launch of the Fast-Track Eligibility module to ride the Bill C-3 news cycle.
    static let freeCountries: Set<String> = ["spain", "canada"]

    /// Countries each one-time product unlocks.
    static let countriesBySKU: [String: [String]] = [
        productSpain: ["spain"],
        productPortugal: ["portugal"],
        productMexico: ["mexico"],
        productIreland: ["ireland"],
        productItaly: ["italy"],
        productGermany: ["germany"],
        productPoland: ["poland"],
        productArgentina: ["argentina"],
        productHungary: ["hungary"],
        productUkAncestry: ["uk_ancestry"],
        productAllCountries: allPaidCountries,
        productEuropeBundle: europeBundleCountries,
        productAmericasBundle: americasBundleCountries
    ]

    static func countries(for skus: Set<String>) -> Set<String> {
        skus.reduce(into: freeCountries) { $0.formUnion(countriesBySKU[$1] ?? []) }
    }

    /// The single-country pack for a country, when there is one.
    static func packProduct(for countryId: String) -> String? {
        countriesBySKU.first { $0.value == [countryId] }?.key
    }

    // MARK: - Published state

    @Published var unlockedCountries: Set<String> = PurchaseManager.freeCountries
    @Published var products: [Product] = []
    /// True while `loadProducts()` is running. Paywalls show a loading row instead of prices.
    @Published var isLoadingProducts = false
    /// Set when a purchase fails or goes pending. Paywalls bind an alert to it and clear it on dismiss.
    @Published var purchaseErrorMessage: String?
    @Published var subscriptionStatus: SubscriptionStatus = .none
    /// Tracks owned non-consumable product IDs (legacy packs + bundles + all_countries).
    /// Used by `hasAllAccess` for the bundle-combo path. Subscription products are
    /// reflected via `subscriptionStatus` instead.
    @Published var ownedSKUs: Set<String> = []

    /// Server-granted, time-boxed premium window from the referral loop (a "free
    /// month"). Mirrored on `users/{uid}.promoAccessUntil` (unix seconds) by the
    /// redeemReferral Cloud Function. Deliberately SEPARATE from
    /// `subscriptionStatus` so the launch-time StoreKit reconcile — which has no
    /// real store receipt to see behind a promo grant — never clobbers it.
    @Published var promoAccessUntil: Date? = nil

    /// True when this user bought GoThere while it was a paid install, before the
    /// freemium flip. Grandfathers them into permanent all-access so the paywall never
    /// appears in front of content they already paid for.
    ///
    /// Seeded synchronously from the UserDefaults cache so the first render is correct,
    /// then confirmed against StoreKit's app transaction and mirrored to Firestore.
    /// Only ever set to `true` — see `refreshLegacyEntitlement()`.
    @Published var isLegacyPaidInstall: Bool = LegacyEntitlementService.cachedIsLegacyPaidInstall

    // MARK: - Derived state

    /// True when the user has full content access through any of: an active
    /// subscription, the legacy `all_countries` lifetime IAP, OR both region bundles.
    /// Wired into `isCountryUnlocked(_:)` so new SKUs unlock content without changing
    /// existing call sites.
    /// Settled mode paid features: any all-access route, or a Settled product.
    var hasSettledAccess: Bool {
        hasAllAccess || !ownedSKUs.isDisjoint(with: Self.settledProducts)
    }

    var hasAllAccess: Bool {
        // Paid-install buyers from before the freemium pivot keep everything, forever.
        // Checked first because it's a local, offline-safe answer.
        if isLegacyPaidInstall { return true }
        if let until = promoAccessUntil, until > Date() { return true }
        if subscriptionStatus.isActive { return true }
        if ownedSKUs.contains(Self.productAllCountries) { return true }
        if ownedSKUs.contains(Self.productEuropeBundle) && ownedSKUs.contains(Self.productAmericasBundle) {
            return true
        }
        // Legacy pre-freemium owners may restore from Firestore docs written before
        // `ownedSKUs` existed — fall back to inferring all-access when every paid
        // country sits in `unlockedCountries`.
        if Self.allPaidCountries.allSatisfy({ unlockedCountries.contains($0) }) { return true }
        return false
    }

    /// Plain-language reason for the current access level, shown in Settings so a user
    /// (or support) can see why everything is unlocked.
    var accessSourceDescription: String? {
        if isLegacyPaidInstall { return String(localized: "Early supporter: you bought GoThere before it went free") }
        if let until = promoAccessUntil, until > Date() {
            return String(localized: "Gift month until \(until.formatted(date: .abbreviated, time: .omitted))")
        }
        if subscriptionStatus.isActive { return String(localized: "All-Access subscription") }
        if ownedSKUs.contains(Self.productAllCountries) { return String(localized: "Lifetime: all countries") }
        if ownedSKUs.contains(Self.productEuropeBundle) && ownedSKUs.contains(Self.productAmericasBundle) {
            return String(localized: "Europe + Americas bundles")
        }
        if hasAllAccess { return String(localized: "Every country purchased") }
        return nil
    }

    // MARK: - Lifecycle

    private var transactionListener: Task<Void, Never>?
    private var accountObserver: AnyCancellable?

    private init() {
        transactionListener = listenForTransactions()
        accountObserver = AuthService.shared.$currentUser
            .map { $0?.uid }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] uid in
                Task { @MainActor in await self?.loadPromoAccess(uid: uid) }
            }
        Task {
            await refreshLegacyEntitlement()
            await loadProducts()
            await reconcileEntitlements(report: nil)
        }
    }

    // MARK: - Legacy paid-install grandfathering

    /// Confirms the pre-freemium paid-install entitlement against StoreKit's app
    /// transaction and mirrors the result to Firestore.
    ///
    /// Only ever grants — never revokes. `LegacyEntitlementService.resolve()` returns
    /// `nil` when StoreKit can't answer (offline, missing local transaction), and a
    /// "don't know" must never strip access from someone who paid.
    func refreshLegacyEntitlement() async {
        guard let isLegacy = await LegacyEntitlementService.resolve(), isLegacy else { return }
        guard !isLegacyPaidInstall else { return }
        isLegacyPaidInstall = true
        // Not a sale: a pre-freemium buyer confirmed on this device. Kept out of purchase_completed
        // so store reconciliation (02-metrics.md, gate G1) is not inflated.
        Analytics.log(.legacyInstallConfirmed, properties: ["$set": ["is_paying": true]])
        await syncToFirestore()
    }

    // MARK: - Product loading

    /// Loads StoreKit products, retrying with backoff. A single failed fetch at launch
    /// (offline, StoreKit hiccup) used to leave the paywall permanently unpurchasable
    /// for the session, with buttons that silently did nothing.
    func loadProducts() async {
        guard !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        for attempt in 0..<3 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
            }
            if await fetchProducts() { return }
        }
    }

    /// Paywalls call this on appear so a failed launch fetch gets another chance.
    func loadProductsIfNeeded() async {
        if products.isEmpty { await loadProducts() }
    }

    /// One fetch attempt. Returns true when StoreKit returned at least one product.
    private func fetchProducts() async -> Bool {
        do {
            let productIds = [
                // Legacy per-country IAPs (deprecated for new users; honored for owners).
                Self.productPortugal,
                Self.productMexico,
                Self.productIreland,
                Self.productItaly,
                Self.productGermany,
                Self.productPoland,
                Self.productArgentina,
                Self.productHungary,
                Self.productUkAncestry,
                Self.productSpain,
                Self.productAllCountries,
                // Freemium pivot SKUs.
                Self.productAllAccessMonthly,
                Self.productAllAccessAnnual,
                Self.productEuropeBundle,
                Self.productAmericasBundle,
                // Settled mode.
                Self.productSettledAnnual,
                Self.productResidencyPass
            ]
            let loaded = try await Product.products(for: productIds)
            guard !loaded.isEmpty else { return false }
            products = loaded
            return true
        } catch {
            print("Failed to load products: \(error)")
            return false
        }
    }

    // MARK: - Purchase + restore

    func purchase(_ product: Product) async throws {
        let base: [String: Any] = [
            "product_id": product.id,
            "source": Analytics.paywallSource,
            "price": (product.price as NSDecimalNumber).doubleValue,
            "currency": product.priceFormatStyle.currencyCode
        ]
        func logFailed(_ reason: String) {
            Analytics.log(.purchaseFailed, properties: base.merging(["reason": reason]) { _, new in new })
        }
        Analytics.log(.purchaseStarted, properties: base)
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await updatePurchased(transaction, report: .purchaseCompleted)
                await transaction.finish()
            case .userCancelled:
                logFailed("user_cancelled")
            case .pending:
                logFailed("pending")
                purchaseErrorMessage = String(localized: "Your purchase is waiting for approval. You'll get access as soon as it goes through.")
            @unknown default:
                break
            }
        } catch {
            logFailed("exception")
            purchaseErrorMessage = String(localized: "The purchase couldn't be completed. You weren't charged. Please try again.")
            throw error
        }
    }

    func restorePurchases() async {
        // User-initiated: fires purchase_restored (not purchase_completed) per restored entitlement.
        await reconcileEntitlements(report: .purchaseRestored)
    }

    // MARK: - Entitlement evaluation

    /// Walks `Transaction.currentEntitlements`, re-evaluates which non-consumables are
    /// owned, and refreshes subscription state from the most-recent renewable
    /// transaction.
    /// Does NOT call `transaction.finish()` — currentEntitlements are already-delivered
    /// entitlements; the original `restorePurchases` followed the same pattern.
    /// `report: nil` is used at launch so existing entitlements don't re-fire as fresh purchases.
    private func reconcileEntitlements(report: AnalyticsEvent?) async {
        var seenSubscription = false
        var seenSettledAnnual = false
        for await result in StoreTransaction.currentEntitlements {
            if let transaction = try? checkVerified(result) {
                await updatePurchased(transaction, report: report)
                // The Settled plan is auto-renewable too, but must not keep all-access alive.
                if transaction.productID == Self.productSettledAnnual {
                    seenSettledAnnual = transaction.revocationDate == nil
                } else if transaction.productType == .autoRenewable {
                    seenSubscription = true
                }
            }
        }
        if !seenSettledAnnual { ownedSKUs.remove(Self.productSettledAnnual) }
        if !seenSubscription, subscriptionStatus.isActive {
            // The previously-active sub is gone from currentEntitlements — treat as expired.
            subscriptionStatus = .expired
            await syncToFirestore()
        }
    }

    // MARK: - Country gating

    func isCountryUnlocked(_ countryId: String) -> Bool {
        if hasAllAccess { return true }
        if FirstWeekTrialService.unlocksCountry(countryId) { return true }
        return unlockedCountries.contains(countryId)
    }

    /// True when every step of the country's plan is open. Same as `isCountryUnlocked` except for
    /// `MovePack.paidPlanCountries`, which anyone can open but whose later steps are sold.
    func hasFullPlan(_ countryId: String) -> Bool {
        guard MovePack.paidPlanCountries.contains(countryId) else { return isCountryUnlocked(countryId) }
        if hasAllAccess { return true }
        if ownedSKUs.contains(where: { Self.countriesBySKU[$0]?.contains(countryId) == true }) { return true }
        return MovePack.isGrandfathered(
            existingInstall: MovePack.isExistingInstall(),
            accountCreatedAt: AuthService.shared.currentUser?.metadata.creationDate
        )
    }

    func formattedPrice(for productId: String) -> String {
        // Never show a made-up price: a wrong number on a buy button is worse than none.
        products.first { $0.id == productId }?.displayPrice ?? "—"
    }

    /// Optimistically applies a server-granted referral month so the UI unlocks
    /// the moment `redeemReferral` returns, without waiting for the Firestore
    /// mirror to propagate back. Extends, never shortens.
    func applyPromoGrant(until: Date) {
        if let current = promoAccessUntil, current > until { return }
        promoAccessUntil = until
    }

    // MARK: - Private

    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in StoreTransaction.updates {
                if let transaction = try? await self?.checkVerified(result) {
                    // Renewals are reported server side (functions → PostHog); only a first
                    // transaction arriving here (Ask to Buy approval, offer code, promoted
                    // purchase) is a new sale.
                    let isFirst = transaction.originalID == transaction.id
                    await self?.updatePurchased(transaction, report: isFirst ? .purchaseCompleted : nil)
                    await transaction.finish()
                }
            }
        }
    }

    private func checkVerified(_ result: VerificationResult<StoreTransaction>) throws -> StoreTransaction {
        switch result {
        case .unverified:
            throw StoreError.failedVerification
        case .verified(let transaction):
            return transaction
        }
    }

    /// Apply a verified transaction to local state and Firestore.
    /// `report` picks the analytics event: `.purchaseCompleted` for a new sale, `.purchaseRestored`
    /// for the restore button, `nil` for launch reconciliation and renewals (no event).
    private func updatePurchased(_ transaction: StoreTransaction, report: AnalyticsEvent?) async {
        let productId = transaction.productID
        let unlockedFromThis = Self.countriesBySKU[productId] ?? []
        let isSubscription = productId == Self.productAllAccessMonthly || productId == Self.productAllAccessAnnual

        // Track owned SKU (non-consumables only).
        if !isSubscription {
            // If the transaction is revoked we should drop the SKU; otherwise add it.
            if transaction.revocationDate == nil {
                ownedSKUs.insert(productId)
            } else {
                ownedSKUs.remove(productId)
            }
        }

        // Rebuilt from what is owned, so a refunded pack locks its countries again.
        unlockedCountries = Self.countries(for: ownedSKUs)

        // Subscription state evaluation.
        if isSubscription {
            await evaluateSubscription(transaction)
            // Write the iapPurchases/{originalTransactionId} lookup so the
            // Firebase IAP function (Item 12) can map ASC Server Notifications
            // back to this Firebase user on renewal / refund / expiration.
            await writePurchaseLookup(transaction)
        }

        if let report, transaction.revocationDate == nil {
            let product = products.first { $0.id == productId }
            var props: [String: Any] = [
                "product_id": productId,
                "source": Analytics.paywallSource,
                "is_restore": report == .purchaseRestored,
                "is_trial": transaction.offerType == .introductory,
                "transaction_id": String(transaction.id),
                "countries_unlocked": unlockedFromThis,
                "is_bundle": productId == Self.productAllCountries
                    || productId == Self.productEuropeBundle
                    || productId == Self.productAmericasBundle,
                "is_subscription": isSubscription,
                "$set": ["is_paying": true, "premium_product": productId]
            ]
            if let product {
                props["price"] = (product.price as NSDecimalNumber).doubleValue
                props["currency"] = product.priceFormatStyle.currencyCode
            }
            Analytics.log(report, properties: props)
            if report == .purchaseCompleted {
                unlockedFromThis.forEach { country in
                    Analytics.log(.countryUnlocked, country: country, extra: ["product_id": productId])
                }
            }
        }

        await syncToFirestore()
    }

    /// Maps a verified auto-renewable transaction to our `SubscriptionStatus` enum.
    /// Uses `Product.SubscriptionInfo.status` when the product is loaded (gives accurate
    /// billing-retry / grace-period detection); falls back to `expirationDate` heuristics
    /// when the product hasn't been loaded yet.
    private func evaluateSubscription(_ transaction: StoreTransaction) async {
        // Handle revocation immediately.
        if transaction.revocationDate != nil {
            subscriptionStatus = .expired
            return
        }

        let product = products.first { $0.id == transaction.productID }
        let now = Date()

        // Detailed path — query SubscriptionInfo.status when product is loaded.
        if let subInfo = product?.subscription {
            do {
                let statuses = try await subInfo.status
                if let first = statuses.first {
                    switch first.state {
                    case .subscribed:
                        if let expires = transaction.expirationDate {
                            subscriptionStatus = .active(expires: expires)
                            return
                        }
                    case .inBillingRetryPeriod:
                        subscriptionStatus = .billingRetry
                        return
                    case .inGracePeriod:
                        subscriptionStatus = .gracePeriod
                        return
                    case .expired, .revoked:
                        subscriptionStatus = .expired
                        return
                    default:
                        break
                    }
                }
            } catch {
                // Fall through to the heuristic path below.
            }
        }

        // Heuristic fallback — accept the entitlement when the expiration is in the future.
        if let expires = transaction.expirationDate, expires > now {
            subscriptionStatus = .active(expires: expires)
        } else {
            subscriptionStatus = .expired
        }
    }

    // MARK: - Firestore sync

    /// Writes the `iapPurchases/{originalTransactionId}` lookup row used by the
    /// Firebase IAP function (Item 12) to map Apple Server Notifications back
    /// to this Firebase user. Only called for auto-renewable transactions —
    /// one-time IAPs don't generate notifications.
    private func writePurchaseLookup(_ transaction: StoreTransaction) async {
        guard let uid = AuthService.shared.uid else { return }
        let key = String(transaction.originalID)
        let db = Firestore.firestore()
        try? await db.collection("iapPurchases").document(key).setData([
            "uid": uid,
            "productId": transaction.productID,
            "platform": "ios",
            "createdAt": FieldValue.serverTimestamp()
        ], merge: true)
    }

    private func syncToFirestore() async {
        guard let uid = AuthService.shared.uid else { return }
        let db = Firestore.firestore()
        var payload: [String: Any] = [
            "unlockedCountries": Array(unlockedCountries),
            "ownedSKUs": Array(ownedSKUs),
            "subscriptionStatus": subscriptionStatus.dictionaryRepresentation,
            "hasAllAccess": hasAllAccess
        ]
        // Write-once: only ever set the flag, never clear it. A device that can't see
        // the app transaction must not erase the entitlement for the user's other
        // devices.
        if isLegacyPaidInstall {
            payload["legacyPaidInstall"] = true
        }
        try? await db.collection("users").document(uid).setData(payload, merge: true)
    }

    /// Loads the referral month the server granted to this account. It has no store receipt, so
    /// without this it was lost on every restart. Store purchases are never read back from
    /// Firestore: StoreKit is the truth, and a stale copy would bring refunded packs back.
    private func loadPromoAccess(uid: String?) async {
        promoAccessUntil = nil // also redraws gates that depend on the account's creation date
        guard let uid,
              let doc = try? await Firestore.firestore().collection("users").document(uid).getDocument(),
              AuthService.shared.currentUser?.uid == uid,
              let ts = doc.data()?["promoAccessUntil"] as? TimeInterval else { return }
        applyPromoGrant(until: Date(timeIntervalSince1970: ts))
    }
}

enum StoreError: Error {
    case failedVerification
}
