import SwiftUI
import StoreKit
import UIKit

/// One place for plan, appearance, tools and account. Opened from the gear in the
/// top bar on every tab.
struct SettingsView: View {
    @EnvironmentObject var themeVM: ThemeViewModel
    @EnvironmentObject var purchaseManager: PurchaseManager
    @EnvironmentObject var countrySelection: CountrySelection
    @ObservedObject private var auth = AuthService.shared
    @ObservedObject private var help = HelpOrgs.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showPaywall = false
    @State private var showDebugEvents = false
    @State private var isRestoring = false
    @State private var restoreMessage: String?
    @State private var showDeleteConfirm = false
    @State private var deleteError: String?
    @State private var redeemMessage: String?

    private var unlockedCount: Int {
        DestinationConfig.allDestinations.filter { purchaseManager.isCountryUnlocked($0.id) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                planSection
                appearanceSection
                languageSection
                toolsSection
                accountSection
                moreFromUsSection
                if !help.orgs.isEmpty {
                    getHelpSection
                }
                aboutSection
            }
            .task { await help.refresh() }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(source: "settings", countryId: countrySelection.current).environmentObject(purchaseManager)
            }
            .alert("Delete your account?", isPresented: $showDeleteConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { deleteAccount() }
            } message: {
                Text("This permanently deletes your account and your saved tasks, documents and progress. It can't be undone. Active App Store subscriptions must be cancelled separately in your Apple ID settings.")
            }
            .alert("Couldn't delete account", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteError ?? "")
            }
        }
    }

    // MARK: - Sections

    private var planSection: some View {
        Section {
            if purchaseManager.hasAllAccess {
                VStack(alignment: .leading, spacing: 4) {
                    Label("All Access: every country unlocked", systemImage: "checkmark.seal.fill")
                        .foregroundColor(.goPrimary)
                    if let source = purchaseManager.accessSourceDescription {
                        Text(source)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Free plan")
                        .font(.headline)
                    Text("\(unlockedCount) of \(DestinationConfig.allDestinations.count) countries unlocked")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Button {
                    showPaywall = true
                } label: {
                    Label("See plans and bundles", systemImage: "crown.fill")
                        .font(.body.weight(.semibold))
                }
            }

            Button {
                Task {
                    isRestoring = true
                    purchaseManager.purchaseErrorMessage = nil
                    await purchaseManager.restorePurchases()
                    isRestoring = false
                    restoreMessage = purchaseManager.purchaseErrorMessage
                        ?? String(localized: "Restore finished. Anything bought with this Apple ID is unlocked.")
                }
            } label: {
                HStack {
                    Label("Restore Purchases", systemImage: "arrow.clockwise")
                    if isRestoring {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isRestoring)

            if let restoreMessage {
                Text(restoreMessage)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Button {
                presentRedeemSheet()
            } label: {
                Label("Redeem a code", systemImage: "giftcard")
            }
            .accessibilityHint("Opens the App Store sheet to enter an offer code")

            if let redeemMessage {
                Text(redeemMessage)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            if purchaseManager.subscriptionStatus.isActive {
                Link(destination: URL(string: "https://apps.apple.com/account/subscriptions")!) {
                    Label("Manage Subscription", systemImage: "creditcard")
                }
            }
        } header: {
            Text("Your plan")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: Binding(
                get: { themeVM.appearance },
                set: { themeVM.appearance = $0 }
            )) {
                ForEach(ThemeViewModel.Appearance.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    /// Per-app language lives in iOS Settings (Apple's recommended pattern). It shows up
    /// there automatically once the app ships 2+ localizations, so this row just deep links
    /// to the app's own page in Settings instead of overriding the locale in-app.
    private var languageSection: some View {
        Section {
            Button {
                AppLanguage.openSystemSettings()
            } label: {
                HStack {
                    Label("Language / Idioma", systemImage: "globe")
                        .foregroundColor(.primary)
                    Spacer()
                    Text(AppLanguage.currentDisplayName)
                        .foregroundColor(.secondary)
                    Image(systemName: "arrow.up.forward.app")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .accessibilityHint("Opens iOS Settings to change the app language")
        } footer: {
            Text("Change the app language in iOS Settings. GoThere follows your choice.")
        }
    }

    private var toolsSection: some View {
        Section("Tools") {
            NavigationLink {
                DestinationsView()
            } label: {
                Label("All Destinations", systemImage: "globe.europe.africa")
            }
            NavigationLink {
                VisaWizardView(countryId: countrySelection.current)
            } label: {
                Label("Visa Wizard", systemImage: "wand.and.stars")
            }
            NavigationLink {
                CostCalculatorView()
            } label: {
                Label("Cost Calculator", systemImage: "eurosign.circle")
            }
        }
    }

    private var accountSection: some View {
        Section("Account") {
            Button("Sign Out") {
                dismiss()
                AuthService.shared.signOut()
            }
            if !auth.isGuest {
                Button("Delete Account", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
        }
    }

    private var moreFromUsSection: some View {
        Section("More from us") {
            ForEach([PromoApp.localista, .passdgt], id: \.self) { app in
                Button {
                    CrossPromo.open(app, placement: .settings, countryId: countrySelection.current)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.title)
                            Text(app.subtitle)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    } icon: {
                        Image(app.iconName)
                            .renderingMode(.original)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
        }
    }

    private var getHelpSection: some View {
        Section {
            NavigationLink {
                GetHelpView()
            } label: {
                Label("Get help", systemImage: "hands.sparkles")
            }
        }
    }

    private var aboutSection: some View {
        Section {
            Link("Privacy Policy", destination: URL(string: "https://getgothere.app/privacy.html")!)
            Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
            Link("Contact Support", destination: URL(string: "mailto:gabriel@getgothere.app")!)
            if showDebugEvents {
                NavigationLink("Debug: analytics events") { DebugEventsView() }
            }
        } footer: {
            // Five taps, and only in simulator or TestFlight builds.
            Text("GoThere \(appVersion)")
                .onTapGesture(count: 5) { if Analytics.isInternalBuild { showDebugEvents = true } }
        }
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "\(v) (\(b))"
    }

    /// StoreKit 2 offer code sheet. A redeemed code arrives through
    /// `PurchaseManager`'s `Transaction.updates` listener, which unlocks access.
    private func presentRedeemSheet() {
        redeemMessage = nil
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            redeemMessage = String(localized: "Couldn't open the code sheet. Please try again.")
            return
        }
        Task {
            do {
                try await AppStore.presentOfferCodeRedeemSheet(in: scene)
            } catch {
                redeemMessage = String(localized: "Couldn't open the code sheet. Please try again.")
            }
        }
    }

    private func deleteAccount() {
        Task {
            do {
                try await AuthService.shared.deleteAccount()
                AuthService.shared.signOut()
                dismiss()
            } catch {
                deleteError = String(localized: "For security, please sign out, sign back in, and try again. (\(error.localizedDescription))")
            }
        }
    }
}
