import CoreGraphics
import Foundation

/// Blur-gate verdict for one frame.
struct ImageQualityResult: Equatable, Sendable {
    /// Variance of the Laplacian over a downsampled grayscale version
    /// (0–255 pixel scale). Higher = sharper; ~0 for flat/blurry frames.
    var sharpnessScore: Double
    /// `sharpnessScore >= ImageQuality.usableThreshold`.
    var isUsable: Bool
}

/// SPEC §4 Level 1 pre-filter: reject blurry / low-detail frames BEFORE
/// running OCR and barcodes — on a 320×180 BLE "AI photo" blur is common,
/// and recognition on a blurry frame is wasted battery and time.
///
/// Metric: variance of the Laplacian (the classic blur detector). A sharp
/// image has strong second derivatives (high variance); blur smears edges
/// so the variance collapses toward 0.
enum ImageQuality {
    /// Frames scoring at or above this variance-of-Laplacian value are worth
    /// recognizing. Empirical default for the 0–255 grayscale scale; the
    /// value is a named constant so Phase 8 field testing can tune it in
    /// one place.
    static let usableThreshold: Double = 60

    /// Grayscale downsample cap: the longest image side is reduced to at most
    /// this many pixels before the Laplacian pass (keeps it O(25k) pixels
    /// regardless of input size — cheap enough for every captured frame).
    static let maxAnalysisSize = 256

    /// Assesses one image: downsamples to grayscale, then computes the
    /// variance of the Laplacian.
    static func assess(_ image: CGImage) -> ImageQualityResult {
        let downsampled = grayscaleDownsample(of: image)
        let score = varianceOfLaplacian(gray: downsampled.gray,
                                        width: downsampled.width,
                                        height: downsampled.height)
        return ImageQualityResult(sharpnessScore: score, isUsable: isUsable(score: score))
    }

    /// Threshold decision, separated so tests can exercise the exact boundary.
    static func isUsable(score: Double) -> Bool {
        score >= usableThreshold
    }

    /// Variance of the 4-neighborhood Laplacian over a grayscale bitmap
    /// (row-major `gray`, `width` × `height`); interior pixels only, the
    /// 1-pixel border is skipped. Returns 0 for uniform images and for
    /// degenerate inputs (anything smaller than 3×3).
    static func varianceOfLaplacian(gray: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, gray.count >= width * height else { return 0 }
        var lapSum = 0
        var lapSquareSum = 0.0
        var count = 0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let laplacian = 4 * Int(gray[row + x])
                    - Int(gray[row - width + x])   // above
                    - Int(gray[row + width + x])    // below
                    - Int(gray[row + x - 1])       // left
                    - Int(gray[row + x + 1])       // right
                lapSum += laplacian
                lapSquareSum += Double(laplacian * laplacian)
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = Double(lapSum) / Double(count)
        // E[lap²] − mean(lap)²; clamped at 0 because an exactly-uniform
        // image can produce a tiny negative from floating point.
        return max(0, lapSquareSum / Double(count) - mean * mean)
    }

    /// Draws `image` into a small DeviceGray context (longest side capped at
    /// `maxAnalysisSize`) and returns the raw bytes.
    private static func grayscaleDownsample(of image: CGImage)
        -> (gray: [UInt8], width: Int, height: Int) {
        let longestSide = max(image.width, image.height)
        let scale = longestSide > maxAnalysisSize
            ? Double(maxAnalysisSize) / Double(longestSide)
            : 1
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else {
            // Unreachable for valid parameters; a "flat black" verdict is
            // safer for the pipeline than crashing a capture callback.
            return ([0], 1, 1)
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var gray = [UInt8](repeating: 0, count: width * height)
        memcpy(&gray, data, gray.count)
        return (gray, width, height)
    }
}
