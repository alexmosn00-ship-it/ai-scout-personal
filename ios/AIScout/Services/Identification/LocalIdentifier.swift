import CoreGraphics
import Foundation
import Vision

/// One image-classification label from Vision's built-in on-device model.
struct ClassificationLabel: Equatable, Sendable {
    var identifier: String
    var confidence: Double
}

/// Identification result before it is persisted (SPEC §4 Level 2).
struct IdentificationDraft: Equatable, Sendable {
    var category: ProductCategory = .other
    var brand: String?
    var productName: String?
    var model: String?
    var sku: String?
    var gtin: String?
    var approximateAge: String?
    var condition: String?
    var completeness: String?
    /// 0…1.
    var confidence: Double = 0
    var engine: IdentificationEngine = .localVision
    /// Text for marketplace searches.
    var searchQuery: String?
    /// Purchase price read from a price tag, if any.
    var priceTag: Double?

    var hasSearchableIdentity: Bool {
        gtin != nil || sku != nil || (searchQuery?.isEmpty == false)
    }
}

/// Local (on-device, free) product identification: OCR/barcode rules
/// (`TextAnalyzer`) + Vision's built-in image classifier
/// (`VNClassifyImageRequest`, a Core ML model shipped with iOS — no model
/// download, DECISIONS D-08).
struct LocalIdentifier: Sendable {
    /// Classifier labels below this are ignored.
    static let minimumLabelConfidence = 0.15

    // MARK: Confidence ladder (DECISIONS D-09)

    static let confidenceGTIN = 0.85
    static let confidenceLegoSet = 0.85
    static let confidenceBrandAndModel = 0.75
    static let confidenceBrandOnly = 0.45
    static let maxConfidenceImageOnly = 0.35

    private static let queue = DispatchQueue(label: "com.personal.aiscout.classify", qos: .utility)

    /// Classifies the image off the main thread.
    func classify(_ image: CGImage) async -> [ClassificationLabel] {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let request = VNClassifyImageRequest()
                #if targetEnvironment(simulator)
                request.usesCPUOnly = true  // see LocalImageProcessor.run
                #endif
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    let labels = (request.results ?? [])
                        .filter { Double($0.confidence) >= Self.minimumLabelConfidence }
                        .prefix(5)
                        .map { ClassificationLabel(identifier: $0.identifier,
                                                   confidence: Double($0.confidence)) }
                    continuation.resume(returning: Array(labels))
                } catch {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    /// Pure combination step (unit-tested).
    static func identify(text: String,
                         barcodes: [String],
                         labels: [ClassificationLabel]) -> IdentificationDraft {
        let analysis = TextAnalyzer.analyze(text: text, barcodes: barcodes)
        var draft = IdentificationDraft()
        draft.priceTag = analysis.priceTag
        draft.brand = analysis.brand
        draft.gtin = analysis.gtin
        draft.model = analysis.modelCodes.first
        draft.productName = analysis.headline.map { String($0.prefix(60)) }

        let imageCategory = labels.lazy.compactMap { category(forLabel: $0.identifier) }.first
        draft.category = analysis.brandCategory ?? analysis.keywordCategory ?? imageCategory ?? .other

        if let set = analysis.legoSetNumber {
            draft.category = .lego
            draft.sku = set
            draft.model = set
            draft.confidence = confidenceLegoSet
            draft.searchQuery = "LEGO \(set)"
        } else if let gtin = analysis.gtin {
            draft.confidence = confidenceGTIN
            draft.searchQuery = [analysis.brand, analysis.modelCodes.first]
                .compactMap { $0 }.joined(separator: " ")
            if draft.searchQuery?.isEmpty == true { draft.searchQuery = nil }
            draft.sku = gtin
        } else if let brand = analysis.brand, let model = analysis.modelCodes.first {
            draft.confidence = confidenceBrandAndModel
            draft.searchQuery = "\(brand) \(model)"
        } else if let brand = analysis.brand {
            draft.confidence = confidenceBrandOnly
            // The headline usually already names the brand ("Rosenthal
            // Studio-Linie"); prefix the brand only when it does not.
            if let headline = analysis.headline.map({ String($0.prefix(50)) }) {
                draft.searchQuery = containsBrand(headline, brand) ? headline : "\(brand) \(headline)"
            } else {
                draft.searchQuery = brand
            }
        } else {
            let best = labels.first?.confidence ?? 0
            draft.confidence = min(maxConfidenceImageOnly, best * 0.5)
            draft.searchQuery = nil
        }
        draft.engine = labels.isEmpty || analysis.brand != nil || analysis.gtin != nil
            ? .localVision : .localCoreML
        return draft
    }

    private static func containsBrand(_ text: String, _ brand: String) -> Bool {
        text.lowercased().contains(brand.lowercased())
    }

    /// Maps Vision taxonomy identifiers (English words, e.g. "camera",
    /// "wristwatch", "teddy_bear") to app categories by keyword.
    static func category(forLabel identifier: String) -> ProductCategory? {
        let id = identifier.lowercased()
        let table: [(String, ProductCategory)] = [
            ("lego", .lego), ("camera", .cameras), ("lens", .cameras), ("binocular", .cameras),
            ("watch", .watches), ("clock", .watches),
            ("turntable", .audio), ("speaker", .audio), ("headphone", .audio), ("radio", .audio),
            ("record", .audio), ("cassette", .audio), ("stereo", .audio),
            ("game", .videoGames), ("joystick", .videoGames), ("controller", .videoGames),
            ("toy", .toys), ("doll", .toys), ("teddy", .toys), ("figurine", .toys), ("model_car", .toys),
            ("card", .tradingCards),
            ("computer", .electronics), ("laptop", .electronics), ("phone", .electronics),
            ("calculator", .electronics), ("television", .electronics), ("electronic", .electronics),
            ("guitar", .instruments), ("piano", .instruments), ("violin", .instruments),
            ("drum", .instruments), ("instrument", .instruments), ("accordion", .instruments),
            ("vase", .porcelain), ("porcelain", .porcelain), ("ceramic", .porcelain),
            ("teapot", .porcelain), ("cup", .porcelain), ("plate", .porcelain),
            ("jewelry", .jewelry), ("ring", .jewelry), ("necklace", .jewelry), ("bracelet", .jewelry),
            ("book", .books), ("tool", .tools), ("drill", .tools), ("saw", .tools),
            ("handbag", .fashion), ("bag", .fashion), ("shoe", .fashion), ("sunglasses", .fashion),
        ]
        return table.first { id.contains($0.0) }?.1
    }
}
