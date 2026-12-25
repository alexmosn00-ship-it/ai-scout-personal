import SwiftData
import SwiftUI

/// SPEC §10 Discoveries: all recorded observations with identification,
/// resale estimate, profit and confidence. Identifications and price
/// evidence are filled in by Phases 4–6; every price row carries its
/// evidence label so asking prices are never read as confirmed sales.
struct DiscoveriesView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var app: AppEnvironment
    @Query(sort: \ProductObservation.capturedAt, order: .reverse)
    private var observations: [ProductObservation]

    var body: some View {
        NavigationStack {
            Group {
                if observations.isEmpty {
                    ContentUnavailableView {
                        Label(L10n.t("discoveries.title"), systemImage: "sparkles")
                    } description: {
                        Text(L10n.t("discoveries.empty"))
                    }
                } else {
                    List {
                        ForEach(observations) { observation in
                            NavigationLink {
                                ObservationDetailView(observation: observation)
                            } label: {
                                row(observation)
                            }
                        }
                        // SPEC §11: swipe to delete individual observations.
                        .onDelete(perform: delete)
                    }
                }
            }
            .navigationTitle(L10n.t("discoveries.title"))
        }
    }

    // MARK: - Rows

    private func row(_ observation: ProductObservation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(observation.identification?.displayName
                     ?? L10n.t("discoveries.unidentified"))
                    .font(.headline)
                Spacer()
                RecommendationBadge(priority: observation.recommendation)
            }

            if let price = observation.priceEstimate {
                priceLine(price)
                profitLine(price)
            } else if observation.isPricePending {
                Text(L10n.t("detail.pricePending"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text(L10n.t("discoveries.noEstimate"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let identification = observation.identification {
                Text("\(L10n.t("discoveries.confidence")): "
                     + Fmt.percent(identification.confidence * 100))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    /// Price with its SPEC §5 evidence label — an asking price is always
    /// visibly different from a confirmed sold price.
    private func priceLine(_ price: PriceEstimate) -> some View {
        HStack(spacing: 6) {
            Text(Fmt.money(price.expectedResalePrice, currency: price.currencyCode))
            Text(L10n.t(price.evidenceKind.localizedKey))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    @ViewBuilder private func profitLine(_ price: PriceEstimate) -> some View {
        if let text = profitText(price) {
            Text(text)
                .font(.subheadline)
        } else {
            // Profit cannot be claimed while the purchase price is unknown:
            // show the most it is worth paying instead (DECISIONS D-13).
            Text(String(format: L10n.t("discoveries.maxPurchase"),
                        Fmt.money(max(0, price.maxPurchasePrice(
                            targetProfit: app.settings.lowPriorityMaxNetProfit)))))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    /// "Прибыль ≈ 12,50 € · ROI 240%" — the ≈ keeps profit visibly an
    /// estimate. Nil when the purchase price is unknown.
    private func profitText(_ price: PriceEstimate) -> String? {
        guard let profit = price.netProfit else { return nil }
        var parts = ["\(L10n.t("discoveries.profit")) ≈ "
                     + Fmt.money(profit, currency: price.currencyCode)]
        if let roi = price.roiPercent {
            parts.append("\(L10n.t("discoveries.roi")) \(Fmt.percent(roi))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Deletion

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            context.delete(observations[index])
        }
        try? context.save()
    }
}
