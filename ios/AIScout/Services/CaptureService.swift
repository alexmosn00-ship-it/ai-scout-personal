import CoreImage
import CoreVideo
import Foundation
import UIKit

/// A single frame/still obtained from the glasses.
struct CapturedImage: Equatable, Sendable {
    var data: Data
    var source: CaptureSource
    var capturedAt: Date
}

/// Which glasses capture path the user prefers (SPEC §2, DECISIONS D-04).
enum CaptureMode: String, Codable, CaseIterable {
    /// Wi-Fi RTSP live video (1600×1200), keyframes analysed every ~2 s.
    case liveStream
    /// Periodic low-res (~320×180) photos over Bluetooth only — no Wi-Fi,
    /// phone internet stays untouched, lower battery use.
    case blePhoto
}

/// Capture pipeline seam (docs/RESEARCH-CY03.md §3–§4).
@MainActor
protocol ImageCapturing: AnyObject {
    /// SPEC §2: whether a continuous capture path is ACTUALLY active now.
    var isContinuousCaptureAvailable: Bool { get }

    /// Grabs one still (best available source). Returns nil when no source
    /// is currently active.
    func captureStill() async -> CapturedImage?
}

/// No-glasses stub (tests, simulator without hardware).
final class CaptureService: ImageCapturing {
    var isContinuousCaptureAvailable: Bool { false }

    func captureStill() async -> CapturedImage? { nil }
}

/// Live state of the Wi-Fi video path, for the UI.
enum LiveStreamState: Equatable {
    case off
    case starting
    case streaming
    /// Joining failed: the user may join `ssid` manually (password
    /// `12345678`) and retry.
    case needsManualJoin(ssid: String)
    case failed(String)
}

/// Why the last photo sync brought nothing, for the UI.
enum GlassesSyncProblem: Equatable {
    /// Join the glasses' Wi-Fi by hand (`ssid` empty = name unknown), then sync again.
    case needsManualJoin(ssid: String)
    case refused
    /// On the glasses' Wi-Fi, but no file list came back.
    case noManifest
    case failed(String)
}

/// Real CY03 capture: Wi-Fi RTSP keyframes (primary), BLE AI photo
/// (fallback), and full-resolution photo sync over the glasses' Wi-Fi.
@MainActor
final class GlassesCaptureService: ObservableObject, ImageCapturing {
    @Published private(set) var liveState: LiveStreamState = .off
    @Published private(set) var isSyncing = false
    @Published private(set) var syncProblem: GlassesSyncProblem?

    var mode: CaptureMode = .liveStream

    /// A live frame older than this is not used (stream stalled).
    static let maxFrameAge: TimeInterval = 3

    private let bluetooth: BluetoothService
    private let wifi: GlassesWiFi
    private var stream: RTSPLiveStream?
    private var monitor: Task<Void, Never>?
    private let ciContext = CIContext()

    private static let syncedKey = "glasses.syncedMedia"

    init(bluetooth: BluetoothService) {
        self.bluetooth = bluetooth
        self.wifi = GlassesWiFi(bluetooth: bluetooth)
    }

    var isContinuousCaptureAvailable: Bool {
        liveState == .streaming && stream?.decoder.latestFrame(maxAge: Self.maxFrameAge) != nil
    }

    /// BLE photo capture is possible (periodic, not continuous).
    var isPeriodicCaptureAvailable: Bool {
        bluetooth.isLinkReady
    }

    func captureStill() async -> CapturedImage? {
        if mode == .liveStream,
           let frame = stream?.decoder.latestFrame(maxAge: Self.maxFrameAge),
           let jpeg = jpegData(from: frame) {
            return CapturedImage(data: jpeg, source: .rtspFrame, capturedAt: Date())
        }
        // While the hotspot is open the BLE photo command still works, but
        // a live frame is always better; fall back only without one.
        guard bluetooth.isLinkReady, liveState != .starting else { return nil }
        guard let data = await bluetooth.requestStreamedPhoto() else { return nil }
        return CapturedImage(data: data, source: .bleAIPhoto, capturedAt: Date())
    }

    // MARK: - Live stream

    func startLive() async {
        guard liveState != .starting, liveState != .streaming else { return }
        liveState = .starting
        do {
            let link = try await wifi.open(live: true)
            let stream = RTSPLiveStream(url: link.profile.rtspURL)
            self.stream = stream
            stream.start()
            watch(stream)
        } catch GlassesWiFiError.joinFailed(let ssid) {
            liveState = .needsManualJoin(ssid: ssid)
        } catch {
            liveState = .failed(String(describing: error))
        }
    }

    func stopLive() {
        monitor?.cancel()
        monitor = nil
        stream?.stop()
        stream = nil
        if liveState != .off {
            wifi.close()
            liveState = .off
        }
    }

    /// Mirrors the stream status into `liveState`.
    private func watch(_ stream: RTSPLiveStream) {
        monitor?.cancel()
        monitor = Task { [weak self] in
            var waited = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                switch stream.status {
                case .playing:
                    self.liveState = .streaming
                case let .failed(reason):
                    self.stopLive()
                    self.liveState = .failed(reason)
                    return
                case .connecting, .idle:
                    waited += 1
                    if waited > 20 {
                        self.stopLive()
                        self.liveState = .failed("timeout")
                        return
                    }
                }
            }
        }
    }

    // MARK: - Full-resolution photo sync

    /// Downloads photos taken with the glasses' button (or
    /// `takeSavedPhoto`) that were not synced before. Stops live video
    /// first: both use the hotspot.
    func syncSavedPhotos() async -> [CapturedImage] {
        guard !isSyncing, bluetooth.isLinkReady else { return [] }
        isSyncing = true
        defer { isSyncing = false }
        stopLive()

        syncProblem = nil
        let log = GlassesLog.shared

        // Failures leave the glasses' hotspot up so a manual join can follow.
        let link: GlassesHotspotLink
        do {
            link = try await wifi.open(live: false)
        } catch GlassesWiFiError.joinFailed(let ssid) {
            syncProblem = .needsManualJoin(ssid: ssid)
            return []
        } catch GlassesWiFiError.refused {
            syncProblem = .refused
            return []
        } catch {
            syncProblem = .failed(String(describing: error))
            return []
        }
        defer { wifi.close() }
        guard let manifest = await wifi.download(link.profile.manifestURL) else {
            log.add("sync: no file list from \(link.profile.manifestURL.absoluteString)")
            syncProblem = .noManifest
            return []
        }

        var synced = Set(UserDefaults.standard.stringArray(forKey: Self.syncedKey) ?? [])
        let items = link.profile.parseManifest(manifest)
        let fresh = items.filter { !synced.contains($0.identity) }
        log.add("sync: file list \(manifest.count) B, \(items.count) photos, \(fresh.count) new")
        if items.isEmpty {
            // Unknown list format on this unit: keep a sample for the fix.
            log.add("sync: list starts with: \(String(decoding: manifest.prefix(400), as: UTF8.self))")
        }
        var result: [CapturedImage] = []
        for item in fresh {
            guard let url = link.profile.mediaURL(for: item),
                  let data = await wifi.download(url) else { continue }
            synced.insert(item.identity)
            result.append(CapturedImage(data: data, source: .wifiSyncedPhoto, capturedAt: Date()))
        }
        UserDefaults.standard.set(Array(synced.suffix(2000)), forKey: Self.syncedKey)
        return result
    }

    // MARK: - Helpers

    private func jpegData(from buffer: CVPixelBuffer) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = ciContext.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.85)
    }
}
