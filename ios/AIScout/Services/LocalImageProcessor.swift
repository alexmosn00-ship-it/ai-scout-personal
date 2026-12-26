import CoreGraphics
import Foundation
import ImageIO
import UIKit
import Vision

/// Local processing failure modes beyond Vision's own errors.
enum ImageProcessingError: Error, Equatable {
    /// A UIImage without CGImage backing (e.g. CIImage-backed).
    case missingBackingImage
}

/// SPEC §3 "Local AI Engine", Level 1 local filter — fully on-device,
/// no network, no cloud AI:
/// 1. quality gate (variance of the Laplacian) — reject blurry frames,
/// 2. OCR (`VNRecognizeTextRequest`, `.accurate`, ru-RU + en-US),
/// 3. barcodes (`VNDetectBarcodesRequest`) in the SAME Vision pass,
/// 4. perceptual hash (aHash) for duplicate detection (SPEC §4).
///
/// Vision runs on the iOS Simulator too, so the Phase 3 photo-picker dev
/// hook in LiveScanningView exercises the whole path without CY03 hardware.
///
/// Concurrency: the struct is stateless and `Sendable`; every public entry
/// point is a nonisolated async function, and ALL pixel work happens on a
/// dedicated background queue, so it is safe to call from the main actor.
/// (CGImage is immutable; passing it into the queue closure is safe —
/// Swift 5 minimal checking permits it.)
struct LocalImageProcessor: Sendable {
    /// OCR languages in priority order — flea-market labels are mostly
    /// Russian with English brand/model names. "ru-RU" requires the
    /// `.accurate` recognizer (supported since iOS 16, revision 3).
    static let recognitionLanguages = ["ru-RU", "en-US"]

    /// Barcodes worth reading for product lookup (SPEC §4 Level 1).
    static let barcodeSymbologies: [VNBarcodeSymbology] = [
        .ean13, .ean8, .upce, .code128, .code39, .qr, .dataMatrix,
    ]

    /// OCR lines below this Vision confidence are dropped.
    static let minimumTextConfidence: Float = 0.5

    /// All quality/hash/Vision work runs here — never the caller's thread.
    private static let processQueue = DispatchQueue(
        label: "com.personal.aiscout.image-processing", qos: .userInitiated)

    /// The languages actually supported by this OS's Vision revision
    /// (queried once). `perform(_:)` throws when an unsupported language is
    /// set, so falling back to the supported subset keeps OCR alive even if
    /// a future OS drops one.
    private static let effectiveRecognitionLanguages: [String] = {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        let languages = recognitionLanguages.filter { supported.contains($0) }
        return languages.isEmpty ? ["en-US"] : languages
    }()

    // MARK: - Entry points

