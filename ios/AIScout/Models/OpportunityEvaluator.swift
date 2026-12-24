import Foundation

/// SPEC §8 opportunity thresholds as a plain value type, so the decision
/// logic is testable without touching SwiftData. Defaults are the spec's
/// initial values.
struct OpportunityThresholds: Equatable, Codable {
    /// Estimated net profit below this (EUR) → ignore.
    var ignoreBelowNetProfit: Double = 5
    /// Profit in [ignoreBelow … this] → low priority; above this → notify.
    var lowPriorityMaxNetProfit: Double = 15
    /// ROI above this percent → high priority.
    var highPriorityROIPercent: Double = 100
    /// Identification confidence below this → request closer inspection.
    var uncertainIdentificationConfidence: Double = 0.6

    init(ignoreBelowNetProfit: Double = 5,
         lowPriorityMaxNetProfit: Double = 15,
         highPriorityROIPercent: Double = 100,
         uncertainIdentificationConfidence: Double = 0.6) {
        self.ignoreBelowNetProfit = ignoreBelowNetProfit
        self.lowPriorityMaxNetProfit = lowPriorityMaxNetProfit
        self.highPriorityROIPercent = highPriorityROIPercent
        self.uncertainIdentificationConfidence = uncertainIdentificationConfidence
    }
}

/// Applies the SPEC §8 opportunity rules.
///
/// Ladder order (first match wins):
/// 1. uncertain identification → `.inspectCloser` — an untrusted
///    identification cannot support any profit claim, so the numbers are
///    meaningless until the user looks closer;
/// 2. profit < ignore threshold → `.ignore` (hard gate: a trivial absolute
///    win is never worth attention, even at a huge ROI);
/// 3. ROI > high-priority threshold → `.highPriority` (the spec lists the
///    ROI rule last, so it promotes anything above the ignore gate);
/// 4. profit > low-priority max → `.notify`;
/// 5. otherwise → `.lowPriority`.
enum OpportunityEvaluator {
    static func evaluate(netProfit: Double,
                          roiPercent: Double?,
                          identificationConfidence: Double?,
                          thresholds: OpportunityThresholds) -> OpportunityPriority {
        // Rule 1: uncertain or missing identification.
        let identificationIsUncertain: Bool
        if let confidence = identificationConfidence {
            identificationIsUncertain = confidence < thresholds.uncertainIdentificationConfidence
        } else {
            identificationIsUncertain = true
        }
        if identificationIsUncertain {
            return .inspectCloser
        }

        // Rule 2: absolute profit gate.
        if netProfit < thresholds.ignoreBelowNetProfit {
            return .ignore
        }

        // Rule 3: ROI promotion.
        if let roi = roiPercent, roi > thresholds.highPriorityROIPercent {
            return .highPriority
        }

        // Rules 4–5: profit bands.
        if netProfit > thresholds.lowPriorityMaxNetProfit {
            return .notify
        }
        return .lowPriority
    }
}
