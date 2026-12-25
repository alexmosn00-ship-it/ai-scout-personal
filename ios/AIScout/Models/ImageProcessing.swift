import CoreGraphics
import Foundation

/// One OCR-recognized text line (SPEC §3, Level 1: read labels and codes).
struct OCRTextLine: Equatable, Sendable {
    /// Recognized string (the processor trims it).
    var text: String
    /// Vision recognition confidence, 0...1.
    var confidence: Double
    /// Normalized bounding box in Vision's coordinate space
    /// (origin bottom-left, 0...1) — kept for future debug overlays.
    var boundingBox: CGRect
}

/// One barcode/QR detected in a frame (SPEC §3, Level 1).
struct DetectedBarcode: Equatable, Hashable, Sendable {
    /// Decoded payload string.
    var payload: String
    /// Raw Vision symbology identifier (e.g. `VNBarcodeSymbology.ean13.rawValue`).
    /// Stored as a plain string so the model stays Vision-free; see
    /// `LocalImageProcessor.readableBarcodeLabel(_:)` for the display form.
    var symbologyRaw: String
}

/// Everything Level 1 local filtering (SPEC §3/§4) extracts from one image.
/// Plain value type — deliberately NOT a SwiftData model: results are
/// transient; only identification/price data gets persisted later.
struct ImageProcessingResult: Equatable, Sendable {
    /// OCR lines, sorted in reading order (top-to-bottom, left-to-right).
    var textLines: [OCRTextLine]
    /// Barcodes/QR codes, duplicate (symbology, payload) pairs removed.
    var barcodes: [DetectedBarcode]
    /// Sharpness gate verdict (blurry frames skip recognition entirely).
    var quality: ImageQualityResult
    /// aHash of the frame for duplicate detection (SPEC §4).
    var perceptualHash: UInt64
    /// False when the quality gate short-circuited OCR/barcodes because the
    /// frame was too blurry — the result then carries only quality + hash.
    var didRunRecognition: Bool

    /// All recognized lines joined with newlines; each line is trimmed and
    /// empty lines are dropped, so "" means "no usable text".
    var joinedText: String {
        textLines
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
