import CoreGraphics
import CoreImage
import UIKit
import Vision
import XCTest
@testable import AIScout

/// Pure result formatting of the local processing pipeline: barcode
/// labels, OCR line joining, dedup, reading order, plus the two paths
/// that run WITHOUT executing Vision (blur-gate short-circuit and the
/// UIImage backing-image guard). Real Vision recognition is deliberately
/// NOT unit-tested — tiny synthetic images make it flaky; it is exercised
/// manually via the photo-picker dev hook in LiveScanningView.
final class LocalImageProcessorTests: XCTestCase {
    // MARK: Barcode labels

    func testBarcodeReadableLabels() {
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.ean13.rawValue), "EAN-13")
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.ean8.rawValue), "EAN-8")
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.upce.rawValue), "UPC-E")
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.code128.rawValue), "Code 128")
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.code39.rawValue), "Code 39")
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.qr.rawValue), "QR")
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel(VNBarcodeSymbology.dataMatrix.rawValue), "Data Matrix")
    }

    func testUnknownSymbologyFallsBackToRawIdentifier() {
        XCTAssertEqual(LocalImageProcessor.readableBarcodeLabel("SomeFutureCode"), "SomeFutureCode")
    }

    func testBarcodeReadabilityViaModelExtension() {
        let barcode = DetectedBarcode(payload: "4600123456789",
                                      symbologyRaw: VNBarcodeSymbology.ean13.rawValue)
        XCTAssertEqual(barcode.readableLabel, "EAN-13")
    }

    func testConfiguredSymbologiesCoverTheSpec() {
        // SPEC §4 Level 1: EAN-13/8, UPC-E, Code 128/39, QR, Data Matrix.
        XCTAssertEqual(LocalImageProcessor.barcodeSymbologies,
                       [.ean13, .ean8, .upce, .code128, .code39, .qr, .dataMatrix])
    }

    // MARK: OCR line joining

    private func makeResult(lines: [OCRTextLine]) -> ImageProcessingResult {
        ImageProcessingResult(textLines: lines,
                              barcodes: [],
                              quality: ImageQualityResult(sharpnessScore: 100, isUsable: true),
                              perceptualHash: 0,
                              didRunRecognition: true)
    }

    func testJoinedTextTrimsAndDropsEmptyLines() {
        let result = makeResult(lines: [
            OCRTextLine(text: "  LEGO ", confidence: 0.9, boundingBox: .zero),
            OCRTextLine(text: "", confidence: 0.9, boundingBox: .zero),
            OCRTextLine(text: "10265", confidence: 0.9, boundingBox: .zero),
            OCRTextLine(text: " \n ", confidence: 0.9, boundingBox: .zero),
        ])
        XCTAssertEqual(result.joinedText, "LEGO\n10265")
    }

    func testJoinedTextEmptyWhenNoLines() {
        XCTAssertEqual(makeResult(lines: []).joinedText, "")
    }

    // MARK: Reading order

    func testReadingOrderTopRowFirstThenLeftToRight() {
        // Vision boxes are origin-bottom-left: minY 0.9 is the TOP row.
        let topRight = CGRect(x: 0.5, y: 0.9, width: 0.1, height: 0.05)
        let topLeft = CGRect(x: 0.0, y: 0.9, width: 0.1, height: 0.05)
        let bottom = CGRect(x: 0.0, y: 0.1, width: 0.1, height: 0.05)

        XCTAssertTrue(LocalImageProcessor.readingOrder(topRight, bottom))
        XCTAssertFalse(LocalImageProcessor.readingOrder(bottom, topRight))
        // Same row → left first.
        XCTAssertTrue(LocalImageProcessor.readingOrder(topLeft, topRight))
        XCTAssertFalse(LocalImageProcessor.readingOrder(topRight, topLeft))
        // Strict ordering: identical boxes never compare true.
        XCTAssertFalse(LocalImageProcessor.readingOrder(topLeft, topLeft))
    }

    // MARK: Barcode dedup

    func testDuplicateBarcodesAreCollapsed() {
        let ean = DetectedBarcode(payload: "4600123456789",
                                 symbologyRaw: VNBarcodeSymbology.ean13.rawValue)
        let sameEan = DetectedBarcode(payload: "4600123456789",
                                      symbologyRaw: VNBarcodeSymbology.ean13.rawValue)
        let qr = DetectedBarcode(payload: "https://example.com",
                                 symbologyRaw: VNBarcodeSymbology.qr.rawValue)
        // Same payload in a different symbology is a different code — kept.
        let eanPayloadAsQR = DetectedBarcode(payload: "4600123456789",
                                             symbologyRaw: VNBarcodeSymbology.qr.rawValue)

        XCTAssertEqual(LocalImageProcessor.deduplicated([ean, qr, sameEan, eanPayloadAsQR]),
                       [ean, qr, eanPayloadAsQR])
    }

    // MARK: Paths that never reach Vision

    func testProcessSkipsRecognitionForBlurryImage() async throws {
        // A uniform frame scores 0 sharpness → the Level 1 gate short-circuits
        // BEFORE any Vision request runs, so this stays deterministic.
        let result = try await LocalImageProcessor().process(
            SyntheticImage.solidGray(size: 64, value: 128))
        XCTAssertFalse(result.didRunRecognition)
        XCTAssertFalse(result.quality.isUsable)
        XCTAssertEqual(result.quality.sharpnessScore, 0, accuracy: 0.0001)
        XCTAssertTrue(result.textLines.isEmpty)
        XCTAssertTrue(result.barcodes.isEmpty)
        // The hash is still computed — duplicate detection wants it even
        // for rejected frames.
        XCTAssertEqual(result.perceptualHash, 0)
    }

    func testProcessRejectsImageWithoutBackingCGImage() async {
        // CIImage-backed UIImage has no cgImage → typed error, no Vision run.
        let uiImage = UIImage(ciImage: CIImage(color: CIColor.gray))
        do {
            _ = try await LocalImageProcessor().process(uiImage)
            XCTFail("Expected ImageProcessingError.missingBackingImage")
        } catch {
            XCTAssertEqual(error as? ImageProcessingError, .missingBackingImage)
        }
    }
}
