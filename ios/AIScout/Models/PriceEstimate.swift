import Foundation
import SwiftData

/// SPEC §5 price evidence. Asking prices are NEVER confirmed transactions:
/// only historical sold prices count as confirmed. `isUncertain` below
/// derives from this, so every estimate is explicitly marked.
enum PriceEvidenceKind: String, Codable, CaseIterable {
    /// Current listing price — an asking price, not a sale.
    case activeListing
    /// Historical sold price — the only confirmed evidence.
    case soldPrice
    /// Model/app estimate without direct comparables.
    case estimatedValue
}

/// Overall risk of the price estimate being wrong (SPEC §6).
enum RiskLevel: String, Codable, CaseIterable {
    case low, medium, high
}

/// Expected resale value with its evidence trail (SPEC §5/§6).
@Model
final class PriceEstimate {
    var id: UUID
    var createdAt: Date
    /// Expected resale price (in `currencyCode`).
    var expectedResalePrice: Double
    /// The price the user would pay / the seller asks; nil when unknown at
    /// scan time (SPEC §6: "purchase price, if known").
    var purchasePrice: Double?
    var marketplaceFees: Double
    var shippingCosts: Double
    var otherCosts: Double
    var currencyCode: String
    /// SPEC §5 evidence kind — see `PriceEvidenceKind`.
    var evidenceRaw: String
    /// Which marketplace the comparables came from, e.g. "eBay" (Phase 5).
    var evidenceMarketplace: String?
    /// How many comparable listings/prices back this estimate (Phase 5).
    var comparableCount: Int
    /// Overall risk assessment (SPEC §6).
    var riskRaw: String
    /// Human-readable caveat for uncertain numbers (SPEC §5).
    var note: String?
    /// Cheapest / dearest comparable used (after outlier trimming).
    var lowPrice: Double?
    var highPrice: Double?
    /// Spread of comparables (IQR / median).
    var dispersion: Double = 0
    /// Where the purchase price came from: "tag", "voice", "manual".
    var purchasePriceSource: String?

    var observation: ProductObservation?

    // MARK: Typed accessors

    var evidenceKind: PriceEvidenceKind {
        get { PriceEvidenceKind(rawValue: evidenceRaw) ?? .estimatedValue }
        set { evidenceRaw = newValue.rawValue }
    }

    var riskLevel: RiskLevel {
        get { RiskLevel(rawValue: riskRaw) ?? .medium }
        set { riskRaw = newValue.rawValue }
    }

    /// SPEC §5: explicitly mark uncertain numbers. Only historical sold
    /// prices are confirmed; asking prices and model estimates are not.
    var isUncertain: Bool {
        evidenceKind != .soldPrice
    }

    /// Net profit per SPEC §6, or nil while the purchase price is unknown
    /// (profit cannot be claimed without it).
    var netProfit: Double? {
        guard let purchase = purchasePrice else { return nil }
        return ProfitCalculator.netProfit(
            expectedResale: expectedResalePrice,
            purchasePrice: purchase,
            marketplaceFees: marketplaceFees,
            shippingCosts: shippingCosts,
            otherCosts: otherCosts)
    }

    /// Profit if the item were free — upper bound while the purchase price
    /// is unknown (DECISIONS D-13).
    var potentialProfit: Double {
        expectedResalePrice - marketplaceFees - shippingCosts - otherCosts
    }

    /// Highest purchase price that still leaves `targetProfit`.
    func maxPurchasePrice(targetProfit: Double) -> Double {
        potentialProfit - targetProfit
    }

    /// ROI percent per SPEC §6, or nil when the purchase price is unknown or
    /// unusable (division-by-zero guard inside ProfitCalculator).
    var roiPercent: Double? {
        guard let purchase = purchasePrice, purchase > 0, let profit = netProfit else {
            return nil
        }
        return ProfitCalculator.roiPercent(netProfit: profit, purchasePrice: purchase)
    }

    init(id: UUID = UUID(),
         createdAt: Date = Date(),
         expectedResalePrice: Double,
         purchasePrice: Double? = nil,
         marketplaceFees: Double = 0,
         shippingCosts: Double = 0,
         otherCosts: Double = 0,
         currencyCode: String = "EUR",
         evidenceKind: PriceEvidenceKind = .estimatedValue,
         evidenceMarketplace: String? = nil,
         comparableCount: Int = 0,
         riskLevel: RiskLevel = .medium,
         note: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.expectedResalePrice = expectedResalePrice
        self.purchasePrice = purchasePrice
        self.marketplaceFees = marketplaceFees
        self.shippingCosts = shippingCosts
        self.otherCosts = otherCosts
        self.currencyCode = currencyCode
        self.evidenceRaw = evidenceKind.rawValue
        self.evidenceMarketplace = evidenceMarketplace
        self.comparableCount = comparableCount
        self.riskRaw = riskLevel.rawValue
        self.note = note
        self.lowPrice = nil
        self.highPrice = nil
        self.dispersion = 0
        self.purchasePriceSource = nil
        self.observation = nil
    }
}
