import Foundation
import SwiftData

/// Paid-call ledger shared by every OpenAI feature (SPEC §9): checks the
/// worst case against the monthly cap BEFORE a call and records the real
/// cost AFTER it.
@MainActor
final class BudgetLedger {
    private let context: ModelContext
    private let settings: AppSettings

    init(context: ModelContext, settings: AppSettings) {
        self.context = context
        self.settings = settings
    }

    func monthSpend() -> Double {
        let records = (try? context.fetch(FetchDescriptor<APIUsageRecord>())) ?? []
        return BudgetMath.monthToDate(records.map { (date: $0.date, cost: $0.costEUR) })
    }

    func canSpend(_ worstCase: Double) -> Bool {
        BudgetMath.canSpend(estimatedCost: worstCase, spent: monthSpend(),
                            monthlyCap: settings.monthlyBudgetEUR)
    }

    func record(service: String, cost: Double, inputTokens: Int, outputTokens: Int) {
        context.insert(APIUsageRecord(service: service, costEUR: cost,
                                      inputTokens: inputTokens, outputTokens: outputTokens))
        try? context.save()
    }
}

/// OpenAI Responses API + built-in web search as a price source
/// (DECISIONS D-33). Request building and parsing are pure (unit-tested).
///
/// What comes back is an AI estimate from web pages, never a confirmed
/// sale: `PriceEngine` labels the result `.estimatedValue`.
enum AIPriceSearch {
    static let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    /// At most this many searches per lookup (`max_tool_calls`).
    static let maxSearchCalls = 2
    /// gpt-4.1-mini bills each search's page content as a fixed block of
    /// 8,000 input tokens (OpenAI pricing page). Other models bill it as
    /// normal input tokens, which `usage` then includes.
    static let searchContentTokensPerCall = 8_000
    /// Worst case for the budget pre-check: prompt + search results that
    /// the model reads back + a 10-result JSON answer.
    static let worstCaseInputTokens = 10_000
    static let worstCaseOutputTokens = 800

    static let instructions = """
    You research second-hand resale prices in Germany for a flea-market \
    reseller. Use web search. Find prices for exactly the item described: \
    sold/completed prices (e.g. eBay sold listings, price guides) and current \
    listings (eBay.de, Kleinanzeigen, Vinted, BrickLink, …). EUR only. Skip \
    other models, bundles, parts and broken items unless the item itself is \
    described that way. Answer with ONE JSON object and nothing else: \
    {"results":[{"title":string,"price":number,"kind":"sold"|"listing",\
    "source":string,"url":string|null}],"estimate":number|null}. \
    "kind" is "sold" only for a price a sale actually happened at; asking \
    prices are "listing". At most 10 results. "estimate" is a typical used \
    price in EUR only when you found no individual prices, else null. Never \
    invent prices: if nothing is found answer {"results":[],"estimate":null}.
    """

    static func userText(for query: PriceQuery) -> String {
        var lines = ["Item: \(query.searchText)", "Category: \(query.category.rawValue)"]
        if let gtin = query.gtin { lines.append("EAN/GTIN: \(gtin)") }
        if let set = query.legoSetNumber { lines.append("LEGO set number: \(set)") }
        return lines.joined(separator: "\n")
    }

    static func requestBody(for query: PriceQuery, model: String) -> [String: Any] {
        [
            "model": model,
            "instructions": instructions,
            "input": userText(for: query),
            "tools": [[
                "type": "web_search",
                "search_context_size": "low",
                "user_location": ["type": "approximate", "country": "DE"],
            ]],
            "max_tool_calls": maxSearchCalls,
            "max_output_tokens": worstCaseOutputTokens,
        ]
    }

    struct Usage: Equatable {
        var searchCalls: Int
        var inputTokens: Int
        var outputTokens: Int
    }

