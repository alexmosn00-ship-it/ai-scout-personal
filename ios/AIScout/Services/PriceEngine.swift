import Foundation
import Network
import SwiftData

/// Tracks whether the phone can reach the internet right now (used to
/// defer marketplace/cloud calls — research §5 "deferred, batched" layer).
@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var isOnline = true
    /// True when the only usable path is expensive (cellular).
    @Published private(set) var isExpensive = false

    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.isOnline = path.status == .satisfied
                self?.isExpensive = path.isExpensive
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.personal.aiscout.network"))
    }

    deinit {
        monitor.cancel()
    }
}

enum PriceEngineError: Error, Equatable {
    /// No network: the observation stays pending and is retried later.
    case offline
    /// Nothing to search for (no brand/model/barcode/set number).
    case notSearchable
    /// No enabled marketplace has credentials for this query.
    case noMarketplace
    /// Marketplaces answered but returned no usable prices.
    case noComparables
}

/// SPEC §5 price research: query → cache → marketplaces → aggregate.
///
/// Cache first (7 days, SPEC §9 "response caching"); identical queries are
/// never sent twice in that window ("request deduplication"). Marketplace
/// APIs used here are free, so they do not touch the € budget.
@MainActor
final class PriceEngine {
    static let cacheLifetime: TimeInterval = 7 * 24 * 3600

    private let context: ModelContext
    private let clients: [MarketplaceClient]
    private let isEnabled: (String) -> Bool
    private let isOnline: () -> Bool

    init(context: ModelContext,
         clients: [MarketplaceClient],
         isEnabled: @escaping (String) -> Bool,
         isOnline: @escaping () -> Bool) {
        self.context = context
        self.clients = clients
        self.isEnabled = isEnabled
        self.isOnline = isOnline
    }

    /// Builds the marketplace query for an identification, or nil when
    /// there is nothing specific enough to search.
    nonisolated static func query(for draft: IdentificationDraft) -> PriceQuery? {
        let text = draft.searchQuery
            ?? [draft.brand, draft.productName, draft.model].compactMap { $0 }.joined(separator: " ")
        let lego = draft.category == .lego ? draft.sku : nil
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty || draft.gtin != nil || lego != nil else {
            return nil
        }
        return PriceQuery(searchText: text, gtin: draft.gtin, legoSetNumber: lego, category: draft.category)
    }

    func research(_ query: PriceQuery) async throws -> PriceResearch {
        let candidates = clients.filter { isEnabled($0.name) && $0.canHandle(query) }
        guard !candidates.isEmpty else { throw PriceEngineError.noMarketplace }

        var comparables: [PriceComparable] = []
        var needsNetwork = false
        for client in candidates {
            let key = "\(client.name)|\(query.cacheKey)"
            if let cached = cachedComparables(key) {
                comparables += cached
                continue
            }
            guard isOnline() else {
                needsNetwork = true
                continue
            }
            do {
                let fresh = try await client.fetchComparables(for: query)
                store(fresh, key: key)
                comparables += fresh
            } catch let error as URLError where Self.isConnectivity(error) {
                // E.g. joined to the glasses' Wi-Fi (no internet): defer.
                needsNetwork = true
            } catch {
                // One marketplace failing must not hide the others.
                continue
            }
        }
        if let research = PriceAggregator.aggregate(comparables) { return research }
        throw needsNetwork ? PriceEngineError.offline : PriceEngineError.noComparables
    }

    /// Errors that mean "no usable internet right now" (retry later)
    /// rather than "this marketplace said no".
    nonisolated static func isConnectivity(_ error: URLError) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
         .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed]
            .contains(error.code)
    }

    // MARK: - Cache

    private func cachedComparables(_ key: String) -> [PriceComparable]? {
        var descriptor = FetchDescriptor<PriceCacheEntry>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        guard let entry = try? context.fetch(descriptor).first,
              Date().timeIntervalSince(entry.fetchedAt) < Self.cacheLifetime else { return nil }
        return try? JSONDecoder().decode([PriceComparable].self, from: entry.comparablesJSON)
    }

    private func store(_ comparables: [PriceComparable], key: String) {
        guard let data = try? JSONEncoder().encode(comparables) else { return }
        let descriptor = FetchDescriptor<PriceCacheEntry>(predicate: #Predicate { $0.key == key })
        for old in (try? context.fetch(descriptor)) ?? [] { context.delete(old) }
        context.insert(PriceCacheEntry(key: key, comparablesJSON: data))
        try? context.save()
    }
}
