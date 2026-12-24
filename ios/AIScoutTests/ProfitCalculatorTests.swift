import XCTest
@testable import AIScout

/// SPEC §6 profit/ROI math, including the division-by-zero guard.
final class ProfitCalculatorTests: XCTestCase {
    func testNetProfitBasic() {
        XCTAssertEqual(ProfitCalculator.netProfit(expectedResale: 50, purchasePrice: 20), 30)
    }

    func testNetProfitWithAllCosts() {
        let profit = ProfitCalculator.netProfit(
            expectedResale: 100,
            purchasePrice: 40,
            marketplaceFees: 8,
            shippingCosts: 5,
            otherCosts: 2)
        XCTAssertEqual(profit, 45)
    }

    func testNetProfitNegative() {
        XCTAssertEqual(ProfitCalculator.netProfit(expectedResale: 10, purchasePrice: 20), -10)
    }

    func testNetProfitZeroResale() {
        XCTAssertEqual(ProfitCalculator.netProfit(expectedResale: 0, purchasePrice: 5), -5)
    }

    func testROIBasic() {
        XCTAssertEqual(ProfitCalculator.roiPercent(netProfit: 20, purchasePrice: 40) ?? -1,
                       50, accuracy: 0.001)
    }

    func testROIIgnoresCostsInDenominator() {
        // ROI is profit/purchase — fees/shipping only affect the numerator.
        let roi = ProfitCalculator.roiPercent(netProfit: 37, purchasePrice: 20) ?? -1
        XCTAssertEqual(roi, 185, accuracy: 0.001)
    }

    func testROIGuardsDivisionByZero() {
        XCTAssertNil(ProfitCalculator.roiPercent(netProfit: 10, purchasePrice: 0))
    }

    func testROIGuardsNegativePurchase() {
        XCTAssertNil(ProfitCalculator.roiPercent(netProfit: 10, purchasePrice: -5))
    }

    func testROIBoundaryAtOneHundred() {
        XCTAssertEqual(ProfitCalculator.roiPercent(netProfit: 40, purchasePrice: 40) ?? -1,
                       100, accuracy: 0.001)
    }
}
