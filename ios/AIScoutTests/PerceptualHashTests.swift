import XCTest
@testable import AIScout

/// Perceptual hash (aHash): determinism, fixed 64-bit size, exact bit
/// semantics, Hamming distance, duplicate threshold, brightness
/// tolerance, and the CoreGraphics downsampling path — all against
/// deterministic synthetic images (no Vision, no assets).
final class PerceptualHashTests: XCTestCase {
    func testHashIsDeterministic() {
        let image = SyntheticImage.checkerboard(size: 64, cell: 8)
        XCTAssertEqual(PerceptualHash.hash(of: image), PerceptualHash.hash(of: image))
    }

    func testFixedSixtyFourBitSize() {
        // 8×8 grid → the hash never needs more than 64 bits.
        let hash = PerceptualHash.hash(of: SyntheticImage.noise(size: 64, seed: 7))
        XCTAssertLessThanOrEqual(hash.nonzeroBitCount, PerceptualHash.gridSize * PerceptualHash.gridSize)
        XCTAssertLessThanOrEqual(PerceptualHash.hammingDistance(hash, 0), 64)
    }

    func testIdenticalImagesHaveZeroDistance() {
        let hashA = PerceptualHash.hash(of: SyntheticImage.checkerboard(size: 64, cell: 8))
        let hashB = PerceptualHash.hash(of: SyntheticImage.checkerboard(size: 64, cell: 8))
        XCTAssertEqual(PerceptualHash.hammingDistance(hashA, hashA), 0)
        XCTAssertEqual(PerceptualHash.hammingDistance(hashA, hashB), 0)
    }

    func testDifferentImagesHaveNonzeroDistance() {
        // halfSplit (not a fine checkerboard) because area-averaging
        // downsampling flattens a fine checkerboard to a uniform grid —
        // the split stays non-uniform at 8×8 under any interpolation.
        let solid = PerceptualHash.hash(of: SyntheticImage.solidGray(size: 64, value: 128))
        let split = PerceptualHash.hash(of: SyntheticImage.halfSplit(size: 64))
        XCTAssertGreaterThan(PerceptualHash.hammingDistance(solid, split), 0)
    }

    func testKnownBitPattern() {
        // One bright pixel among dark ones: mean ≈ 13.2, so only pixel 0
        // is above the mean → bit 0 (LSB) set, everything else 0.
        var grid = [UInt8](repeating: 10, count: 64)
        grid[0] = 200
        XCTAssertEqual(PerceptualHash.hash(grayGrid: grid), 1)
    }

    func testUniformGridHashesToZero() {
        // Documented edge case: no structure → no bits.
        XCTAssertEqual(PerceptualHash.hash(grayGrid: [UInt8](repeating: 0, count: 64)), 0)
        XCTAssertEqual(PerceptualHash.hash(grayGrid: [UInt8](repeating: 200, count: 64)), 0)
    }

    func testUniformBrightnessShiftKeepsHashStable() {
        // aHash is mean-relative: the same pattern under a uniform +50
        // brightness shift hashes identically → no false "new product".
        var dim = [UInt8](repeating: 0, count: 64)
        var bright = [UInt8](repeating: 0, count: 64)
        for index in 0..<64 {
            dim[index] = index % 2 == 0 ? 30 : 90
            bright[index] = index % 2 == 0 ? 80 : 140
        }
        XCTAssertEqual(PerceptualHash.hash(grayGrid: dim),
                       PerceptualHash.hash(grayGrid: bright))
    }

    func testHammingDistanceKnownValues() {
        XCTAssertEqual(PerceptualHash.hammingDistance(0, 0), 0)
        XCTAssertEqual(PerceptualHash.hammingDistance(0b0000, 0b0011), 2)
        XCTAssertEqual(PerceptualHash.hammingDistance(0, .max), 64)
        XCTAssertEqual(PerceptualHash.hammingDistance(.max, 0), 64)
    }

    func testLikelyDuplicateThreshold() {
        let base: UInt64 = 0b1111
        // Within the default threshold (distance 2 ≤ 8).
        XCTAssertTrue(PerceptualHash.isLikelyDuplicate(base, base ^ 0b11))
        // Boundary: distance exactly 8 (base ^ 0xFF flips all of bits 0–7)
        // is inclusive.
        XCTAssertTrue(PerceptualHash.isLikelyDuplicate(base, base ^ 0xFF))
        // Beyond it (distance 9).
        XCTAssertFalse(PerceptualHash.isLikelyDuplicate(base, base ^ 0x1FF))
        // Explicit override beats the default.
        XCTAssertTrue(PerceptualHash.isLikelyDuplicate(base, base ^ 0x1FF, maxDistance: 9))
        XCTAssertEqual(PerceptualHash.likelyDuplicateMaxDistance, 8)
    }

    func testInvalidGridReturnsZero() {
        XCTAssertEqual(PerceptualHash.hash(grayGrid: []), 0)
        XCTAssertEqual(PerceptualHash.hash(grayGrid: [UInt8](repeating: 5, count: 63)), 0)
    }

    func testCGImagePathMatchesPureGridHash() {
        // An 8×8 source drawn 1:1 into the 8×8 hash context must reproduce
        // the pure-grid hash — proves the CoreGraphics downsampling path
        // uses the same pixel/bit convention as the pure function.
        var grid = [UInt8](repeating: 0, count: 64)
        for row in 0..<8 {
            for col in 0..<8 {
                grid[row * 8 + col] = (row + col) % 2 == 0 ? 0 : 255
            }
        }
        let image = SyntheticImage.grayscale(grid, width: 8, height: 8)
        XCTAssertEqual(PerceptualHash.hash(of: image), PerceptualHash.hash(grayGrid: grid))
    }
}
