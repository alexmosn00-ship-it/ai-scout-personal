import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// SPEC §10 Live Scanning: scanning state, pause/resume, glasses capture
/// controls (live video, photo sync, analyse-now, voice command), recent
/// detections. The capture indicator reflects what the capture path
/// reports, never the toggle alone (SPEC §2). The dev section pushes a
/// library photo through the SAME pipeline (`AppEnvironment.ingest`) so
/// everything can be exercised on the simulator without glasses.
struct LiveScanningView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var bluetooth: BluetoothService
    @Query(sort: \ProductObservation.capturedAt, order: .reverse)
    private var recent: [ProductObservation]

    // MARK: Phase 3 dev/testing hook (photo picker → LocalImageProcessor)

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var photoResult: ImageProcessingResult?
    @State private var photoDecision: FrameDecision?
    @State private var isProcessingPhoto = false
    @State private var photoFailed = false

    var body: some View {
        NavigationStack {
            List {
                Section(L10n.t("scanning.state")) {
                    Toggle(L10n.t("scanning.toggle"), isOn: $app.isScanning)
                    LabeledContent(L10n.t("dashboard.connection"),
                                   value: L10n.t(bluetooth.state.localizedKey))
                    if let decision = app.lastFrameDecision {
                        LabeledContent(L10n.t("scanning.lastFrame"),
                                       value: L10n.t(decision.localizedKey))
                    }
                    if app.isAnalyzing {
                        Label(L10n.t("scanning.analyzing"), systemImage: "hourglass")
                            .foregroundStyle(.secondary)
                    }
                }

                if let glasses = app.glasses {
                    GlassesControls(glasses: glasses)
                } else {
                    Section {
                        LabeledContent(L10n.t("dashboard.capture"),
                                       value: L10n.t("dashboard.capture.off"))
                    }
                }

                Section {
                    if app.settings.voiceCommandsEnabled {
                        VoiceButton(listener: app.voice) { app.listenForCommand() }
                    }
                    Button(L10n.t("scanning.endSession")) {
                        app.endCurrentSession()
                    }
                    .disabled(app.currentSession == nil)
                } header: {
                    Text(L10n.t("scanning.actions"))
                } footer: {
                    Text(L10n.t("scanning.captureNote"))
                }

                devTestSection

                Section(L10n.t("scanning.recent")) {
                    if recent.isEmpty {
                        Text(L10n.t("scanning.empty"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(recent.prefix(10))) { observation in
                            NavigationLink {
                                ObservationDetailView(observation: observation)
                            } label: {
                                recentRow(observation)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L10n.t("tab.scanning"))
            // Not `.task(id:)`: that re-runs every time the tab reappears,
            // which re-ingested and re-announced the last picked photo.
            // The selection is consumed once, then cleared.
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                pickedPhoto = nil
                Task { await processPickedPhoto(item) }
            }
        }
    }

    // MARK: - Phase 3 dev hook (no CY03 hardware needed)

    /// PhotosPicker → LocalImageProcessor → visible quality/OCR/barcode
    /// results. Clearly marked as a debugging aid; production capture from
    /// the glasses replaces it later in the capture-pipeline work.
    private var devTestSection: some View {
        Section {
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                Label(L10n.t("scanning.devTest.pick"), systemImage: "photo.badge.plus")
            }
            .disabled(isProcessingPhoto)
            if isProcessingPhoto {
                Text(L10n.t("scanning.devTest.processing"))
                    .foregroundStyle(.secondary)
            }
            if photoFailed {
                Text(L10n.t("scanning.devTest.error"))
                    .foregroundStyle(.red)
            }
            if let decision = photoDecision {
                Text(L10n.t(decision.localizedKey))
                    .font(.callout)
                    .foregroundStyle(decision == .keep ? Color.green : Color.secondary)
            }
            if let result = photoResult {
                devTestResultRows(result)
            }
        } header: {
            Text(L10n.t("scanning.devTest.section"))
        } footer: {
            Text(L10n.t("scanning.devTest.note"))
        }
    }

    @ViewBuilder
    private func devTestResultRows(_ result: ImageProcessingResult) -> some View {
        LabeledContent(L10n.t("scanning.devTest.quality"), value: qualityText(result))
        LabeledContent(L10n.t("scanning.devTest.hash"),
                       value: String(format: "%016llx", result.perceptualHash))
        if !result.didRunRecognition {
            Text(L10n.t("scanning.devTest.skipped"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("scanning.devTest.ocr"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(result.joinedText.isEmpty ? L10n.t("scanning.devTest.nothing") : result.joinedText)
                    .font(.caption)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("scanning.devTest.barcodes"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(barcodesText(result))
                    .font(.caption.monospaced())
            }
        }
    }

    // MARK: - Rows

    private func recentRow(_ observation: ProductObservation) -> some View {
        HStack {
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.time(observation.capturedAt))
                Text(L10n.t(observation.source.localizedKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let snippet = Self.snippet(for: observation) {
                    Text(snippet)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            Spacer()
            RecommendationBadge(priority: observation.recommendation)
        }
    }

    /// First OCR line, else first barcode — a one-line hint of what the
    /// frame contained.
    static func snippet(for observation: ProductObservation) -> String? {
        if let line = observation.recognizedText?
            .split(separator: "\n", omittingEmptySubsequences: true).first {
            return String(line)
        }
        return observation.barcodePayloads.first
    }

    // MARK: - Dev hook helpers

    private func qualityText(_ result: ImageProcessingResult) -> String {
        let verdict = result.quality.isUsable
            ? L10n.t("scanning.devTest.quality.usable")
            : L10n.t("scanning.devTest.quality.tooBlurry")
        return String(format: "%.0f — %@", result.quality.sharpnessScore, verdict)
    }

    private func barcodesText(_ result: ImageProcessingResult) -> String {
        if result.barcodes.isEmpty { return L10n.t("scanning.devTest.nothing") }
        return result.barcodes
            .map { "\($0.readableLabel): \($0.payload)" }
            .joined(separator: "\n")
    }

    /// Runs the picked photo through the full on-device pipeline as a
    /// manual capture: a sharp photo becomes an observation (image cached,
    /// OCR/barcodes stored), a blurry one is rejected. All pixel work
    /// happens off the main thread inside `LocalImageProcessor`.
    @MainActor
    private func processPickedPhoto(_ item: PhotosPickerItem) async {
        isProcessingPhoto = true
        photoResult = nil
        photoDecision = nil
        photoFailed = false
        defer { isProcessingPhoto = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                photoFailed = true
                return
            }
            let frame = CapturedImage(data: data, source: .manual, capturedAt: Date())
            switch await app.ingest(frame) {
            case let .kept(_, result):
                photoResult = result
                photoDecision = .keep
            case let .rejected(decision, result):
                photoResult = result
                photoDecision = decision
            case .failed:
                photoFailed = true
            }
        } catch {
            // Vision/decoding failure: keep the dev hook usable, show a
            // generic Russian message instead of a framework error string.
            photoFailed = true
        }
    }
}

/// Glasses capture controls and the honest capture indicator (SPEC §2).
private struct GlassesControls: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var bluetooth: BluetoothService
    @ObservedObject var glasses: GlassesCaptureService
    @State private var syncResult: Int?

    var body: some View {
        Section {
            LabeledContent(L10n.t("dashboard.capture"), value: L10n.t(captureKey))
            liveRow
            Button(L10n.t("scanning.analyzeNow")) {
                Task { await app.analyzeNow() }
            }
            .disabled(!bluetooth.isLinkReady && !glasses.isContinuousCaptureAvailable)
            Button(L10n.t("scanning.takeFullPhoto")) {
                bluetooth.takeSavedPhoto()
            }
            .disabled(!bluetooth.isLinkReady)
            Button {
                Task { syncResult = await app.syncGlassesPhotos() }
            } label: {
                if glasses.isSyncing {
                    Label(L10n.t("scanning.syncing"), systemImage: "arrow.triangle.2.circlepath")
                } else {
                    Text(L10n.t("scanning.sync"))
                }
            }
            .disabled(!bluetooth.isLinkReady || glasses.isSyncing)
            if let problem = glasses.syncProblem {
                Text(syncProblemText(problem))
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if let syncResult {
                Text(String(format: L10n.t("scanning.syncResult"), syncResult))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.t("scanning.glasses"))
        } footer: {
            Text(L10n.t("scanning.glasses.footer"))
        }
    }

    private var captureKey: String {
        if glasses.isContinuousCaptureAvailable { return "dashboard.capture.on" }
        if app.isScanning && glasses.isPeriodicCaptureAvailable { return "dashboard.capture.periodic" }
        return "dashboard.capture.off"
    }

    private func syncProblemText(_ problem: GlassesSyncProblem) -> String {
        switch problem {
        case let .needsManualJoin(ssid) where ssid.isEmpty:
            return String(format: L10n.t("scanning.sync.manualJoinUnknown"), EyeVueMediaProfile.hotspotPassword)
        case let .needsManualJoin(ssid):
            return String(format: L10n.t("scanning.sync.manualJoin"), ssid, EyeVueMediaProfile.hotspotPassword)
        case .refused:
            return L10n.t("scanning.sync.refused")
        case .noManifest:
            return L10n.t("scanning.sync.noManifest")
        case let .failed(reason):
            return String(format: L10n.t("scanning.sync.failed"), reason)
        }
    }

    @ViewBuilder private var liveRow: some View {
        switch glasses.liveState {
        case .off, .failed:
            Button(L10n.t("scanning.live.start")) {
                Task { await glasses.startLive() }
            }
            .disabled(!bluetooth.isLinkReady)
            if case let .failed(reason) = glasses.liveState {
                Text(String(format: L10n.t("scanning.live.failed"), reason))
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        case .starting:
            Label(L10n.t("scanning.live.starting"), systemImage: "wifi")
                .foregroundStyle(.secondary)
        case .streaming:
            Button(L10n.t("scanning.live.stop"), role: .destructive) {
                glasses.stopLive()
            }
        case let .needsManualJoin(ssid):
            Text(ssid.isEmpty
                 ? String(format: L10n.t("scanning.live.manualJoinUnknown"), EyeVueMediaProfile.hotspotPassword)
                 : String(format: L10n.t("scanning.live.manualJoin"), ssid, EyeVueMediaProfile.hotspotPassword))
                .font(.callout)
            Button(L10n.t("scanning.live.retry")) {
                glasses.stopLive()
                Task { await glasses.startLive() }
            }
        }
    }
}

/// Push-to-talk button with the live transcript.
struct VoiceButton: View {
    @ObservedObject var listener: VoiceCommandListener
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(listener.isListening ? L10n.t("scanning.voice.listening") : L10n.t("scanning.voice"),
                  systemImage: listener.isListening ? "waveform" : "mic")
        }
        .disabled(listener.isListening)
        if !listener.lastTranscript.isEmpty {
            Text("«\(listener.lastTranscript)»")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
