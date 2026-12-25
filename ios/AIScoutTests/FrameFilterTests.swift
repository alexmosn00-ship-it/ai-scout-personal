import CoreGraphics
import XCTest
@testable import AIScout

/// Level 1 keep/reject rules (`FrameFilter`) and the recent-hash window
/// (`DuplicateFilter`) — pure logic, no Vision.
final class FrameFilterTests: XCTestCase {
    private func result(text: String = "",
                        barcodes: [DetectedBarcode] = [],
                        recognized: Bool = true) -> ImageProcessingResult {
        let lines = text.isEmpty
            ? []
            : [OCRTextLine(text: text, confidence: 0.9, boundingBox: .zero)]
        return ImageProcessingResult(textLines: lines,
                                     barcodes: barcodes,
                                     quality: ImageQualityResult(sharpnessScore: recognized ? 100 : 1,
                                                                 isUsable: recognized),
                                     perceptualHash: 0,
                                     didRunRecognition: recognized)
    }

    // MARK: FrameFilter

    func testBlurryIsRejectedForEverySource() {
        for source in CaptureSource.allCases {
            XCTAssertEqual(FrameFilter.decide(result: result(recognized: false),
                                              source: source, isDuplicate: false),
                           .rejectedBlurry, "\(source)")
        }
    }

    func testAutomaticFrameWithTextIsKept() {
        XCTAssertEqual(FrameFilter.decide(result: result(text: "Nintendo"),
                                          source: .rtspFrame, isDuplicate: false),
                       .keep)
    }

    func testAutomaticFrameWithOnlyBarcodeIsKept() {
        let code = DetectedBarcode(payload: "4006381333931", symbologyRaw: "ean13")
        XCTAssertEqual(FrameFilter.decide(result: result(barcodes: [code]),
                                          source: .bleAIPhoto, isDuplicate: false),
                       .keep)
    }

    func testAutomaticFrameWithoutSignalIsRejected() {
        XCTAssertEqual(FrameFilter.decide(result: result(),
                                          source: .rtspFrame, isDuplicate: false),
                       .rejectedNoSignal)
    }

    func testAutomaticDuplicateIsRejectedBeforeSignalCheck() {
        XCTAssertEqual(FrameFilter.decide(result: result(text: "Lego"),
                                          source: .wifiSyncedPhoto, isDuplicate: true),
                       .rejectedDuplicate)
    }

    func testManualCaptureIsKeptEvenIfDuplicateOrEmpty() {
        XCTAssertEqual(FrameFilter.decide(result: result(),
                                          source: .manual, isDuplicate: true),
                       .keep)
    }

    // MARK: DuplicateFilter

    func testEmptyFilterHasNoDuplicates() {
        XCTAssertFalse(DuplicateFilter().isDuplicate(0xDEAD_BEEF))
    }

    func testNearHashIsDuplicateFarHashIsNot() {
        var filter = DuplicateFilter()
        let base: UInt64 = 0x0F0F_0F0F_0F0F_0F0F
        filter.remember(base)
        let near = base ^ 0b111                 // 3 bits differ
        let far = ~base                         // 64 bits differ
        XCTAssertTrue(filter.isDuplicate(near))
        XCTAssertFalse(filter.isDuplicate(far))
    }

    func testCapacityEvictsOldestHash() {
        var filter = DuplicateFilter(capacity: 2)
        filter.remember(0)
        filter.remember(UInt64.max)
        filter.remember(0x00FF_00FF_00FF_00FF)
        XCTAssertEqual(filter.recentHashes.count, 2)
        XCTAssertFalse(filter.isDuplicate(0), "oldest hash must have been evicted")
        XCTAssertTrue(filter.isDuplicate(UInt64.max))
    }

    func testResetForgetsEverything() {
        var filter = DuplicateFilter()
        filter.remember(42)
        filter.reset()
        XCTAssertFalse(filter.isDuplicate(42))
    }
}
