import Foundation

/// eBay Browse API (free, needs an eBay developer "application" keyset).
///
/// Returns ACTIVE fixed-price listings only — asking prices, never
/// confirmed sales (SPEC §5). eBay's sold-price data (Marketplace Insights
/// API) is restricted to approved partners, so it is not used
/// (DECISIONS D-11).
@MainActor
final class EbayClient: MarketplaceClient {
    let name = "eBay"

    private let credentials: CredentialProviding
    private let marketplaceID: () -> String
    private let session: URLSession
    private var token: (value: String, expires: Date)?

    nonisolated static let tokenURL = URL(string: "https://api.ebay.com/identity/v1/oauth2/token")!
    nonisolated static let searchURL = URL(string: "https://api.ebay.com/buy/browse/v1/item_summary/search")!

    init(credentials: CredentialProviding,
         marketplaceID: @escaping () -> String,
         session: URLSession = .shared) {
        self.credentials = credentials
        self.marketplaceID = marketplaceID
        self.session = session
    }

    func canHandle(_ query: PriceQuery) -> Bool {
        credentials.value(for: .ebayClientID) != nil && credentials.value(for: .ebayClientSecret) != nil
    }

    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable] {
        let token = try await accessToken()
        var components = URLComponents(url: Self.searchURL, resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "limit", value: "50"),
                     URLQueryItem(name: "filter", value: "buyingOptions:{FIXED_PRICE}")]
        if let gtin = query.gtin {
            items.append(URLQueryItem(name: "gtin", value: gtin))
        } else {
            items.append(URLQueryItem(name: "q", value: query.searchText))
        }
        components.queryItems = items
        var request = URLRequest(url: components.url!, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(marketplaceID(), forHTTPHeaderField: "X-EBAY-C-MARKETPLACE-ID")

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw PriceServiceError.http(status) }
        return try Self.parseSearch(data, marketplace: name)
    }

    /// Parses `item_summary/search` (unit-tested).
    nonisolated static func parseSearch(_ data: Data, marketplace: String) throws -> [PriceComparable] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PriceServiceError.badResponse
        }
        let summaries = root["itemSummaries"] as? [[String: Any]] ?? []
        return summaries.compactMap { item in
            guard let price = item["price"] as? [String: Any],
                  let valueText = price["value"] as? String,
                  let value = Double(valueText),
                  let currency = price["currency"] as? String else { return nil }
            return PriceComparable(title: item["title"] as? String,
                                   price: value,
                                   currencyCode: currency,
                                   evidence: .activeListing,
                                   marketplace: marketplace,
                                   listingURL: item["itemWebUrl"] as? String)
        }
    }

    /// Client-credentials application token, cached until shortly before
    /// expiry.
    private func accessToken() async throws -> String {
        if let token, token.expires > Date().addingTimeInterval(60) { return token.value }
        guard let id = credentials.value(for: .ebayClientID),
              let secret = credentials.value(for: .ebayClientSecret) else {
            throw PriceServiceError.missingCredentials
        }
        var request = URLRequest(url: Self.tokenURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        let basic = Data("\(id):\(secret)".utf8).base64EncodedString()
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let scope = "https://api.ebay.com/oauth/api_scope"
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        request.httpBody = Data("grant_type=client_credentials&scope=\(scope)".utf8)

        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = root["access_token"] as? String else {
            throw PriceServiceError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let lifetime = (root["expires_in"] as? NSNumber)?.doubleValue ?? 7200
        token = (value, Date().addingTimeInterval(lifetime))
        return value
    }
}
