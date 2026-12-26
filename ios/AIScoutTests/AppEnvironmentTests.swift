import SwiftData
import UIKit
import XCTest
@testable import AIScout

/// AppEnvironment behavior: seeded settings, manual capture creating a
/// session + persisted observation, session lifecycle.
@MainActor
final class AppEnvironmentTests: XCTestCase {
    func testSeedsSpecDefaults() {
        let app = AppEnvironment(inMemory: true)
        XCTAssertEqual(app.settings.thresholds, OpportunityThresholds())
        XCTAssertEqual(app.settings.monthlyBudgetEUR, 5)
        XCTAssertNil(app.currentSession)
        XCTAssertFalse(app.isScanning)
    }

    func testManualCaptureCreatesSessionAndPersistedObservation() throws {
        let app = AppEnvironment(inMemory: true)

        let observation = app.recordManualCapture()
        XCTAssertNotNil(observation.session)
        XCTAssertEqual(observation.session?.id, app.currentSession?.id)
        XCTAssertEqual(observation.source, .manual)

        // Persisted through the container's store.
        let context = ModelContext(app.container)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ProductObservation>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ScanSession>()).count, 1)
    }

    func testEndCurrentSessionSetsEndedAtAndStartsFreshNextTime() throws {
        let app = AppEnvironment(inMemory: true)
        let first = app.recordManualCapture()
        let firstSessionID = first.session?.id
        XCTAssertNotNil(firstSessionID)

        app.endCurrentSession()
        XCTAssertNil(app.currentSession)
        XCTAssertNotNil(first.session?.endedAt)
        XCTAssertEqual(try ModelContext(app.container)
            .fetch(FetchDescriptor<ScanSession>()).first?.isActive, false)

        // A later capture starts a NEW session.
        let second = app.recordManualCapture()
        XCTAssertNotEqual(second.session?.id, firstSessionID)
        XCTAssertEqual(try ModelContext(app.container)
            .fetch(FetchDescriptor<ScanSession>()).count, 2)
    }

    func testDiscardCurrentSessionClearsReference() {
        let app = AppEnvironment(inMemory: true)
        _ = app.recordManualCapture()
        XCTAssertNotNil(app.currentSession)
        app.discardCurrentSession()
        XCTAssertNil(app.currentSession)
    }

    // MARK: - Capture pipeline (Phase 3)

    private func pngData(_ image: CGImage) -> Data {
        UIImage(cgImage: image).pngData()!
    }

    // Default arguments are evaluated outside the main actor, so the
    // @MainActor CaptureService is created inside the body instead.
    private func makeApp(capture: ImageCapturing? = nil) -> AppEnvironment {
        AppEnvironment(inMemory: true, capture: capture ?? CaptureService())
    }

    func testBlurryFrameIsRejectedAndLeavesNoTrace() async throws {
        let app = makeApp()
        let frame = CapturedImage(data: pngData(SyntheticImage.solidGray(size: 128, value: 120)),
                                  source: .rtspFrame, capturedAt: Date())

        guard case let .rejected(decision, _) = await app.ingest(frame) else {
            return XCTFail("blurry frame must be rejected")
        }
        XCTAssertEqual(decision, .rejectedBlurry)
        XCTAssertEqual(app.lastFrameDecision, .rejectedBlurry)
        XCTAssertNil(app.currentSession, "a rejected frame must not start a session")
        XCTAssertEqual(try ModelContext(app.container)
            .fetch(FetchDescriptor<ProductObservation>()).count, 0)
        XCTAssertEqual(app.imageCache.fileCount(), 0)
    }

    func testSharpManualFrameIsKeptWithCachedImage() async throws {
        let app = makeApp()
        defer { try? app.imageCache.removeAll() }
        let frame = CapturedImage(data: pngData(SyntheticImage.checkerboard(size: 256, cell: 8)),
                                  source: .manual, capturedAt: Date())

        let outcome = await app.ingest(frame)
        guard case let .kept(observation, result) = outcome else {
            return XCTFail("sharp manual frame must be kept, got \(outcome)")
        }
        XCTAssertEqual(observation.source, .manual)
        XCTAssertEqual(observation.perceptualHash, Int64(bitPattern: result.perceptualHash))
        XCTAssertEqual(observation.session?.id, app.currentSession?.id)
        let reference = try XCTUnwrap(observation.imageReference)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.imageCache.url(for: reference).path))
        XCTAssertNil(app.lastFrameDecision, "manual frames do not touch the automatic status")
        XCTAssertEqual(try ModelContext(app.container)
            .fetch(FetchDescriptor<ProductObservation>()).count, 1)
    }

    func testUndecodableDataFails() async {
        let app = makeApp()
        let frame = CapturedImage(data: Data([0x00, 0x01]), source: .rtspFrame, capturedAt: Date())
        guard case .failed = await app.ingest(frame) else {
            return XCTFail("garbage data must fail")
        }
    }

    func testScanningToggleDrivesCaptureLoop() async throws {
        let capture = FakeCapture(frame: CapturedImage(
            data: pngData(SyntheticImage.solidGray(size: 64, value: 10)),
            source: .bleAIPhoto, capturedAt: Date()))
        let app = makeApp(capture: capture)

        app.isScanning = true
        for _ in 0..<50 where app.lastFrameDecision == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertGreaterThanOrEqual(capture.calls, 1)
        XCTAssertEqual(app.lastFrameDecision, .rejectedBlurry)

        app.isScanning = false
        let callsAfterStop = capture.calls
        try await Task.sleep(for: AppEnvironment.captureInterval + .milliseconds(300))
        XCTAssertEqual(capture.calls, callsAfterStop, "loop must stop with the toggle")
    }

    func testDefaultCaptureReportsNoContinuousStream() {
        // SPEC §2: never claim a live stream that does not exist.
        XCTAssertFalse(makeApp().capture.isContinuousCaptureAvailable)
    }
}

/// Test double for the capture seam: always returns the same frame.
/// Main-actor isolated so the call counter is race-free.
@MainActor
private final class FakeCapture: ImageCapturing {
    let frame: CapturedImage
    private(set) var calls = 0

    init(frame: CapturedImage) { self.frame = frame }

    nonisolated var isContinuousCaptureAvailable: Bool { false }

    func captureStill() async -> CapturedImage? {
        calls += 1
        return frame
    }
}
