import Foundation

/// One comparable listing/price used for an estimate (SPEC §5).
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

/// A price-lookup request built from an identification.
struct PriceQuery: Codable, Sendable, Equatable {
    var searchText: String
    var gtin: String?
    var legoSetNumber: String?
    var category: ProductCategory

    /// Cache key (marketplace-specific prefix is added by the engine).
    var cacheKey: String {
        [legoSetNumber.map { "lego:\($0)" }, gtin.map { "gtin:\($0)" },
         "q:\(searchText.lowercased())"].compactMap { $0 }.joined(separator: "|")
    }
}

/// One marketplace integration (SPEC §5). Main-actor bound: requests are
/// awaited (never block the main thread) and settings/credentials are read
/// safely.
@MainActor
protocol MarketplaceClient: AnyObject {
    var name: String { get }
    /// Whether this client can answer this query (e.g. BrickLink only for
    /// LEGO set numbers) and has credentials.
    func canHandle(_ query: PriceQuery) -> Bool
    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable]
}

enum PriceServiceError: Error, Equatable {
    case missingCredentials
    case http(Int)
    case badResponse
}

/// Aggregated price evidence for one product (SPEC §5).
struct PriceResearch: Equatable {
    /// Expected resale price (EUR).
    var expectedResalePrice: Double
    var evidenceKind: PriceEvidenceKind
    var marketplace: String
    /// Comparables actually used (after outlier trimming).
    var comparableCount: Int
    /// Interquartile range / median — 0 = all prices equal.
    var dispersion: Double
    var lowPrice: Double
    var highPrice: Double
}

/// Turns comparables into one robust estimate (pure, unit-tested).
enum PriceAggregator {
    /// Asking prices overstate what an item really sells for; an
    /// active-listings-only estimate is discounted by this factor
    /// (DECISIONS D-12) and stays marked uncertain (`activeListing`).
    static let askingToSaleFactor = 0.85

    static func aggregate(_ comparables: [PriceComparable], currency: String = "EUR") -> PriceResearch? {
        let usable = comparables.filter { $0.currencyCode == currency && $0.price > 0 }
        let sold = usable.filter { $0.evidence == .soldPrice }
        let pool = sold.isEmpty ? usable : sold
        guard !pool.isEmpty else { return nil }

        let prices = trimOutliers(pool.map(\.price).sorted())
        guard let median = median(prices), median > 0 else { return nil }
        let q1 = quantile(prices, 0.25), q3 = quantile(prices, 0.75)
        let evidence: PriceEvidenceKind
        if !sold.isEmpty {
            evidence = .soldPrice
        } else if pool.allSatisfy({ $0.evidence == .estimatedValue }) {
            evidence = .estimatedValue  // already a sale-price estimate
        } else {
            evidence = .activeListing
        }
        let expected = evidence == .activeListing ? median * askingToSaleFactor : median

        let marketplaces = Set(pool.map(\.marketplace)).sorted()
        return PriceResearch(expectedResalePrice: (expected * 100).rounded() / 100,
                             evidenceKind: evidence,
                             marketplace: marketplaces.joined(separator: ", "),
                             comparableCount: prices.count,
                             dispersion: (q3 - q1) / median,
                             lowPrice: prices.first ?? median,
                             highPrice: prices.last ?? median)
    }

    /// Tukey fences (1.5 × IQR) once there are enough points to judge.
    static func trimOutliers(_ sorted: [Double]) -> [Double] {
        guard sorted.count >= 4 else { return sorted }
        let q1 = quantile(sorted, 0.25), q3 = quantile(sorted, 0.75)
        let fence = 1.5 * (q3 - q1)
        let kept = sorted.filter { $0 >= q1 - fence && $0 <= q3 + fence }
        return kept.isEmpty ? sorted : kept
    }

    static func median(_ sorted: [Double]) -> Double? {
        sorted.isEmpty ? nil : quantile(sorted, 0.5)
    }

    /// Linear-interpolated quantile of a sorted array.
    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let position = q * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }
}