    /// Processes one frame end-to-end (SPEC §4 Level 1): quality gate →
    /// OCR + barcodes (single Vision pass) → aHash. A frame below the
    /// sharpness threshold short-circuits recognition and comes back with
    /// `didRunRecognition == false` — cheap, honest, battery-friendly.
    ///
    /// - Parameter orientation: EXIF orientation of `image`'s pixel data;
    ///   pass `.up` for raw bitmaps that are already upright.
    func process(_ image: CGImage,
                 orientation: CGImagePropertyOrientation = .up) async throws -> ImageProcessingResult {
        try await withCheckedThrowingContinuation { continuation in
            Self.processQueue.async {
                do {
                    continuation.resume(returning: try Self.run(image, orientation: orientation))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// UIImage convenience (the dev photo-picker path). Reads the EXIF
    /// orientation off the UIImage so Vision sees upright text —
    /// `UIImage.cgImage` returns the unrotated bitmap.
    func process(_ image: UIImage) async throws -> ImageProcessingResult {
        guard let cgImage = image.cgImage else {
            throw ImageProcessingError.missingBackingImage
        }
        return try await process(cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
    }

    // MARK: - Synchronous pipeline (processQueue only)

    /// The whole Level 1 pass, executed exclusively on `processQueue`.
    private static func run(_ image: CGImage,
                            orientation: CGImagePropertyOrientation) throws -> ImageProcessingResult {
        // Cheap gates first (SPEC §4: filter blurry/irrelevant images
        // BEFORE paying for recognition).
        let quality = ImageQuality.assess(image)
        let hash = PerceptualHash.hash(of: image)
        guard quality.isUsable else {
            return ImageProcessingResult(textLines: [],
                                         barcodes: [],
                                         quality: quality,
                                         perceptualHash: hash,
                                         didRunRecognition: false)
        }

        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.recognitionLanguages = effectiveRecognitionLanguages
        textRequest.usesLanguageCorrection = true

        let barcodeRequest = VNDetectBarcodesRequest()
        barcodeRequest.symbologies = barcodeSymbologies
        #if targetEnvironment(simulator)
        // The simulator often has no usable Neural Engine/GPU context for
        // Vision ("Could not create inference context"); real iPhones do.
        textRequest.usesCPUOnly = true
        barcodeRequest.usesCPUOnly = true
        #endif

        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation)
        try handler.perform([textRequest, barcodeRequest])

        return ImageProcessingResult(textLines: textLines(from: textRequest.results),
                                     barcodes: deduplicated(barcodes(from: barcodeRequest.results)),
                                     quality: quality,
                                     perceptualHash: hash,
                                     didRunRecognition: true)
    }

    // MARK: - Pure result mapping (unit-tested without Vision)

    /// Maps Vision OCR observations to value-type lines: best candidate
    /// only, confidence-gated, sorted into reading order.
    static func textLines(from observations: [VNRecognizedTextObservation]?) -> [OCRTextLine] {
        guard let observations else { return [] }
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= minimumTextConfidence else { return nil }
            return OCRTextLine(text: candidate.string,
                               confidence: Double(candidate.confidence),
                               boundingBox: observation.boundingBox)
        }
        .sorted { readingOrder($0.boundingBox, $1.boundingBox) }
    }

    /// Maps Vision barcode observations; empty payloads are dropped.
    static func barcodes(from observations: [VNBarcodeObservation]?) -> [DetectedBarcode] {
        guard let observations else { return [] }
        return observations.compactMap { observation in
            guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
            return DetectedBarcode(payload: payload,
                                   symbologyRaw: observation.symbology.rawValue)
        }
    }

    /// Drops repeated (symbology, payload) pairs — one physical code should
    /// produce one result even if Vision reports it several times.
    static func deduplicated(_ barcodes: [DetectedBarcode]) -> [DetectedBarcode] {
        var seen = Set<DetectedBarcode>()
        return barcodes.filter { seen.insert($0).inserted }
    }

    /// Strict weak ordering for display: rows higher in the image first
    /// (Vision boxes are origin-bottom-left), ties left-to-right.
    static func readingOrder(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        if lhs.minY != rhs.minY {
            return lhs.minY > rhs.minY
        }
        return lhs.minX < rhs.minX
    }

    /// Short human-readable symbology label, e.g. "EAN-13", "QR".
    /// Unknown symbologies fall back to the raw identifier.
    static func readableBarcodeLabel(_ symbologyRaw: String) -> String {
        switch symbologyRaw {
        case VNBarcodeSymbology.ean13.rawValue: return "EAN-13"
        case VNBarcodeSymbology.ean8.rawValue: return "EAN-8"
        case VNBarcodeSymbology.upce.rawValue: return "UPC-E"
        case VNBarcodeSymbology.code128.rawValue: return "Code 128"
        case VNBarcodeSymbology.code39.rawValue: return "Code 39"
        case VNBarcodeSymbology.qr.rawValue: return "QR"
        case VNBarcodeSymbology.dataMatrix.rawValue: return "Data Matrix"
        default: return symbologyRaw
        }
    }
}

/// Display convenience, kept next to the Vision mapping that powers it.
extension DetectedBarcode {
    /// Short symbology label, e.g. "EAN-13".
    var readableLabel: String { LocalImageProcessor.readableBarcodeLabel(symbologyRaw) }
}

/// Bridges UIKit's EXIF orientation to the ImageIO/Vision spelling
/// (the case names map 1:1).
private extension CGImagePropertyOrientation {
    init(_ uiOrientation: UIImage.Orientation) {
        switch uiOrientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
