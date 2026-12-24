import SwiftUI

/// Small colored tag for the SPEC §8 decision attached to an observation.
/// `nil` priority renders as a neutral "pending" badge.
struct RecommendationBadge: View {
    let priority: OpportunityPriority?

    private var key: String {
        priority?.localizedKey ?? "rec.pending"
    }

    private var color: Color {
        switch priority {
        case .highPriority: return .green
        case .notify: return .blue
        case .lowPriority: return .yellow
        case .inspectCloser: return .orange
        case .ignore: return .gray
        case nil: return .gray
        }
    }

    var body: some View {
        Text(L10n.t(key))
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