    /// Billing facts of a response; nil when it carries no usage at all.
    static func usage(in data: Data) -> Usage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let output = root["output"] as? [[String: Any]] ?? []
        let calls = output.filter { ($0["type"] as? String) == "web_search_call" }.count
        let usage = root["usage"] as? [String: Any]
        let input = (usage?["input_tokens"] as? NSNumber)?.intValue ?? 0
        let outputTokens = (usage?["output_tokens"] as? NSNumber)?.intValue ?? 0
        guard input + outputTokens > 0 else { return nil }
        return Usage(searchCalls: calls, inputTokens: input, outputTokens: outputTokens)
    }

    /// EUR cost: search fees + the fixed content block + tokens.
    static func cost(_ usage: Usage, pricePerCall: Double,
                     inputPricePerMillion: Double, outputPricePerMillion: Double) -> Double {
        Double(usage.searchCalls) * pricePerCall
            + BudgetMath.cost(inputTokens: usage.inputTokens + usage.searchCalls * searchContentTokensPerCall,
                              outputTokens: usage.outputTokens,
                              inputPricePerMillion: inputPricePerMillion,
                              outputPricePerMillion: outputPricePerMillion)
    }

    static func worstCaseCost(pricePerCall: Double, inputPricePerMillion: Double,
                              outputPricePerMillion: Double) -> Double {
        cost(Usage(searchCalls: maxSearchCalls, inputTokens: worstCaseInputTokens,
                   outputTokens: worstCaseOutputTokens),
             pricePerCall: pricePerCall, inputPricePerMillion: inputPricePerMillion,
             outputPricePerMillion: outputPricePerMillion)
    }

    /// The answer text: every `output_text` part of every `message` item.
    static func outputText(in data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let output = root["output"] as? [[String: Any]] else { return nil }
        var parts: [String] = []
        for item in output where (item["type"] as? String) == "message" {
            let content: [[String: Any]] = item["content"] as? [[String: Any]] ?? []
            for part in content where (part["type"] as? String) == "output_text" {
                if let text = part["text"] as? String { parts.append(text) }
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Comparables from a Responses API answer. The JSON object may be
    /// wrapped in prose or a code fence.
    static func comparables(in data: Data) throws -> [PriceComparable] {
        guard let text = outputText(in: data),
              let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any]
        else { throw PriceServiceError.badResponse }

        var found: [PriceComparable] = []
        for item in (json["results"] as? [[String: Any]] ?? []).prefix(10) {
            guard let price = (item["price"] as? NSNumber)?.doubleValue, price > 0 else { continue }
            if let currency = item["currency"] as? String, currency.uppercased() != "EUR" { continue }
            let kind: PriceEvidenceKind = (item["kind"] as? String)?.lowercased() == "sold"
                ? .soldPrice : .activeListing
            let labels: [String?] = [item["source"] as? String, item["title"] as? String]
            let title: String = labels.compactMap { $0 }.joined(separator: ": ")
            found.append(PriceComparable(title: title.isEmpty ? nil : title, price: price,
                                         currencyCode: "EUR", evidence: kind, marketplace: "OpenAI",
                                         listingURL: item["url"] as? String))
        }
        if found.isEmpty, let estimate = (json["estimate"] as? NSNumber)?.doubleValue, estimate > 0 {
            found.append(PriceComparable(title: nil, price: estimate, currencyCode: "EUR",
                                         evidence: .estimatedValue, marketplace: "OpenAI", listingURL: nil))
        }
        return found
    }
}

/// `MarketplaceClient` wrapper: key, AI mode and budget gate, then one
/// paid Responses API call whose real cost is recorded.
@MainActor
final class AIPriceSearchClient: MarketplaceClient {
    let name = "openai"

    private let credentials: CredentialProviding
    private let settings: AppSettings
    private let ledger: BudgetLedger
    private let session: URLSession

    init(credentials: CredentialProviding, settings: AppSettings, ledger: BudgetLedger,
         session: URLSession = .shared) {
        self.credentials = credentials
        self.settings = settings
        self.ledger = ledger
        self.session = session
    }

    private var worstCase: Double {
        AIPriceSearch.worstCaseCost(pricePerCall: settings.openAIWebSearchPricePerCallEUR,
                                    inputPricePerMillion: settings.openAIInputPricePerMillion,
                                    outputPricePerMillion: settings.openAIOutputPricePerMillion)
    }

    func canHandle(_ query: PriceQuery) -> Bool {
        guard settings.aiMode == .hybrid,
              let key = credentials.value(for: .openAIKey), !key.isEmpty else { return false }
        return ledger.canSpend(worstCase)
    }

    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable] {
        guard let key = credentials.value(for: .openAIKey), !key.isEmpty else {
            throw PriceServiceError.missingCredentials
        }
        var request = URLRequest(url: AIPriceSearch.endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: AIPriceSearch.requestBody(for: query, model: settings.openAIModel))

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw PriceServiceError.http(status) }

        // Money is spent once the call succeeded — record before parsing.
        let usage = AIPriceSearch.usage(in: data)
        let cost = usage.map {
            AIPriceSearch.cost($0, pricePerCall: settings.openAIWebSearchPricePerCallEUR,
                               inputPricePerMillion: settings.openAIInputPricePerMillion,
                               outputPricePerMillion: settings.openAIOutputPricePerMillion)
        } ?? worstCase  // Unknown usage → charge the worst case, never zero.
        ledger.record(service: "openai.websearch", cost: cost,
                      inputTokens: usage?.inputTokens ?? 0, outputTokens: usage?.outputTokens ?? 0)
        return try AIPriceSearch.comparables(in: data)
    }
}
