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

/// Speech stub for tests/previews.
@MainActor
final class SilentSpeech: SpeechSynthesizing {
    private(set) var spoken: [String] = []
    func speak(_ text: String) { spoken.append(text) }
    func stop() {}
}

/// Composition root: owns the local SwiftData store, the settings row
/// (SPEC §8/§9), the active scan session, the glasses services and the
/// capture → processing → opportunity pipeline. Everything is on-device;
/// no accounts, no cloud sync (SPEC §11).
@MainActor
final class AppEnvironment: ObservableObject {
    /// Periodic capture cadence while scanning (SPEC §2).
    static let captureInterval: Duration = .seconds(2)

    /// Local-only store (SPEC §3, §11).
    let container: ModelContainer
    /// CY03 BLE link (EyeVue protocol).
    let bluetooth: BluetoothService
    /// Real glasses capture (nil in tests / when a custom capture is given).
    let glasses: GlassesCaptureService?
    /// Frame source used by the scan loop.
    let capture: ImageCapturing
    /// Where photos of kept observations live (SPEC §11).
    let imageCache: ImageCache
    /// Keychain (real app) or in-memory (tests) API credentials.
    let credentials: CredentialProviding
    let network: NetworkMonitor
    let voice: VoiceCommandListener
    let speech: SpeechSynthesizing

    /// The single settings row.
    private(set) var settings: AppSettings

    /// Active flea-market session, created lazily on the first capture.
    @Published private(set) var currentSession: ScanSession?
    /// User-level scanning switch: drives the periodic capture loop.
    @Published var isScanning = false {
        didSet { updateScanLoop() }
    }
    /// Last automatic-pipeline verdict, for the Live Scanning status row.
    @Published private(set) var lastFrameDecision: FrameDecision?
    /// True while an observation is being identified/priced.
    @Published private(set) var isAnalyzing = false

    private let processor = LocalImageProcessor()
    private var duplicateFilter = DuplicateFilter()
    private var scanTask: Task<Void, Never>?
    private(set) var pipeline: OpportunityPipeline!
    private let remoteButtons = RemoteButtonHandler()
    private var cancellables = Set<AnyCancellable>()

