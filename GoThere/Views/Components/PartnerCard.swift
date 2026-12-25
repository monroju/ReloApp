import SwiftUI

/// Which steps get a partner card. Same rules as Android `PartnerCard.kt`.
enum PartnerCards {
    /// Preferred first. A partner shows only when the feed has a tracking link for the country.
    static let healthInsurers: [(id: String, name: String)] = [("feather", "Feather"), ("genki", "Genki")]

    /// Steps that need a public or locally recognised policy, which these insurers do not sell.
    private static let notAFit = ["imss", "provincial", "recognised", "recognized"]

    static func wantsInsurer(title: String, completed: Bool) -> Bool {
        let title = title.lowercased()
        return !completed && title.contains("health insurance") && !notAFit.contains { title.contains($0) }
    }

    /// One card per list: the first step that wants it.
    static func cardTask(_ tasks: [TaskItem]) -> TaskItem? {
        tasks.first { wantsInsurer(title: $0.title, completed: $0.completed) }
    }

    static func placement(dueAt: Date?, now: Date = Date()) -> String {
        guard let dueAt, dueAt.timeIntervalSince(now) <= 30 * 24 * 3600 else { return "task_insurance" }
        return "task_due_soon"
    }
}

/// Labelled insurer link for `countryId`. Draws nothing when no insurer is live there.
struct InsurancePartnerCard: View {
    let countryId: String
    let placement: String
    @ObservedObject private var partners = PartnerLinks.shared
    @Environment(\.openURL) private var openURL

    private var hit: (id: String, name: String, url: URL)? {
        for p in PartnerCards.healthInsurers {
            if let url = partners.url(forPartnerId: p.id, countryId: countryId) { return (p.id, p.name, url) }
        }
        return nil
    }

    var body: some View {
        if let hit {
            VStack(alignment: .leading, spacing: 6) {
                Text("Need health insurance for your visa?")
                    .font(.subheadline.bold())
                Text("Rules differ by consulate, and some refuse copays or deductibles. Check the policy with yours before you pay.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button("See \(hit.name) plans") {
                    Analytics.affiliateClicked(hit.id, placement: placement, destination: countryId)
                    openURL(hit.url)
                }
                .buttonStyle(.bordered)
                .tint(.goPrimary)
                Text("Partner link: GoThere may earn a commission at no extra cost to you.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }
}
