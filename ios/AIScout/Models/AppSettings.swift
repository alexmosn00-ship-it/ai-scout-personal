import Foundation
import SwiftData

/// AI processing mode (SPEC §4/§9).
enum AIMode: String, Codable, CaseIterable {
    /// On-device only: no paid API calls, zero cost. Must always work.
    case localOnly
    /// Local first; cloud verification only when confidence is insufficient
    /// and the monthly budget allows it.
    case hybrid
}

/// App-wide settings, stored as a single local row (SPEC §10 "Settings",
/// §8 thresholds, §9 budget). No accounts, no cloud sync (SPEC §11).
@Model
final class AppSettings {
    /// Marker for the single settings row.
    var settingsKey: String
    var createdAt: Date

    // MARK: SPEC §8 — notification thresholds (EUR)

    var ignoreBelowNetProfit: Double
    var lowPriorityMaxNetProfit: Double
    var highPriorityROIPercent: Double
    var uncertainIdentificationConfidence: Double

    // MARK: SPEC §9 — API budget

    /// Hard monthly cap for paid cloud calls (default €5).
    var monthlyBudgetEUR: Double
    /// TODO(Phase 4/5): track actual spending + response cache + request
    /// deduplication here or in a companion model; degrade to local-only
    /// when the budget is exhausted.
    var aiModeRaw: String
    var voiceEnabled: Bool

    // MARK: Marketplace preferences

    var marketplaceEbayEnabled: Bool
    var marketplaceBricklinkEnabled: Bool
    var marketplaceCardmarketEnabled: Bool

    var currencyCode: String

    // MARK: Typed accessors (raw storage is String for Codable enums)

    var aiMode: AIMode {
        get { AIMode(rawValue: aiModeRaw) ?? .hybrid }
        set { aiModeRaw = newValue.rawValue }
    }

    /// Plain-value snapshot of the SPEC §8 thresholds.
    var thresholds: OpportunityThresholds {
        get {
            OpportunityThresholds(
                ignoreBelowNetProfit: ignoreBelowNetProfit,
                lowPriorityMaxNetProfit: lowPriorityMaxNetProfit,
                highPriorityROIPercent: highPriorityROIPercent,
                uncertainIdentificationConfidence: uncertainIdentificationConfidence)
        }
        set {
            ignoreBelowNetProfit = newValue.ignoreBelowNetProfit
            lowPriorityMaxNetProfit = newValue.lowPriorityMaxNetProfit
            highPriorityROIPercent = newValue.highPriorityROIPercent
            uncertainIdentificationConfidence = newValue.uncertainIdentificationConfidence
        }
    }

    init(settingsKey: String = "default",
         createdAt: Date = Date(),
         thresholds: OpportunityThresholds = OpportunityThresholds(),
         monthlyBudgetEUR: Double = 5,
         aiMode: AIMode = .hybrid,
         voiceEnabled: Bool = true,
         marketplaceEbayEnabled: Bool = true,
         marketplaceBricklinkEnabled: Bool = false,
         marketplaceCardmarketEnabled: Bool = false,
         currencyCode: String = "EUR") {
        self.settingsKey = settingsKey
        self.createdAt = createdAt
        self.ignoreBelowNetProfit = thresholds.ignoreBelowNetProfit
        self.lowPriorityMaxNetProfit = thresholds.lowPriorityMaxNetProfit
        self.highPriorityROIPercent = thresholds.highPriorityROIPercent
        self.uncertainIdentificationConfidence = thresholds.uncertainIdentificationConfidence
        self.monthlyBudgetEUR = monthlyBudgetEUR
        self.aiModeRaw = aiMode.rawValue
        self.voiceEnabled = voiceEnabled
        self.marketplaceEbayEnabled = marketplaceEbayEnabled
        self.marketplaceBricklinkEnabled = marketplaceBricklinkEnabled
        self.marketplaceCardmarketEnabled = marketplaceCardmarketEnabled
        self.currencyCode = currencyCode
    }

    /// Returns the single settings row, creating it with SPEC §8/§9 defaults
    /// on first launch.
    static func fetchOrCreate(in context: ModelContext) -> AppSettings {
        if let existing = (try? context.fetch(FetchDescriptor<AppSettings>()))?.first {
            return existing
        }
        let fresh = AppSettings()
        context.insert(fresh)
        return fresh
    }
}
