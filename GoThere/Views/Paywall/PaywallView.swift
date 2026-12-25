import SwiftUI

/// Paywall layout for the freemium pivot (Item 11).
///
/// Order: the pack for the country the person is looking at, then All Access, then
/// everything else (lifetime, region bundles, other countries) under "More options".
///
/// Cards for new SKUs are hidden when StoreKit hasn't loaded the product yet
/// (ASC config still pending — Item 13). The view degrades cleanly back to the
/// legacy 10-card layout until then.
struct PaywallView: View {
    @EnvironmentObject var purchaseManager: PurchaseManager
    @Environment(\.dismiss) private var dismiss
    @State private var isRestoring = false
    @State private var showReferral = false
    @State private var appearedAt = Date()
    @State private var viewLogged = false
    /// Which screen opened the paywall (`02-metrics.md`: paywall conversion by source).
    var source: String = "unknown"
    /// Country the person is looking at; its pack is offered first. Leave nil where a country
    /// pack would not lift the limit (AI messages, document scans).
    var countryId: String? = nil
    @State private var showMore = false
    /// These screens already logged `paywall_viewed` themselves, so opening the full plan list
    /// from them is the same visit and must not count twice.
    private var alreadyCounted: Bool { source == "locked_country_preview" || source == "real_journey" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    referralSection
                    packSection
                    subscriptionSection
                    moreOptions
                    restoreButton
                    legalFooter
                }
                .padding()
            }
            .sheet(isPresented: $showReferral) {
                ReferralView().environmentObject(purchaseManager)
            }
            .navigationTitle("Unlock Destinations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                appearedAt = Date()
                Analytics.paywallSource = source
            }
            .task {
                await purchaseManager.loadProductsIfNeeded()
                logViewOnce()
            }
            .onDisappear {
                guard viewLogged, !Analytics.purchased(since: appearedAt) else { return }
                Analytics.log(.paywallDismissed, properties: [
                    "source": source,
                    "seconds_on_screen": Int(Date().timeIntervalSince(appearedAt))
                ])
            }
            .purchaseErrorAlert(purchaseManager)
        }
    }

    // MARK: - Sections

    /// The current country's pack, while it can still be bought.
    private var offeredPack: CountryPack? {
        guard let countryId, !purchaseManager.hasFullPlan(countryId) else { return nil }
        return Self.countryPacks.first { $0.countryId == countryId && hasProduct($0.productId) }
    }

    @ViewBuilder
    private var packSection: some View {
        if let pack = offeredPack {
            VStack(spacing: 8) {
                packCard(pack)
                Text("One payment. No subscription.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private var moreOptions: some View {
        let hasSubscription = hasProduct(PurchaseManager.productAllAccessMonthly)
            || hasProduct(PurchaseManager.productAllAccessAnnual)
        // With nothing above it, this list is the offer, so never hide it.
        if showMore || (offeredPack == nil && !hasSubscription) {
            lifetimeSection
            regionBundlesSection
            individualCountriesSection
        } else {
            Button("More options") { showMore = true }
                .font(.subheadline.bold())
                .foregroundColor(.goPrimary)
        }
    }

    /// Cross-sell: someone hesitating at the paywall can unlock a month free by
    /// inviting a friend instead. Presents the give-a-month/get-a-month sheet.
    private var referralSection: some View {
        Button {
            showReferral = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "gift.fill")
                    .font(.title2)
                    .foregroundColor(.goPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Prefer free? Invite a friend")
                        .font(.subheadline.bold())
                        .foregroundColor(.primary)
                    Text("You both get a month of All-Access when they redeem your code.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }
            .goCard()
        }
        .buttonStyle(.plain)
    }

    /// Opened from Settled mode: same products, Settled copy in the header.
    private var isSettled: Bool { source.hasPrefix("settled") }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: isSettled ? "house.fill" : "globe.americas.fill")
                .font(.system(size: 60))
                .foregroundColor(.goPrimary)

            Text(isSettled ? "Unlock Settled in Spain" : "Unlock More Destinations")
                .font(.title2.bold())

            Text(isSettled
                 ? "Your full timeline, renewal pack, tax calendar and days tracker. Included in All Access, along with every country. Deadline reminders stay free."
                 : "Pay once for one country, or get every country with All Access.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top)
    }

    @ViewBuilder
    private var subscriptionSection: some View {
        let monthlyAvailable = hasProduct(PurchaseManager.productAllAccessMonthly)
        let annualAvailable = hasProduct(PurchaseManager.productAllAccessAnnual)

        if monthlyAvailable || annualAvailable {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(
                    "All-Access Subscription",
                    subtitle: "Every country, every visa path, every update — all-in for one price."
                )
                if annualAvailable {
                    subscriptionCard(
                        emoji: "\u{2B50}\u{FE0F}",
                        title: "Annual All-Access",
                        description: "Best value — locked-in price, every country, every update",
                        productId: PurchaseManager.productAllAccessAnnual,
                        periodSuffix: "/yr",
                        recommended: true
                    )
                }
                if monthlyAvailable {
                    subscriptionCard(
                        emoji: "\u{1F4C5}",
                        title: "Monthly All-Access",
                        description: "Flexible month-to-month access — cancel anytime",
                        productId: PurchaseManager.productAllAccessMonthly,
                        periodSuffix: "/mo",
                        recommended: false
                    )
                }
            }
        }
    }

    private var lifetimeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Lifetime All-Access — Pay Once",
                subtitle: "One purchase covers every current and future country."
            )
            purchaseCard(
                emoji: "\u{1F30D}",
                title: "Unlock Every Country — All-Access",  // was: "All Countries"
                description: "Full plans for every country in the app",
                productId: PurchaseManager.productAllCountries,
                countryId: nil,
                showBundleSavings: true
            )
        }
    }

    @ViewBuilder
    private var regionBundlesSection: some View {
        let europeAvailable = hasProduct(PurchaseManager.productEuropeBundle)
        let americasAvailable = hasProduct(PurchaseManager.productAmericasBundle)

        if europeAvailable || americasAvailable {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(
                    "Region Bundles",
                    subtitle: "Only moving within one continent? Skip the rest."
                )
                if europeAvailable {
                    bundleCard(
                        emoji: "\u{1F1EA}\u{1F1FA}",
                        title: "Europe Bundle",
                        description: "Spain, Portugal, Ireland, Italy, Germany, Poland, Hungary, UK Ancestry",
                        productId: PurchaseManager.productEuropeBundle,
                        countries: PurchaseManager.europeBundleCountries
                    )
                }
                if americasAvailable {
                    bundleCard(
                        emoji: "\u{1F30E}",
                        title: "Americas Bundle",
                        description: "Mexico + Argentina",
                        productId: PurchaseManager.productAmericasBundle,
                        countries: PurchaseManager.americasBundleCountries
                    )
                }
            }
        }
    }

    private var individualCountriesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Individual Countries",
                subtitle: "Or pay once for a single country — the cheapest way to start."
            )

            ForEach(Self.countryPacks, id: \.productId) { packCard($0) }
        }
    }

    private struct CountryPack {
        let emoji: String
        let title: String
        let description: String
        let productId: String
        let countryId: String
    }

    private static let countryPacks: [CountryPack] = [
        // Titles renamed Pack → Plan per teardown finding: WhereNext / Going sell
        // named *deliverables*, not feature labels. Descriptions are metric-led
        // where a countryId is set — see metricDescription(for:) below.
        // Old strings kept inline as `// was: …` comments per operator safety rule.
        CountryPack(
            emoji: "\u{1F1EA}\u{1F1F8}",
            title: "Your Spain Move Plan",
            description: "Documents, application, arrival and residency steps, with official links",
            productId: PurchaseManager.productSpain,
            countryId: "spain"
        ),

        CountryPack(
            emoji: "\u{1F1F5}\u{1F1F9}",
            title: "Your Portugal Move Plan",  // was: "Portugal Pack"
            description: "D7 & D8 visa guides, tasks, and resources",
            productId: PurchaseManager.productPortugal,
            countryId: "portugal"
        ),

        CountryPack(
            emoji: "\u{1F1F2}\u{1F1FD}",
            title: "Your Mexico Move Plan",  // was: "Mexico Pack"
            description: "Temporary resident visa guides, tasks, and resources",
            productId: PurchaseManager.productMexico,
            countryId: "mexico"
        ),

        CountryPack(
            emoji: "\u{1F1EE}\u{1F1EA}",
            title: "Your Ireland Citizenship Plan",  // was: "Ireland Pack"
            description: "Foreign Births Register — Irish/EU citizenship by descent",
            productId: PurchaseManager.productIreland,
            countryId: "ireland"
        ),

        CountryPack(
            emoji: "\u{1F1EE}\u{1F1F9}",
            title: "Your Italy Citizenship Plan",  // was: "Italy Pack"
            description: "Jure sanguinis — Italian/EU citizenship by descent",
            productId: PurchaseManager.productItaly,
            countryId: "italy"
        ),

        CountryPack(
            emoji: "\u{1F1E9}\u{1F1EA}",
            title: "Your Germany Restoration Plan",  // was: "Germany Pack"
            description: "Article 116 + StAG §15 citizenship restoration",
            productId: PurchaseManager.productGermany,
            countryId: "germany"
        ),

        CountryPack(
            emoji: "\u{1F1F5}\u{1F1F1}",
            title: "Your Poland Citizenship Plan",  // was: "Poland Pack"
            description: "Confirmation of Polish citizenship by descent",
            productId: PurchaseManager.productPoland,
            countryId: "poland"
        ),

        CountryPack(
            emoji: "\u{1F1E6}\u{1F1F7}",
            title: "Your Argentina Move Plan",  // was: "Argentina Pack"
            description: "Citizenship by option — for children of native Argentines",
            productId: PurchaseManager.productArgentina,
            countryId: "argentina"
        ),

        CountryPack(
            emoji: "\u{1F1ED}\u{1F1FA}",
            title: "Your Hungary Citizenship Plan",  // was: "Hungary Pack"
            description: "Simplified naturalization — Hungarian descent + language",
            productId: PurchaseManager.productHungary,
            countryId: "hungary"
        ),

        CountryPack(
            emoji: "\u{1F1EC}\u{1F1E7}",
            title: "Your UK Ancestry Plan",  // was: "UK Ancestry Pack"
            description: "5-year work visa for Commonwealth citizens with a UK-born grandparent",
            productId: PurchaseManager.productUkAncestry,
            countryId: "uk_ancestry"
        )
    ]

    private func packCard(_ pack: CountryPack) -> some View {
        purchaseCard(emoji: pack.emoji, title: pack.title, description: pack.description,
                     productId: pack.productId, countryId: pack.countryId)
    }

    private var restoreButton: some View {
        Button {
            isRestoring = true
            Task {
                await purchaseManager.restorePurchases()
                isRestoring = false
            }
        } label: {
            if isRestoring {
                ProgressView()
            } else {
                Text("Restore Purchases")
                    .font(.subheadline)
                    .foregroundColor(.goPrimary)
            }
        }
        .padding(.top, 8)
    }

    /// Auto-renew disclosure plus Terms of Use and Privacy links, required next to
    /// subscription purchase buttons by App Review guideline 3.1.2.
    private var legalFooter: some View {
        VStack(spacing: 8) {
            Text("All-Access subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID at confirmation of purchase and at each renewal. Manage or cancel anytime in your App Store account settings.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                Link("Privacy Policy", destination: URL(string: "https://getgothere.app/privacy.html")!)
            }
            .font(.caption)
        }
        .padding(.top, 4)
    }

    // MARK: - Card helpers

    private func sectionHeader(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundColor(.goPrimary)
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Card for an auto-renewable subscription. Shows period suffix (/mo, /yr) on the price,
    /// "Recommended" badge for the annual offer, and "Currently subscribed" state when active.
    private func subscriptionCard(
        emoji: String,
        title: String,
        description: String,
        productId: String,
        periodSuffix: String,
        recommended: Bool
    ) -> some View {
        let isActive = purchaseManager.subscriptionStatus.isActive

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(emoji)
                    .font(.title)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title.uiLocalized).font(.headline)
                        if recommended {
                            Text("BEST VALUE")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.goPrimary)
                                .foregroundColor(.white)
                                .cornerRadius(4)
                        }
                    }
                    Text(description.uiLocalized)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.goSuccess)
                        .font(.title2)
                } else {
                    HStack(spacing: 2) {
                        Text(purchaseManager.formattedPrice(for: productId))
                            .font(.headline)
                            .foregroundColor(.goPrimary)
                        Text(periodSuffix.uiLocalized)
                            .font(.caption.bold())
                            .foregroundColor(.goPrimary)
                    }
                }
            }

            if isActive {
                Text("Currently subscribed")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Button {
                    if let product = purchaseManager.products.first(where: { $0.id == productId }) {
                        Task { try? await purchaseManager.purchase(product) }
                    }
                } label: {
                    Text("Subscribe")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.goRaised)
            }
        }
        .goCard()
    }

    /// Card for a non-consumable region bundle (Europe / Americas). Shows a checkmark
    /// when the bundle is owned OR when the user already has all-access via subscription
    /// or the lifetime SKU — never push a redundant purchase.
    private func bundleCard(
        emoji: String,
        title: String,
        description: String,
        productId: String,
        countries: [String]
    ) -> some View {
        let isOwned = purchaseManager.ownedSKUs.contains(productId) || purchaseManager.hasAllAccess

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(emoji)
                    .font(.title)
                VStack(alignment: .leading) {
                    Text(title.uiLocalized).font(.headline)
                    Text(description.uiLocalized)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if isOwned {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.goSuccess)
                        .font(.title2)
                } else {
                    Text(purchaseManager.formattedPrice(for: productId))
                        .font(.headline)
                        .foregroundColor(.goPrimary)
                }
            }

            if !isOwned {
                Button {
                    if let product = purchaseManager.products.first(where: { $0.id == productId }) {
                        Task { try? await purchaseManager.purchase(product) }
                    }
                } label: {
                    Text("Unlock \(countries.count) countries")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.goRaised)
            }
        }
        .goCard()
    }

    private func purchaseCard(emoji: String, title: String, description: String, productId: String, countryId: String?, showBundleSavings: Bool = false) -> some View {
        let isUnlocked = countryId.map { purchaseManager.hasFullPlan($0) } ?? purchaseManager.hasAllAccess
        // Prefer the live-computed metric teaser when a countryId is present and CountryMetrics
        // produces one. Falls back to the static description for the bundle card and as a safety net.
        let displayDescription = countryId.flatMap { metricDescription(for: $0) } ?? description.uiLocalized

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(emoji)
                    .font(.title)
                VStack(alignment: .leading) {
                    Text(title.uiLocalized)
                        .font(.headline)
                    Text(displayDescription)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if isUnlocked {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.goSuccess)
                        .font(.title2)
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(purchaseManager.formattedPrice(for: productId))
                            .font(.headline)
                            .foregroundColor(.goPrimary)
                        if showBundleSavings, let anchor = bundleSavingsAnchor() {
                            Text(anchor.individualSum)
                                .font(.caption)
                                .strikethrough()
                                .foregroundColor(.secondary)
                            Text("save \(anchor.savings)")
                                .font(.caption2.bold())
                                .foregroundColor(.goSuccess)
                        }
                    }
                }
            }

            if !isUnlocked {
                // Lifetime + country cards always render, so disable the button until
                // StoreKit has the product; a live button that does nothing reads as broken.
                let isAvailable = hasProduct(productId)
                Button {
                    if let product = purchaseManager.products.first(where: { $0.id == productId }) {
                        Task { try? await purchaseManager.purchase(product) }
                    }
                } label: {
                    Text(isAvailable ? "Purchase" : (purchaseManager.isLoadingProducts ? "Loading price…" : "Unavailable right now"))
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.goRaised)
                .disabled(!isAvailable)
            }
        }
        .goCard()
    }

    // MARK: - Pricing helpers

    /// Fires once products are loaded, so `products_shown` reflects what the user could buy.
    private func logViewOnce() {
        guard !viewLogged else { return }
        viewLogged = true
        guard !alreadyCounted else { return }
        let shown = purchaseManager.products.map(\.id).sorted()
        Analytics.log(.paywallViewed, properties: [
            "source": source,
            "variant": "pack_first",
            "country_id": countryId ?? "none",
            "products_shown": shown,
            "default_product": shown.contains(PurchaseManager.productAllAccessAnnual)
                ? PurchaseManager.productAllAccessAnnual : (shown.first ?? "none"),
            "unlocked_count": purchaseManager.unlockedCountries.count,
            "has_all_access": purchaseManager.hasAllAccess,
            "subscription_active": purchaseManager.subscriptionStatus.isActive
        ])
    }

    private func hasProduct(_ id: String) -> Bool {
        purchaseManager.products.contains { $0.id == id }
    }

    /// Builds a short "N visa paths · M documents · K cities" teaser for a country card.
    /// Returns nil when none of the metric pieces are non-zero — caller falls back to the
    /// static description argument.
    private func metricDescription(for countryId: String) -> String? {
        // Spain's wizard, comparison and guides are free, so its card lists only what the pack adds.
        guard !MovePack.paidPlanCountries.contains(countryId) else { return nil }
        let m = CountryMetricsService.compute(for: countryId)
        var parts: [String] = []
        if m.wizardTracksCount > 0 {
            parts.append(String(localized: "\(m.wizardTracksCount) step-by-step wizards"))
        } else if m.visaPathsCount > 0 {
            parts.append(String(localized: "\(m.visaPathsCount) visa paths"))
        }
        if m.documentsCount > 0 {
            parts.append(String(localized: "\(m.documentsCount) documents"))
        }
        if m.citiesCovered > 0 {
            parts.append(m.citiesCovered == 1 ? String(localized: "1 city") : String(localized: "\(m.citiesCovered) cities"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private struct BundleAnchor {
        let individualSum: String
        let savings: String
    }

    /// Computes the strikethrough sum-of-individual-packs and the savings vs. the bundle.
    /// Returns nil when StoreKit hasn't loaded products yet, or when the bundle isn't
    /// actually cheaper than the individual sum — never show a misleading anchor.
    /// Only sums the legacy 9 per-country packs (region bundles + subscriptions are not
    /// "individual" alternatives to the lifetime SKU).
    private func bundleSavingsAnchor() -> BundleAnchor? {
        let legacyPackIds: Set<String> = [
            PurchaseManager.productPortugal,
            PurchaseManager.productMexico,
            PurchaseManager.productIreland,
            PurchaseManager.productItaly,
            PurchaseManager.productGermany,
            PurchaseManager.productPoland,
            PurchaseManager.productArgentina,
            PurchaseManager.productHungary,
            PurchaseManager.productUkAncestry
        ]
        let individualProducts = purchaseManager.products.filter { legacyPackIds.contains($0.id) }
        guard !individualProducts.isEmpty,
              let bundle = purchaseManager.products.first(where: { $0.id == PurchaseManager.productAllCountries })
        else { return nil }

        let individualSum = individualProducts.map(\.price).reduce(Decimal(0), +)
        guard individualSum > bundle.price else { return nil }

        let savings = individualSum - bundle.price
        return BundleAnchor(
            individualSum: bundle.priceFormatStyle.format(individualSum),
            savings: bundle.priceFormatStyle.format(savings)
        )
    }
}

// MARK: - Purchase error alert

extension View {
    /// Shows `PurchaseManager.purchaseErrorMessage` as an alert and clears it on dismiss.
    /// Purchase buttons use `try?`, so without this a failed purchase gave no feedback.
    func purchaseErrorAlert(_ purchaseManager: PurchaseManager) -> some View {
        alert(
            "Purchase",
            isPresented: Binding(
                get: { purchaseManager.purchaseErrorMessage != nil },
                set: { if !$0 { purchaseManager.purchaseErrorMessage = nil } }
            ),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(purchaseManager.purchaseErrorMessage ?? "") }
        )
    }
}
