import Foundation

/// A single frame/still obtained from the glasses.
struct CapturedImage: Equatable, Sendable {
    var data: Data
    var source: CaptureSource
    var capturedAt: Date
}

/// Capture pipeline seam. Phase 3 implements the two-tier approach from
/// docs/RESEARCH-CY03.md §3–§4:
/// - primary/live: Wi-Fi RTSP H.264 (decoded via MobileVLCKit) → frames,
/// - fallback: periodic low-res BLE "AI photo" (~320×180),
/// - high detail: full-res photo synced over the glasses Wi-Fi HTTP server.
/// There is NO continuous BLE video stream — do not assume one.
protocol ImageCapturing: AnyObject {
    /// SPEC §2: whether a continuous capture path is ACTUALLY active now.
    var isContinuousCaptureAvailable: Bool { get }

    /// Grabs one still (best available source). Returns nil when no source
    /// is currently active.
    func captureStill() async -> CapturedImage?
}

/// Phase 2 stub — no capture yet. Returns nothing; the UI never claims a
/// continuous stream is running.
final class CaptureService: ImageCapturing {
    var isContinuousCaptureAvailable: Bool { false }

    func captureStill() async -> CapturedImage? {
        // TODO(Phase 3): RTSP frame extraction / BLE photo / Wi-Fi sync.
        return nil
    }
}
