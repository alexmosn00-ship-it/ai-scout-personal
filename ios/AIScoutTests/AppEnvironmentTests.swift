import SwiftData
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
}
