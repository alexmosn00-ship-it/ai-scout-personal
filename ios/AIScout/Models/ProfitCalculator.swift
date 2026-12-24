import Foundation

/// Pure profit/ROI math, exactly per SPEC §6:
///
/// ```
/// Profit = Expected resale price − Purchase price − Marketplace fees
///        − Shipping − Other costs
/// ROI    = (Profit / Purchase price) × 100
/// ```
///
/// Kept free of any framework dependency so it is trivially unit-testable.
enum ProfitCalculator {
    /// Net profit in the price's currency (all inputs same currency).
    static func netProfit(expectedResale: Double,
                          purchasePrice: Double,
                          marketplaceFees: Double = 0,
                          shippingCosts: Double = 0,
                          otherCosts: Double = 0) -> Double {
        expectedResale - purchasePrice - marketplaceFees - shippingCosts - otherCosts
    }

    /// ROI in percent. Returns `nil` when the purchase price is not a usable
    /// positive number (division-by-zero / negative-purchase guard).
    static func roiPercent(netProfit: Double, purchasePrice: Double) -> Double? {
        guard purchasePrice > 0 else { return nil }
        return (netProfit / purchasePrice) * 100
    }
}
