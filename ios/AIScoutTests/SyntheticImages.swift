import CoreGraphics
import Foundation

/// Deterministic in-memory CGImage factories for logic-only unit tests —
/// no bundled assets, no Vision, reproducible on any simulator.
enum SyntheticImage {
    /// Uniform gray square.
    static func solidGray(size: Int, value: UInt8) -> CGImage {
        grayscale([UInt8](repeating: value, count: size * size), width: size, height: size)
    }

    /// Black/white checkerboard (top-left cell `low`), with tunable shades
    /// so brightness-tolerance tests can reuse it.
    static func checkerboard(size: Int, cell: Int, low: UInt8 = 0, high: UInt8 = 255) -> CGImage {
        var pixels = [UInt8](repeating: low, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                pixels[y * size + x] = ((x / cell) + (y / cell)) % 2 == 0 ? low : high
            }
        }
        return grayscale(pixels, width: size, height: size)
    }

    /// Seeded 64-bit LCG noise — deterministic across runs and platforms.
    static func noise(size: Int, seed: UInt64) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: size * size)
        var state = seed
        for index in pixels.indices {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            pixels[index] = UInt8(truncatingIfNeeded: state >> 56)
        }
        return grayscale(pixels, width: size, height: size)
    }

    /// Left half `low`, right half `high` — unlike a fine checkerboard this
    /// survives any downsampling/interpolation as a non-uniform grid.
    static func halfSplit(size: Int, low: UInt8 = 0, high: UInt8 = 255) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                pixels[y * size + x] = x < size / 2 ? low : high
            }
        }
        return grayscale(pixels, width: size, height: size)
    }

    /// Builds a grayscale CGImage directly from raw bytes (row-major).
    static func grayscale(_ pixels: [UInt8], width: Int, height: Int) -> CGImage {
        precondition(pixels.count == width * height,
                     "grayscale: need exactly width×height pixels")
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            fatalError("grayscale: failed to create bitmap context")
        }
        pixels.withUnsafeBytes { raw in
            if let destination = context.data, let source = raw.baseAddress {
                _ = memcpy(destination, source, pixels.count)
            }
        }
        guard let image = context.makeImage() else {
            fatalError("grayscale: makeImage failed")
        }
        return image
    }
}
