import Foundation

/// Selling costs on one marketplace (SPEC §6 "marketplace fees, shipping,
/// other costs"). All amounts EUR; editable in Settings (DECISIONS D-14).
struct CostModel: Equatable {
    /// Final-value fee in percent of the sale price.
    var feePercent: Double
    /// Fixed fee per sale.
    var fixedFee: Double
    /// Shipping the seller pays (if buyers pay shipping, set 0).
    var shipping: Double
    /// Anything else (packaging, travel, cleaning).
    var other: Double

    func fees(forSalePrice price: Double) -> Double {
        max(0, price) * feePercent / 100 + fixedFee
    }

    /// Everything deducted from the sale price except the purchase price.
    func totalCosts(forSalePrice price: Double) -> Double {
        fees(forSalePrice: price) + shipping + other
    }
}

/// SPEC §6 risk assessment for one estimate (pure, unit-tested).
enum RiskAssessor {
    /// Localization keys of the reasons, in display order.
    static func assess(identificationConfidence: Double,
                       evidence: PriceEvidenceKind,
                       comparableCount: Int,
                       dispersion: Double) -> (level: RiskLevel, reasons: [String]) {
        var score = 0
        var reasons: [String] = []
        if identificationConfidence < 0.6 {
            score += 2; reasons.append("risk.identification")
        } else if identificationConfidence < 0.8 {
            score += 1; reasons.append("risk.identification")
        }
        switch evidence {
        case .soldPrice: break
        case .activeListing: score += 1; reasons.append("risk.askingPrices")
        case .estimatedValue: score += 2; reasons.append("risk.noComparables")
        }
        if comparableCount < 3 {
            score += 2; reasons.append("risk.fewComparables")
        } else if comparableCount < 6 {
            score += 1; reasons.append("risk.fewComparables")
        }
        if dispersion > 0.6 {
            score += 2; reasons.append("risk.spread")
        } else if dispersion > 0.3 {
            score += 1; reasons.append("risk.spread")
        }
        let level: RiskLevel = score <= 1 ? .low : (score <= 3 ? .medium : .high)
        return (level, reasons)
    }
}

/// Derived opportunity numbers (pure).
enum OpportunityMath {
    /// Profit when the item costs nothing — an upper bound used while the
    /// purchase price is unknown (DECISIONS D-13).
    static func potentialProfit(resale: Double, costs: CostModel) -> Double {
        resale - costs.totalCosts(forSalePrice: resale)
    }

    /// Highest purchase price that still leaves `targetProfit`.
    /// Negative → not worth buying at any price.
    static func maxPurchasePrice(resale: Double, costs: CostModel, targetProfit: Double) -> Double {
        potentialProfit(resale: resale, costs: costs) - targetProfit
    }
}
