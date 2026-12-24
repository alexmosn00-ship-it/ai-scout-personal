import XCTest
@testable import AIScout

/// SPEC §8 decision ladder, including exact boundaries and the
/// interpretation documented in OpportunityEvaluator (uncertain first,
/// €5 ignore gate hard, ROI > 100% promotes above the gate).
final class OpportunityEvaluatorTests: XCTestCase {
    private let defaults = OpportunityThresholds()

    private func evaluate(profit: Double,
                          roi: Double?,
                          confidence: Double? = 0.9,
                          thresholds: OpportunityThresholds? = nil) -> OpportunityPriority {
        OpportunityEvaluator.evaluate(
            netProfit: profit,
            roiPercent: roi,
            identificationConfidence: confidence,
            thresholds: thresholds ?? defaults)
    }

    // MARK: Profit bands (SPEC §8 defaults)

    func testIgnoreBelowFive() {
        XCTAssertEqual(evaluate(profit: 4.99, roi: 10), .ignore)
        XCTAssertEqual(evaluate(profit: 0, roi: nil), .ignore)
        XCTAssertEqual(evaluate(profit: -10, roi: nil), .ignore)
    }

    func testLowPriorityBandIsInclusiveAtBothEnds() {
        XCTAssertEqual(evaluate(profit: 5, roi: 10), .lowPriority)
        XCTAssertEqual(evaluate(profit: 10, roi: 50), .lowPriority)
        XCTAssertEqual(evaluate(profit: 15, roi: nil), .lowPriority)
    }

    func testNotifyAboveFifteen() {
        XCTAssertEqual(evaluate(profit: 15.01, roi: 50), .notify)
        XCTAssertEqual(evaluate(profit: 30, roi: nil), .notify)
    }

    // MARK: ROI rule

    func testHighPriorityRequiresROIStrictlyAboveOneHundred() {
        XCTAssertEqual(evaluate(profit: 30, roi: 100), .notify)      // boundary
        XCTAssertEqual(evaluate(profit: 30, roi: 100.5), .highPriority)
    }

    func testUnknownROICannotReachHighPriority() {
        // Purchase price unknown → ROI nil → no promotion (SPEC §6).
        XCTAssertEqual(evaluate(profit: 30, roi: nil), .notify)
    }

    func testROIPromotesAboveIgnoreGate() {
        // The spec lists the ROI rule last: it promotes non-ignored items…
        XCTAssertEqual(evaluate(profit: 10, roi: 200), .highPriority)
        // …but the €5 ignore gate stays hard.
        XCTAssertEqual(evaluate(profit: 4, roi: 500), .ignore)
    }

    // MARK: Uncertain identification (SPEC §8: request closer inspection)

    func testUncertainIdentificationWinsOverEverything() {
        XCTAssertEqual(evaluate(profit: 30, roi: 300, confidence: 0.5), .inspectCloser)
        XCTAssertEqual(evaluate(profit: 30, roi: 300, confidence: nil), .inspectCloser)
        XCTAssertEqual(evaluate(profit: 3, roi: 1, confidence: 0.2), .inspectCloser)
    }

    func testConfidenceBoundaryIsStrictlyBelow() {
        XCTAssertEqual(evaluate(profit: 30, roi: 10, confidence: 0.6), .notify)
        XCTAssertEqual(evaluate(profit: 30, roi: 10, confidence: 0.59), .inspectCloser)
    }

    // MARK: User-tuned thresholds

    func testCustomThresholdsAreRespected() {
        var tuned = OpportunityThresholds()
        tuned.ignoreBelowNetProfit = 10
        tuned.highPriorityROIPercent = 50
        XCTAssertEqual(evaluate(profit: 8, roi: 10, thresholds: tuned), .ignore)
        XCTAssertEqual(evaluate(profit: 20, roi: 60, thresholds: tuned), .highPriority)
        XCTAssertEqual(evaluate(profit: 20, roi: 10, thresholds: tuned), .notify)
    }

    func testDefaultThresholdsMatchSpec() {
        XCTAssertEqual(defaults.ignoreBelowNetProfit, 5)      // SPEC §8: < €5 ignore
        XCTAssertEqual(defaults.lowPriorityMaxNetProfit, 15)  // SPEC §8: 5–15 low
        XCTAssertEqual(defaults.highPriorityROIPercent, 100)  // SPEC §8: ROI > 100% high
        XCTAssertEqual(defaults.uncertainIdentificationConfidence, 0.6)
    }
}