    init(inMemory: Bool = false,
         capture: ImageCapturing? = nil,
         imageCache: ImageCache? = nil,
         credentials: CredentialProviding? = nil,
         speech: SpeechSynthesizing? = nil) {
        let schema = Schema([
            ProductObservation.self,
            ProductIdentification.self,
            PriceEstimate.self,
            ScanSession.self,
            AppSettings.self,
            APIUsageRecord.self,
            PriceCacheEntry.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Personal local-only app: a broken store is unrecoverable, be loud.
            fatalError("AIScout: failed to create ModelContainer — \(error)")
        }
        bluetooth = BluetoothService()
        if let capture {
            self.capture = capture
            glasses = nil
        } else if inMemory {
            self.capture = CaptureService()
            glasses = nil
        } else {
            let real = GlassesCaptureService(bluetooth: bluetooth)
            self.capture = real
            glasses = real
        }
        // In-memory (test) environments never touch the real image cache.
        self.imageCache = imageCache ?? (inMemory
            ? ImageCache(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("AIScout-\(UUID().uuidString)", isDirectory: true))
            : .shared)
        self.credentials = credentials ?? (inMemory ? InMemoryCredentials() : CredentialStore())
        self.speech = speech ?? (inMemory ? SilentSpeech() : TTSService())
        network = NetworkMonitor()
        voice = VoiceCommandListener()

        let context = container.mainContext
        settings = AppSettings.fetchOrCreate(in: context)
        try? context.save()

        let settings = self.settings
        let network = self.network
        let ebayMarketplace = { settings.ebayMarketplaceID }
        let ledger = BudgetLedger(context: context, settings: settings)
        let engine = PriceEngine(
            context: context,
            clients: [EbayClient(credentials: self.credentials, marketplaceID: ebayMarketplace),
                      BrickLinkClient(credentials: self.credentials)],
            aiClient: AIPriceSearchClient(credentials: self.credentials, settings: settings, ledger: ledger),
            isEnabled: { settings.isMarketplaceEnabled($0) },
            isOnline: { network.isOnline })
        pipeline = OpportunityPipeline(context: context,
                                       settings: settings,
                                       priceEngine: engine,
                                       credentials: self.credentials,
                                       imageCache: self.imageCache,
                                       speech: self.speech,
                                       isOnline: { network.isOnline })

        // Research §5 "deferred" layer: retry pending lookups when the
        // internet comes back (e.g. after leaving the glasses' Wi-Fi).
        network.$isOnline
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                Task { @MainActor in await self?.pipeline.retryPending() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Capture pipeline (SPEC §4)

    /// Runs one captured frame through the on-device pipeline:
    /// decode → quality gate + OCR + barcodes + aHash (`LocalImageProcessor`)
    /// → keep/reject (`FrameFilter`, `DuplicateFilter`) → for kept frames,
    /// cache a metadata-free JPEG, persist a `ProductObservation`, then
    /// identify, price, evaluate and announce (`OpportunityPipeline`).
    /// Rejected frames leave no trace on disk.
    @discardableResult
    func ingest(_ captured: CapturedImage, analyze: Bool = true) async -> IngestOutcome {
        guard let image = UIImage(data: captured.data) else { return .failed }
        let result: ImageProcessingResult
        do {
            result = try await processor.process(image)
        } catch {
            print("AIScout: image processing failed: \(error)")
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

        if analyze {
            isAnalyzing = true
            await pipeline.process(observation, image: image)
            isAnalyzing = false
        }
        return .kept(observation, result)
    }

    /// Starts/stops the periodic capture loop, the glasses' live video,
    /// background keep-alive and the glasses' media buttons.
    private func updateScanLoop() {
        if isScanning {
            guard scanTask == nil else { return }
            if glasses != nil {
                AudioSessionManager.shared.startKeepAlive()
                remoteButtons.activate { [weak self] command in self?.handle(command) }
            }
            scanTask = Task { [weak self] in
                await self?.startGlassesCapture()
                await self?.runScanLoop()
            }
        } else {
            scanTask?.cancel()
            scanTask = nil
            glasses?.stopLive()
            // Back on normal internet: finish lookups deferred meanwhile.
            Task { await pipeline.retryPending() }
            if glasses != nil {
                remoteButtons.deactivate()
                AudioSessionManager.shared.stopKeepAlive()
            }
        }
    }

    private func startGlassesCapture() async {
        guard let glasses else { return }
        glasses.mode = settings.captureMode
        if settings.captureMode == .liveStream, bluetooth.isLinkReady {
            await glasses.startLive()
        }
    }

    /// Asks the capture seam for a still every `captureInterval`. When no
    /// source is active (`captureStill()` returns nil) the loop idles.
    private func runScanLoop() async {
        while !Task.isCancelled && isScanning {
            if let frame = await capture.captureStill() {
                await ingest(frame)
            }
            try? await Task.sleep(for: Self.captureInterval)
        }
    }

    // MARK: - Commands (voice, glasses buttons, UI)

    /// Handles a voice command or a glasses button (SPEC §7).
    func handle(_ command: VoiceCommand) {
        switch command {
        case .analyze:
            Task { await analyzeNow() }
        case .save:
            guard let target = pipeline.lastAnnounced else { return speak("voice.nothingToSave") }
            pipeline.setDecision(.saved, for: target)
            speak("voice.saved")
        case .ignore:
            guard let target = pipeline.lastAnnounced else { return }
            pipeline.setDecision(.ignored, for: target)
            speak("voice.ignored")
        case .repeatLast:
            pipeline.repeatLastAnnouncement()
        case .pauseScanning:
            isScanning = false
            speak("voice.paused")
        case .resumeScanning:
            isScanning = true
            speak("voice.resumed")
        case let .setPrice(value):
            guard let target = pipeline.lastAnnounced else { return speak("voice.nothingToSave") }
            pipeline.setPurchasePrice(value, for: target, source: "voice")
            if let profit = target.priceEstimate?.netProfit {
                speech.speak(String(format: L10n.t("voice.priceSet"),
                                    Announcer.spokenEuros(value), Announcer.spokenEuros(profit)))
            }
        }
    }

    /// Push-to-talk: listens briefly and executes the command.
    func listenForCommand() {
        guard settings.voiceCommandsEnabled else { return }
        Task {
            guard await VoiceCommandListener.requestPermissions() else {
                return speak("voice.noPermission")
            }
            voice.listen { [weak self] command in
                guard let self else { return }
                if let command { self.handle(command) } else { self.speak("voice.notUnderstood") }
            }
        }
    }

    /// "Analyse this": one still from the glasses, treated as deliberate.
    func analyzeNow() async {
        guard var frame = await capture.captureStill() else {
            return speak("voice.noGlasses")
        }
        frame.source = .manual
        if case let .rejected(decision, _) = await ingest(frame), decision == .rejectedBlurry {
            speak("voice.blurry")
        }
    }

    /// Downloads full-resolution photos from the glasses and analyses them.
    func syncGlassesPhotos() async -> Int {
        guard let glasses else { return 0 }
        let photos = await glasses.syncSavedPhotos()
        for photo in photos { await ingest(photo) }
        await pipeline.retryPending()
        return photos.count
    }

    private func speak(_ key: String) {
        speech.speak(L10n.t(key))
    }

    // MARK: - Sessions

    /// Manual capture without an image (no glasses connected): records an
    /// empty observation so the session/history UI stays usable.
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
        pipeline.resetSession()
        try? container.mainContext.save()
    }

    /// Drops the in-memory reference after history deletion (DataCleanup).
    func discardCurrentSession() {
        currentSession = nil
        duplicateFilter.reset()
        pipeline.resetSession()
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
