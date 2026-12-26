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

/// Where resale prices come from (DECISIONS D-33).
enum PriceSourceMode: String, Codable, CaseIterable {
    /// Free marketplace APIs only (eBay, BrickLink).
    case marketplacesOnly
    /// OpenAI web search only — paid, an AI estimate, never a confirmed sale.
    case openAIOnly
    /// OpenAI identifies the item first, then eBay/BrickLink price it for
    /// free; OpenAI web search only when they have no keys or no results.
    case combined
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

    /// Hard monthly cap for paid cloud calls (default €5). Spending is
    /// tracked in `APIUsageRecord`; paid calls stop when it is reached.
    var monthlyBudgetEUR: Double
    var aiModeRaw: String
    var voiceEnabled: Bool

    // MARK: Marketplace preferences

    var marketplaceEbayEnabled: Bool
    var marketplaceBricklinkEnabled: Bool
    var marketplaceCardmarketEnabled: Bool

    var currencyCode: String

    // MARK: Added in Phases 3–7 (declaration defaults = lightweight
    // SwiftData migration for existing installs)

    /// `CaptureMode` raw value (DECISIONS D-04).
    var captureModeRaw: String = CaptureMode.liveStream.rawValue
    /// Push-to-talk voice commands (SPEC §7).
    var voiceCommandsEnabled: Bool = true
    /// eBay site for searches (DECISIONS D-11), e.g. "EBAY_DE".
    var ebayMarketplaceID: String = "EBAY_DE"
    /// Selling costs per marketplace (SPEC §6, DECISIONS D-14).
    // Owner sells on eBay.de as a private person: no final-value fee and
    // no per-order fee (DECISIONS D-14). Business sellers: ~11 % + 0.35.
    var ebayFeePercent: Double = 0
    var ebayFixedFee: Double = 0
    var brickLinkFeePercent: Double = 6
    var cardmarketFeePercent: Double = 5
    var shippingCostEUR: Double = 4.5
    var otherCostsEUR: Double = 0
    /// OpenAI model + its prices in EUR per 1M tokens (DECISIONS D-10).
    var openAIModel: String = "gpt-4.1-mini"
    var openAIInputPricePerMillion: Double = 0.40
    var openAIOutputPricePerMillion: Double = 1.60
    /// Cloud re-check for locally confident items worth at least this
    /// (SPEC §4 "particularly valuable", DECISIONS D-15).
    var cloudCheckValueThresholdEUR: Double = 100
    /// `PriceSourceMode` raw value (DECISIONS D-33).
    var priceSourceModeRaw: String = PriceSourceMode.combined.rawValue
    /// OpenAI web-search tool fee per search call, EUR (≈ $10 / 1,000).
    var openAIWebSearchPricePerCallEUR: Double = 0.01

    // MARK: Typed accessors (raw storage is String for Codable enums)

    var captureMode: CaptureMode {
        get { CaptureMode(rawValue: captureModeRaw) ?? .liveStream }
        set { captureModeRaw = newValue.rawValue }
    }

    var priceSourceMode: PriceSourceMode {
        get { PriceSourceMode(rawValue: priceSourceModeRaw) ?? .combined }
        set { priceSourceModeRaw = newValue.rawValue }
    }

    /// Selling costs for the marketplace an estimate came from.
    func costModel(for marketplace: String) -> CostModel {
        let lower = marketplace.lowercased()
        if lower.contains("bricklink") {
            return CostModel(feePercent: brickLinkFeePercent, fixedFee: 0,
                             shipping: shippingCostEUR, other: otherCostsEUR)
        }
        if lower.contains("cardmarket") {
            return CostModel(feePercent: cardmarketFeePercent, fixedFee: 0,
                             shipping: shippingCostEUR, other: otherCostsEUR)
        }
        return CostModel(feePercent: ebayFeePercent, fixedFee: ebayFixedFee,
                         shipping: shippingCostEUR, other: otherCostsEUR)
    }

    /// Whether a marketplace (by client name) is switched on.
    func isMarketplaceEnabled(_ name: String) -> Bool {
        switch name.lowercased() {
        case "ebay": return marketplaceEbayEnabled
        case "bricklink": return marketplaceBricklinkEnabled
        case "cardmarket": return marketplaceCardmarketEnabled
        default: return false
        }
    }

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
         marketplaceBricklinkEnabled: Bool = true,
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
