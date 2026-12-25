import Foundation
import ImageIO
import UniformTypeIdentifiers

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
    /// The cached photo could not be decoded/downscaled; nothing was sent.
    case badImage
}

/// SPEC §4 Level 3: optional OpenAI vision check, used only when local
/// confidence is insufficient (or the item may be valuable) and the
/// monthly budget allows it. The caller (`OpportunityPipeline`) enforces
/// the budget BEFORE calling and records the real cost AFTER.
///
/// The model must answer with one JSON object (DECISIONS D-10).
///
/// Image cost: `gpt-4.1-mini` bills images by 32 px patches × 1.62, and
/// `detail: low` does NOT reduce that. A full-size glasses photo would cost
/// ~5,000 input tokens, so the photo is downscaled to at most
/// `maxImageDimension` px first (≤ 24 × 24 patches ≈ 934 tokens). Text on
/// the item still arrives in full through the on-device OCR hint.
struct CloudVerifier {
    var apiKey: String
    var model: String
    var session: URLSession = .shared

    static let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!

    /// Longest side of the image sent to the cloud.
    static let maxImageDimension = 768

    /// Upper bound used for the pre-call budget check: image ≤ 934 tokens
    /// (768 × 768) + system prompt + hints with ≤ 800 chars of OCR text.
    static let worstCaseInputTokens = 2_000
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
        // Never send the full-size photo: it would break the budget's worst case.
        guard let image = Self.downscaledJPEG(jpeg) else { throw CloudVerifierError.badImage }

        let body: [String: Any] = [
            "model": model,
            "response_format": ["type": "json_object"],
            "max_tokens": Self.worstCaseOutputTokens,
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": [
                    ["type": "text", "text": hints],
                    ["type": "image_url", "image_url": [
                        "url": "data:image/jpeg;base64,\(image.base64EncodedString())",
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

    /// Re-encodes `jpeg` with its longest side at most `maxDimension` px
    /// (EXIF orientation applied). Returns the input unchanged if it is
    /// already small enough, nil if it cannot be decoded.
    static func downscaledJPEG(_ jpeg: Data, maxDimension: Int = maxImageDimension,
                               quality: Double = 0.8) -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        if max(width, height) <= maxDimension && orientation == 1 { return jpeg }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData,
                                                          UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, thumb,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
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
