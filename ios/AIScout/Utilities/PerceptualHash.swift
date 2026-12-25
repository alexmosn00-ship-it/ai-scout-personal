import CoreGraphics
import Foundation

/// Perceptual hash (aHash) for SPEC §4 Level 1 duplicate detection:
/// frames of the same product map to near-identical 64-bit hashes even
/// under brightness/compression noise, while different products drift far
/// apart. Pure integer math — no Vision, no Core ML, no network.
///
/// Algorithm choice: aHash (8×8 downsample → mean-relative bits) over pHash
/// (DCT). aHash is ~100 lines of pure Swift, deterministic, and cheap
/// enough to run on every frame; its brightness tolerance comes from the
/// mean-relative bit rule. Enough for "did the camera see roughly the same
/// thing again"; revisit pHash in Phase 8 if false negatives show up.
enum PerceptualHash {
    /// aHash grid side: 8×8 grayscale → one 64-bit hash.
    static let gridSize = 8

    /// Hamming distances at or below this mean "probably the same object in
    /// front of the camera again" → do not re-notify (SPEC §8 duplicate
    /// guard). 8/64 bits tolerates mild noise; tighten after Phase 8 tests.
    static let likelyDuplicateMaxDistance = 8

    /// aHash of a CGImage: CoreGraphics downsamples to 8×8 grayscale
    /// (medium interpolation ≈ the area-averaging of classic aHash), then
    /// each pixel above the grid mean sets one bit.
    static func hash(of image: CGImage) -> UInt64 {
        guard let context = CGContext(data: nil,
                                      width: gridSize,
                                      height: gridSize,
                                      bitsPerComponent: 8,
                                      bytesPerRow: gridSize,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return 0 }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: gridSize, height: gridSize))
        var gray = [UInt8](repeating: 0, count: gridSize * gridSize)
        memcpy(&gray, data, gray.count)
        return hash(grayGrid: gray)
    }

    /// aHash from a square grayscale grid (row-major, exactly
    /// `gridSize * gridSize` bytes; any other size returns 0).
    /// Bit i is set when pixel i is strictly brighter than the grid mean.
    /// A uniform grid hashes to 0: flat-black and flat-white both carry
    /// "no structure", which is fine for dedup purposes.
    static func hash(grayGrid: [UInt8]) -> UInt64 {
        let pixelCount = gridSize * gridSize
        guard grayGrid.count == pixelCount else { return 0 }
        let mean = Double(grayGrid.reduce(0) { $0 + Int($1) }) / Double(pixelCount)
        var hash: UInt64 = 0
        for (index, value) in grayGrid.enumerated() where Double(value) > mean {
            hash |= 1 << index
        }
        return hash
    }

    /// Number of differing bits between two hashes (0...64).
    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// SPEC §4 duplicate check against the default (or an explicit) threshold.
    static func isLikelyDuplicate(_ a: UInt64, _ b: UInt64,
                                  maxDistance: Int = likelyDuplicateMaxDistance) -> Bool {
        hammingDistance(a, b) <= maxDistance
    }
}
