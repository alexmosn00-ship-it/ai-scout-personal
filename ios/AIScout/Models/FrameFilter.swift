import Foundation

/// Why a captured frame was or was not kept (SPEC §4 Level 1).
enum FrameDecision: String, Equatable, Sendable {
    /// Becomes a `ProductObservation` (image cached, OCR/barcodes stored).
    case keep
    /// Failed the sharpness gate — recognition never ran.
    case rejectedBlurry
    /// Same scene as a recently kept frame (perceptual hash match).
    case rejectedDuplicate
    /// Automatic frame with no readable text and no barcode — nothing to
    /// identify, and keeping it would only store photos of the crowd.
    case rejectedNoSignal
}

/// Pure Level 1 keep/reject rules, separated from Vision and SwiftData so
/// they are unit-testable.
///
/// - Blurry frames are rejected for every source.
/// - Duplicate and "no signal" checks apply only to AUTOMATIC sources
///   (RTSP / BLE photo / Wi-Fi sync). A manual capture is a deliberate user
///   action — e.g. a re-shot after "inspect closer" — so it is kept even if
///   it resembles the previous frame or has no text.
enum FrameFilter {
    static func decide(result: ImageProcessingResult,
                       source: CaptureSource,
                       isDuplicate: Bool) -> FrameDecision {
        guard result.didRunRecognition else { return .rejectedBlurry }
        guard source != .manual else { return .keep }
        if isDuplicate { return .rejectedDuplicate }
        if result.joinedText.isEmpty && result.barcodes.isEmpty { return .rejectedNoSignal }
        return .keep
    }
}

/// Short-term memory of recently KEPT frames for duplicate suppression
/// (SPEC §4 "detect duplicate observations", SPEC §8 "avoid duplicate
/// notifications"). In-memory only, bounded, reset per session.
struct DuplicateFilter: Sendable {
    /// How many recent hashes to compare against. At one kept frame every
    /// few seconds this covers the last minutes of walking — enough to
    /// ignore the same stall/item while the user lingers.
    static let defaultCapacity = 30

    let capacity: Int
    let maxDistance: Int
    private(set) var recentHashes: [UInt64] = []

    init(capacity: Int = DuplicateFilter.defaultCapacity,
         maxDistance: Int = PerceptualHash.likelyDuplicateMaxDistance) {
        self.capacity = max(1, capacity)
        self.maxDistance = maxDistance
    }

    func isDuplicate(_ hash: UInt64) -> Bool {
        recentHashes.contains { PerceptualHash.isLikelyDuplicate($0, hash, maxDistance: maxDistance) }
    }

    /// Records a kept frame; the oldest hash falls out when full.
    mutating func remember(_ hash: UInt64) {
        recentHashes.append(hash)
        if recentHashes.count > capacity {
            recentHashes.removeFirst(recentHashes.count - capacity)
        }
    }

    mutating func reset() {
        recentHashes.removeAll()
    }
}
