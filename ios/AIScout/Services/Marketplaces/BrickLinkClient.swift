import CryptoKit
import Foundation

/// BrickLink price guide (free; needs the four OAuth 1.0 values from
/// bricklink.com → "API" registration). Uses the SOLD price guide for used
/// sets, i.e. real transactions — confirmed evidence (SPEC §5).
@MainActor
final class BrickLinkClient: MarketplaceClient {
    let name = "BrickLink"

    private let credentials: CredentialProviding
    private let session: URLSession

    init(credentials: CredentialProviding, session: URLSession = .shared) {
        self.credentials = credentials
        self.session = session
    }

    func canHandle(_ query: PriceQuery) -> Bool {
        query.legoSetNumber != nil
            && CredentialKey.brickLinkKeys.allSatisfy { credentials.value(for: $0) != nil }
    }

    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable] {
        guard let set = query.legoSetNumber else { return [] }
        guard let consumerKey = credentials.value(for: .brickLinkConsumerKey),
              let consumerSecret = credentials.value(for: .brickLinkConsumerSecret),
              let token = credentials.value(for: .brickLinkToken),
              let tokenSecret = credentials.value(for: .brickLinkTokenSecret) else {
            throw PriceServiceError.missingCredentials
        }
        let itemNumber = set.contains("-") ? set : "\(set)-1"
        let base = "https://api.bricklink.com/api/store/v1/items/SET/\(itemNumber)/price"
        let parameters = ["guide_type": "sold", "new_or_used": "U", "currency_code": "EUR"]

        var components = URLComponents(string: base)!
        components.queryItems = parameters.sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!, timeoutInterval: 15)
        request.setValue(OAuth1.authorizationHeader(method: "GET", url: base, query: parameters,
                                                    consumerKey: consumerKey, consumerSecret: consumerSecret,
                                                    token: token, tokenSecret: tokenSecret),
                         forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw PriceServiceError.http(status) }
        return try Self.parsePriceGuide(data, marketplace: name, setNumber: itemNumber)
    }

    /// Parses the price-guide reply: each `price_detail` entry is one sold
    /// lot (unit-tested).
    nonisolated static func parsePriceGuide(_ data: Data, marketplace: String, setNumber: String) throws -> [PriceComparable] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["meta"] as? [String: Any],
              (meta["code"] as? NSNumber)?.intValue == 200,
              let payload = root["data"] as? [String: Any] else {
            throw PriceServiceError.badResponse
        }
        let currency = payload["currency_code"] as? String ?? "EUR"
        let details = payload["price_detail"] as? [[String: Any]] ?? []
        let url = "https://www.bricklink.com/v2/catalog/catalogitem.page?S=\(setNumber)"
        let lots = details.compactMap { lot -> PriceComparable? in
            guard let text = lot["unit_price"] as? String, let price = Double(text) else { return nil }
            return PriceComparable(title: "LEGO \(setNumber)", price: price, currencyCode: currency,
                                   evidence: .soldPrice, marketplace: marketplace, listingURL: url)
        }
        if !lots.isEmpty { return lots }
        // No lot detail: fall back to the guide's average as one data point.
        if let text = payload["qty_avg_price"] as? String ?? payload["avg_price"] as? String,
           let average = Double(text), average > 0 {
            return [PriceComparable(title: "LEGO \(setNumber)", price: average, currencyCode: currency,
                                    evidence: .soldPrice, marketplace: marketplace, listingURL: url)]
        }
        return []
    }
}

extension CredentialKey {
    static let brickLinkKeys: [CredentialKey] = [
        .brickLinkConsumerKey, .brickLinkConsumerSecret, .brickLinkToken, .brickLinkTokenSecret,
    ]
}

/// OAuth 1.0a HMAC-SHA1 request signing (RFC 5849), as BrickLink requires.
enum OAuth1 {
    static func authorizationHeader(method: String, url: String, query: [String: String],
                                    consumerKey: String, consumerSecret: String,
                                    token: String, tokenSecret: String,
                                    timestamp: String = String(Int(Date().timeIntervalSince1970)),
                                    nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")) -> String {
        var oauth = [
            "oauth_consumer_key": consumerKey,
            "oauth_token": token,
            "oauth_signature_method": "HMAC-SHA1",
            "oauth_timestamp": timestamp,
            "oauth_nonce": nonce,
            "oauth_version": "1.0",
        ]
        oauth["oauth_signature"] = signature(method: method, url: url,
                                             parameters: query.merging(oauth) { first, _ in first },
                                             consumerSecret: consumerSecret, tokenSecret: tokenSecret)
        // Explicit types and steps keep the type checker fast (Xcode timed out here).
        let sortedKeys: [String] = oauth.keys.sorted()
        let fields: String = sortedKeys
            .map { (key: String) -> String in "\(key)=\"\(encode(oauth[key] ?? ""))\"" }
            .joined(separator: ", ")
        return "OAuth realm=\"\", \(fields)"
    }

    static func signature(method: String, url: String, parameters: [String: String],
                          consumerSecret: String, tokenSecret: String) -> String {
        // Split into typed steps: the one-chain version made Xcode's type
        // checker give up ("unable to type-check in reasonable time").
        let pairs: [(key: String, value: String)] = parameters.map { (entry: (key: String, value: String)) in
            (key: encode(entry.key), value: encode(entry.value))
        }
        let sortedPairs: [(key: String, value: String)] = pairs.sorted { (a, b) -> Bool in
            a.key == b.key ? a.value < b.value : a.key < b.key
        }
        let normalized: String = sortedPairs
            .map { (pair: (key: String, value: String)) -> String in pair.key + "=" + pair.value }
            .joined(separator: "&")
        let base = [method.uppercased(), encode(url), encode(normalized)].joined(separator: "&")
        let key = SymmetricKey(data: Data("\(encode(consumerSecret))&\(encode(tokenSecret))".utf8))
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(base.utf8), using: key)
        return Data(mac).base64EncodedString()
    }

    /// RFC 3986 percent-encoding (unreserved characters only).
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        // `.alphanumerics` includes non-ASCII letters; restrict to ASCII.
        var result = ""
        for scalar in value.unicodeScalars {
            if scalar.isASCII && allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 { result += String(format: "%%%02X", byte) }
            }
        }
        return result
    }
}
