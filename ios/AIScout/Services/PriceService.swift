import Foundation

/// One comparable listing/price used for an estimate (Phase 5 seam).
struct PriceComparable: Codable, Sendable, Equatable {
    var title: String?
    var price: Double
    var currencyCode: String
    /// SPEC §5: evidence kind travels with every price so asking prices are
    /// never mistaken for confirmed sales.
    var evidence: PriceEvidenceKind
    var marketplace: String
    var listingURL: String?
}

/// A price-lookup request (Phase 5 seam).
struct PriceQuery: Codable, Sendable, Equatable {
    var searchText: String
    var marketplace: String
}

/// Price research seam: eBay / BrickLink / Cardmarket and other public
/// marketplace APIs (Phase 5). Implementations MUST respect the SPEC §9
/// monthly budget (dedup + cache + local-only fallback) and the SPEC §5
/// evidence rules.
protocol PriceEstimating: AnyObject {
    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable]
}

enum PriceServiceError: Error {
    case notImplemented
}

/// Phase 2 stub — no marketplace access yet.
final class PriceService: PriceEstimating {
    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable] {
        // TODO(Phase 5): eBay Browse API, BrickLink, Cardmarket; response
        // caching and the monthly spend cap live here.
        throw PriceServiceError.notImplemented
    }
}
