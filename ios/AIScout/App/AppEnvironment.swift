import Combine
import Foundation
import SwiftData

/// Composition root: owns the local SwiftData store, the singleton settings
/// row (SPEC §8/§9), the active scan session, and the service stubs that
/// later phases fill in. Everything is on-device; no accounts, no cloud sync.
@MainActor
final class AppEnvironment: ObservableObject {
    /// Local-only store (SPEC §3, §11).
    let container: ModelContainer
    /// CY03 connection stub (system Bluetooth state live; EyeVue protocol TODO).
    let bluetooth: BluetoothService

    /// The single settings row. Defaults encode SPEC §8 thresholds and the
    /// SPEC §9 budget; see `AppSettings.init`.
    private(set) var settings: AppSettings

    /// Active flea-market session, created lazily on the first capture.
    @Published private(set) var currentSession: ScanSession?
    /// User-level scanning switch.
    /// TODO(Phase 3): drive the real capture pipeline (RTSP / BLE photo).
    @Published var isScanning = false

    init(inMemory: Bool = false) {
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
        let context = container.mainContext
        settings = AppSettings.fetchOrCreate(in: context)
        try? context.save()
    }

    // MARK: - Sessions & captures (scaffold level)

    /// Manual capture placeholder. Phase 3 replaces this with real image
    /// capture from the glasses; for now it records an observation so the
    /// UI is wired to the data layer end-to-end.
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
        try? container.mainContext.save()
    }

    /// Drops the in-memory reference after history deletion (DataCleanup).
    func discardCurrentSession() {
        currentSession = nil
    }

    private func ensureActiveSession() -> ScanSession {
        if let session = currentSession { return session }
        let session = ScanSession()
        container.mainContext.insert(session)
        currentSession = session
        return session
    }
}
