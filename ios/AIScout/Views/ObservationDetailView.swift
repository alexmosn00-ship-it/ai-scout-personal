import SwiftData
import SwiftUI
import UIKit

/// One observation in full (SPEC §6 "every opportunity must contain …"):
/// image, identification + confidence, expected resale with its price
/// evidence, purchase price, expenses, net profit, ROI, risk and the
/// recommendation — plus the user override (SPEC §8).
struct ObservationDetailView: View {
    @EnvironmentObject private var app: AppEnvironment
    @Bindable var observation: ProductObservation

    @State private var purchaseText = ""
    @State private var isChecking = false
    @State private var cloudFailed = false

    var body: some View {
        Form {
            if let image = loadImage() {
                Section {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 280)
                        .frame(maxWidth: .infinity)
                }
            }

            Section(L10n.t("detail.identification")) {
                LabeledContent(L10n.t("detail.name"),
                               value: observation.identification?.displayName ?? L10n.t("discoveries.unidentified"))
                if let identification = observation.identification {
                    LabeledContent(L10n.t("detail.category"),
                                   value: L10n.t("category.\(identification.productCategory.rawValue)"))
                    LabeledContent(L10n.t("discoveries.confidence"),
                                   value: Fmt.percent(identification.confidence * 100))
                    LabeledContent(L10n.t("detail.engine"), value: L10n.t("engine.\(identification.engine.rawValue)"))
                    optionalRow("detail.sku", identification.sku)
                    optionalRow("detail.gtin", identification.gtin)
                    optionalRow("detail.age", identification.approximateAge)
                    optionalRow("detail.condition", identification.condition)
                    optionalRow("detail.completeness", identification.completeness)
                }
                RecommendationBadge(priority: observation.recommendation)
            }

            if let price = observation.priceEstimate {
                priceSection(price)
            } else {
                Section(L10n.t("detail.price")) {
                    Text(L10n.t(observation.isPricePending ? "detail.pricePending" : "discoveries.noEstimate"))
                        .foregroundStyle(.secondary)
                }
            }

            if let text = observation.recognizedText {
                Section(L10n.t("scanning.devTest.ocr")) {
                    Text(text).font(.caption)
                }
            }
            if !observation.barcodePayloads.isEmpty {
                Section(L10n.t("scanning.devTest.barcodes")) {
                    Text(observation.barcodePayloads.joined(separator: "\n")).font(.caption.monospaced())
                }
            }

            Section(L10n.t("detail.actions")) {
                HStack {
                    Button(L10n.t("detail.save")) {
                        app.pipeline.setDecision(.saved, for: observation)
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    Button(L10n.t("detail.ignore")) {
                        app.pipeline.setDecision(.ignored, for: observation)
                    }
                    .buttonStyle(.bordered)
                }
                if let decision = observation.userDecision {
                    Text(L10n.t("decision.\(decision.rawValue)")).font(.caption).foregroundStyle(.secondary)
                }
                Button(isChecking ? L10n.t("detail.cloudChecking") : L10n.t("detail.cloudCheck")) {
                    isChecking = true
                    Task {
                        cloudFailed = !(await app.pipeline.forceCloudCheck(observation))
                        isChecking = false
                    }
                }
                .disabled(isChecking || observation.imageReference == nil)
                if cloudFailed {
                    Text(L10n.t("detail.cloudFailed")).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(Fmt.time(observation.capturedAt))
        .onAppear {
            if let purchase = observation.priceEstimate?.purchasePrice {
                purchaseText = String(format: "%.2f", purchase)
            }
        }
    }

    @ViewBuilder
    private func priceSection(_ price: PriceEstimate) -> some View {
        Section {
            LabeledContent(L10n.t("detail.resale"),
                           value: Fmt.money(price.expectedResalePrice, currency: price.currencyCode))
            LabeledContent(L10n.t("detail.evidence"), value: L10n.t(price.evidenceKind.localizedKey))
            if let marketplace = price.evidenceMarketplace {
                LabeledContent(L10n.t("detail.marketplace"),
                               value: "\(marketplace) · \(price.comparableCount)")
            }
            if let low = price.lowPrice, let high = price.highPrice {
                LabeledContent(L10n.t("detail.range"),
                               value: "\(Fmt.money(low)) – \(Fmt.money(high))")
            }
            HStack {
                Text(L10n.t("detail.purchase"))
                TextField("0", text: $purchaseText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                Button(L10n.t("detail.apply")) {
                    if let value = Double(purchaseText.replacingOccurrences(of: ",", with: ".")) {
                        app.pipeline.setPurchasePrice(value, for: observation, source: "manual")
                    }
                }
            }
            LabeledContent(L10n.t("detail.fees"), value: Fmt.money(price.marketplaceFees))
            LabeledContent(L10n.t("detail.shipping"), value: Fmt.money(price.shippingCosts))
            if price.otherCosts > 0 {
                LabeledContent(L10n.t("detail.other"), value: Fmt.money(price.otherCosts))
            }
            if let profit = price.netProfit {
                LabeledContent(L10n.t("discoveries.profit"), value: "≈ " + Fmt.money(profit))
                if let roi = price.roiPercent {
                    LabeledContent(L10n.t("discoveries.roi"), value: Fmt.percent(roi))
                }
            } else {
                LabeledContent(L10n.t("detail.maxPurchase"),
                               value: Fmt.money(max(0, price.maxPurchasePrice(
                                   targetProfit: app.settings.lowPriorityMaxNetProfit))))
            }
            LabeledContent(L10n.t("detail.risk"), value: L10n.t("risk.level.\(price.riskLevel.rawValue)"))
            if let note = price.note, !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.t("detail.price"))
        } footer: {
            if price.isUncertain {
                Text(L10n.t("detail.uncertainFooter"))
            }
        }
    }

    @ViewBuilder
    private func optionalRow(_ key: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(L10n.t(key), value: value)
        }
    }

    private func loadImage() -> UIImage? {
        guard let reference = observation.imageReference else { return nil }
        return UIImage(contentsOfFile: app.imageCache.url(for: reference).path)
    }
}
