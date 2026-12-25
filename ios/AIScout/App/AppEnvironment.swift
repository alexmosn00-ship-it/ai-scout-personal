import Combine
import Foundation
import SwiftData
import UIKit

/// Result of pushing one captured frame through the Level 1 pipeline.
enum IngestOutcome {
    /// Frame passed the filter and was saved as an observation.
    case kept(ProductObservation, ImageProcessingResult)
    /// Frame was dropped; nothing was stored (no DB row, no image file).
    case rejected(FrameDecision, ImageProcessingResult)
    /// The data could not be decoded or Vision failed.
    case failed
}

/// Composition root: owns the local SwiftData store, the singleton settings
/// row (SPEC §8/§9), the active scan session, the on-device image cache,
/// and the capture → Level 1 processing → observation pipeline.
/// Everything is on-device; no accounts, no cloud sync.
@MainActor
final class AppEnvironment: ObservableObject {
    /// Periodic capture cadence while scanning (SPEC §2: periodic capture
    /// when no continuous stream is available). Vision OCR on an A15 takes
    /// well under this, so frames never queue up.
    static let captureInterval: Duration = .seconds(2)

    /// Local-only store (SPEC §3, §11).
    let container: ModelContainer
    /// CY03 connection stub (system Bluetooth state live; EyeVue protocol TODO).
    let bluetooth: BluetoothService
    /// Frame source (CY03 RTSP / BLE photo / Wi-Fi sync behind one seam).
    let capture: ImageCapturing
    /// Where photos of kept observations live (SPEC §11).
    let imageCache: ImageCache

    /// The single settings row. Defaults encode SPEC §8 thresholds and the
    /// SPEC §9 budget; see `AppSettings.init`.
    private(set) var settings: AppSettings

    /// Active flea-market session, created lazily on the first capture.
    @Published private(set) var currentSession: ScanSession?
    /// User-level scanning switch: drives the periodic capture loop.
    @Published var isScanning = false {
        didSet { updateScanLoop() }
    }
    /// Last automatic-pipeline verdict, for the Live Scanning status row.
    @Published private(set) var lastFrameDecision: FrameDecision?

    private let processor = LocalImageProcessor()
    private var duplicateFilter = DuplicateFilter()
    private var scanTask: Task<Void, Never>?

    init(inMemory: Bool = false,
         capture: ImageCapturing = CaptureService(),
         imageCache: ImageCache? = nil) {
        let schema = Schema([
            ProductObservation.self,
            ProductIdentification.self,
            PriceEstimate.self,
            ScanSession.self,
            AppSettings.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Personal local-only app: a broken store is unrecoverable, be loud.
            fatalError("AIScout: failed to create ModelContainer — \(error)")
        }
        bluetooth = BluetoothService()
        self.capture = capture
        // In-memory (test) environments never touch the real image cache.
        self.imageCache = imageCache ?? (inMemory
            ? ImageCache(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("AIScout-\(UUID().uuidString)", isDirectory: true))
            : .shared)
        let context = container.mainContext
        settings = AppSettings.fetchOrCreate(in: context)
        try? context.save()
    }

    // MARK: - Capture pipeline (SPEC §4 Level 1)

    /// Runs one captured frame through the on-device pipeline:
    /// decode → quality gate + OCR + barcodes + aHash (`LocalImageProcessor`)
    /// → keep/reject (`FrameFilter`, `DuplicateFilter`) → for kept frames,
    /// cache a metadata-free JPEG and persist a `ProductObservation`.
    /// Rejected frames leave no trace on disk.
    @discardableResult
    func ingest(_ captured: CapturedImage) async -> IngestOutcome {
        guard let image = UIImage(data: captured.data) else { return .failed }
        let result: ImageProcessingResult
        do {
            result = try await processor.process(image)
        } catch {
            return .failed
        }

        let isDuplicate = duplicateFilter.isDuplicate(result.perceptualHash)
        let decision = FrameFilter.decide(result: result,
                                          source: captured.source,
                                          isDuplicate: isDuplicate)
        if captured.source != .manual {
            lastFrameDecision = decision
        }
        guard decision == .keep else { return .rejected(decision, result) }
        duplicateFilter.remember(result.perceptualHash)

        let observation = ProductObservation(capturedAt: captured.capturedAt,
                                             source: captured.source,
                                             session: ensureActiveSession())
        observation.perceptualHash = Int64(bitPattern: result.perceptualHash)
        let text = result.joinedText
        observation.recognizedText = text.isEmpty ? nil : text
        observation.barcodePayloads = result.barcodes.map(\.payload)
        // Re-encoding drops EXIF (incl. GPS) — only pixels are kept.
        if let jpeg = image.jpegData(compressionQuality: 0.8) {
            observation.imageReference = try? imageCache.store(jpeg, id: observation.id)
        }
        container.mainContext.insert(observation)
        try? container.mainContext.save()
        return .kept(observation, result)
    }

    /// Starts/stops the periodic capture loop to match `isScanning`.
    private func updateScanLoop() {
        if isScanning {
            guard scanTask == nil else { return }
            scanTask = Task { [weak self] in
                await self?.runScanLoop()
            }
        } else {
            scanTask?.cancel()
            scanTask = nil
        }
    }

    /// Asks the capture seam for a still every `captureInterval`. When no
    /// source is active (`captureStill()` returns nil — the case until the
    /// CY03 protocol lands) the loop just idles cheaply.
    private func runScanLoop() async {
        while !Task.isCancelled && isScanning {
            if let frame = await capture.captureStill() {
                await ingest(frame)
            }
            try? await Task.sleep(for: Self.captureInterval)
        }
    }

    // MARK: - Sessions & captures

    /// Manual capture without an image (button on Live Scanning while no
    /// CY03 capture source exists): records an empty observation so the
    /// session/history UI stays usable.
    @discardableResult
    func recordManualCapture() -> ProductObservation {
        let session = ensureActiveSession()
        let observation = ProductObservation(source: .manual, session: session)
        container.mainContext.insert(observation)
        try? container.mainContext.save()
        return observation
    }

    /// Ends the active session, if any.
    func endCurrentSession() {
        guard let session = currentSession else { return }
        session.endedAt = Date()
        currentSession = nil
        duplicateFilter.reset()
        try? container.mainContext.save()
    }

    /// Drops the in-memory reference after history deletion (DataCleanup).
    func discardCurrentSession() {
        currentSession = nil
        duplicateFilter.reset()
        lastFrameDecision = nil
    }

    private func ensureActiveSession() -> ScanSession {
        if let session = currentSession { return session }
        let session = ScanSession()
        container.mainContext.insert(session)
        currentSession = session
        return session
    }
}
