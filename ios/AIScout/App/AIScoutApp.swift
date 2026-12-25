import SwiftData
import SwiftUI

/// Application entry point (Phase 2 foundation scaffold).
@main
@MainActor
struct AIScoutApp: App {
    /// Composition root: local store, settings row, active session, services.
    @StateObject private var app = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(app)
                .environmentObject(app.bluetooth)
                // Local-first storage: everything stays on-device (SPEC §11).
                .modelContainer(app.container)
        }
    }
}
