import Foundation

/// Outcome of one paid verification call.
struct CloudVerification: Equatable {
    var draft: IdentificationDraft
    var inputTokens: Int
    var outputTokens: Int
}

enum CloudVerifierError: Error, Equatable {
    case missingKey
    case http(Int)
    case badResponse
}

/// SPEC §4 Level 3: optional OpenAI vision check, used only when local
/// confidence is insufficient (or the item may be valuable) and the
/// monthly budget allows it. The caller (`OpportunityPipeline`) enforces
/// the budget BEFORE calling and records the real cost AFTER.
///
/// The image is sent at `detail: low` (fixed small token cost) and the
/// model must answer with one JSON object (DECISIONS D-10).
struct CloudVerifier {
    var apiKey: String
    var model: String
    var session: URLSession = .shared

    static let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!

    /// Upper bound used for the pre-call budget check (low-detail image ≈
    /// 85 tokens + prompt + OCR text, short JSON answer).
    static let worstCaseInputTokens = 1_500
    static let worstCaseOutputTokens = 400

    static let systemPrompt = """
    You identify second-hand items photographed at flea markets for resale \
    price research. Answer with ONE JSON object and nothing else, keys: \
    "category" (one of: lego, tradingCards, videoGames, toys, cameras, watches, \
    audio, electronics, instruments, porcelain, jewelry, books, tools, fashion, other), \
    "brand", "product_name", "model", "sku" (set number/part number if visible), \
    "approximate_age" (e.g. "1990s"), "condition" (short, in Russian), \
    "completeness" (short, in Russian), "confidence" (0..1, how sure you are of \
    brand+model), "search_query" (best marketplace search text, original language). \
    Use null for unknown values. Never guess a model number you cannot see or infer.
    """

    func verify(jpeg: Data, ocrText: String?, barcodes: [String],
                local: IdentificationDraft) async throws -> CloudVerification {
        guard !apiKey.isEmpty else { throw CloudVerifierError.missingKey }
        var hints = "Local guess: brand=\(local.brand ?? "null"), model=\(local.model ?? "null"), category=\(local.category.rawValue)."
        if let ocrText, !ocrText.isEmpty { hints += "\nOCR text:\n\(ocrText.prefix(800))" }
        if !barcodes.isEmpty { hints += "\nBarcodes: \(barcodes.joined(separator: ", "))" }

        let body: [String: Any] = [
            "model": model,
            "response_format": ["type": "json_object"],
            "max_tokens": Self.worstCaseOutputTokens,
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": [
                    ["type": "text", "text": hints],
                    ["type": "image_url", "image_url": [
                        "url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())",
                        "detail": "low",
                    ]],
                ]],
            ],
        ]
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw CloudVerifierError.http(status) }
        return try Self.parse(data, local: local)
    }

    /// Parses a chat-completions response (unit-tested).
    static func parse(_ data: Data, local: IdentificationDraft) throws -> CloudVerification {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              let json = try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any]
        else { throw CloudVerifierError.badResponse }

        func text(_ key: String) -> String? {
            guard let value = json[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.lowercased() == "null" ? nil : trimmed
        }

        var draft = local
        draft.engine = .cloud
        draft.category = text("category").flatMap(ProductCategory.init(rawValue:)) ?? local.category
        draft.brand = text("brand") ?? local.brand
        draft.productName = text("product_name") ?? local.productName
        draft.model = text("model") ?? local.model
        draft.sku = text("sku") ?? local.sku
        draft.approximateAge = text("approximate_age")
        draft.condition = text("condition")
        draft.completeness = text("completeness")
        draft.searchQuery = text("search_query") ?? local.searchQuery
        if let confidence = (json["confidence"] as? NSNumber)?.doubleValue {
            draft.confidence = min(1, max(0, confidence))
        }

        let usage = root["usage"] as? [String: Any]
        return CloudVerification(draft: draft,
                                 inputTokens: (usage?["prompt_tokens"] as? NSNumber)?.intValue ?? 0,
                                 outputTokens: (usage?["completion_tokens"] as? NSNumber)?.intValue ?? 0)
    }
}
