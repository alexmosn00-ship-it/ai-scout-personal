import Foundation
import SwiftData

/// One paid cloud call (SPEC §9 "API usage tracking"). Free marketplace
/// APIs are not recorded here — only calls that cost money.
@Model
final class APIUsageRecord {
    var id: UUID
    var date: Date
    /// e.g. "openai".
    var service: String
    /// Cost in EUR (computed from the returned token usage).
    var costEUR: Double
    var inputTokens: Int
    var outputTokens: Int

    init(id: UUID = UUID(),
         date: Date = Date(),
         service: String,
         costEUR: Double,
         inputTokens: Int = 0,
         outputTokens: Int = 0) {
        self.id = id
        self.date = date
        self.service = service
        self.costEUR = costEUR
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
}

/// Cached marketplace response (SPEC §9 "response caching"), keyed by
/// marketplace + query. Comparables are stored as JSON.
@Model
final class PriceCacheEntry {
    var key: String
    var fetchedAt: Date
    var comparablesJSON: Data

    init(key: String, fetchedAt: Date = Date(), comparablesJSON: Data) {
        self.key = key
        self.fetchedAt = fetchedAt
        self.comparablesJSON = comparablesJSON
    }
}

/// SPEC §9 budget arithmetic — pure, testable.
enum BudgetMath {
    /// Spend within the calendar month containing `now`.
    static func monthToDate(_ records: [(date: Date, cost: Double)],
                            now: Date = Date(),
                            calendar: Calendar = .current) -> Double {
        records
            .filter { calendar.isDate($0.date, equalTo: now, toGranularity: .month) }
            .reduce(0) { $0 + $1.cost }
    }

    /// A paid call is allowed only if its worst-case cost still fits.
    static func canSpend(estimatedCost: Double, spent: Double, monthlyCap: Double) -> Bool {
        estimatedCost >= 0 && spent + estimatedCost <= monthlyCap
    }

    /// EUR cost from token counts and per-million-token prices.
    static func cost(inputTokens: Int, outputTokens: Int,
                     inputPricePerMillion: Double, outputPricePerMillion: Double) -> Double {
        Double(inputTokens) / 1_000_000 * inputPricePerMillion
            + Double(outputTokens) / 1_000_000 * outputPricePerMillion
    }
}
