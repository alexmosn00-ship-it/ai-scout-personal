import XCTest
@testable import AIScout

/// Blur gate: exact variance-of-Laplacian math on synthetic pixels, and
/// the CGImage path on solid / checkerboard / noise images generated
/// in-memory (no bundled assets, no Vision — deterministic everywhere).
final class ImageQualityTests: XCTestCase {
    func testSolidImageScoresZeroAndIsNotUsable() {
        let result = ImageQuality.assess(SyntheticImage.solidGray(size: 128, value: 120))
        XCTAssertEqual(result.sharpnessScore, 0, accuracy: 0.0001)
        XCTAssertFalse(result.isUsable)
    }

    func testCheckerboardIsUsable() {
        let result = ImageQuality.assess(SyntheticImage.checkerboard(size: 128, cell: 4))
        XCTAssertGreaterThan(result.sharpnessScore, ImageQuality.usableThreshold)
        XCTAssertTrue(result.isUsable)
    }

    func testNoiseIsUsable() {
        let result = ImageQuality.assess(SyntheticImage.noise(size: 128, seed: 42))
        XCTAssertGreaterThan(result.sharpnessScore, ImageQuality.usableThreshold)
        XCTAssertTrue(result.isUsable)
    }

    func testLargeImageIsDownsampledNotCrashed() {
        // 1024px input exceeds the analysis cap; it must still assess fine.
        let result = ImageQuality.assess(SyntheticImage.noise(size: 1024, seed: 1))
        XCTAssertTrue(result.isUsable)
    }

    func testThresholdBoundary() {
        // The threshold is inclusive: exactly at it → usable.
        XCTAssertTrue(ImageQuality.isUsable(score: ImageQuality.usableThreshold))
        XCTAssertFalse(ImageQuality.isUsable(score: ImageQuality.usableThreshold - 0.001))
    }

    func testVarianceOfLaplacianExactValue() {
        // 5×5 black with a white center. Interior Laplacians are
        // [0, -255, 0, -255, 1020, -255, 0, -255, 0] → mean 0,
        // variance = (4·255² + 1020²) / 9 = 144500.
        var gray = [UInt8](repeating: 0, count: 25)
        gray[2 * 5 + 2] = 255
        XCTAssertEqual(ImageQuality.varianceOfLaplacian(gray: gray, width: 5, height: 5),
                       144500, accuracy: 0.001)
    }

    func testVarianceOfLaplacianUniformIsZero() {
        let gray = [UInt8](repeating: 90, count: 25)
        XCTAssertEqual(ImageQuality.varianceOfLaplacian(gray: gray, width: 5, height: 5),
                       0, accuracy: 0.0001)
    }

    func testVarianceOfLaplacianRejectsDegenerateInput() {
        XCTAssertEqual(ImageQuality.varianceOfLaplacian(gray: [], width: 0, height: 0), 0)
        XCTAssertEqual(ImageQuality.varianceOfLaplacian(gray: [1, 2, 3], width: 3, height: 1), 0)
        // Too few pixels AND mismatched buffer size.
        XCTAssertEqual(ImageQuality.varianceOfLaplacian(gray: [1, 2, 3, 4], width: 2, height: 2), 0)
    }
}
