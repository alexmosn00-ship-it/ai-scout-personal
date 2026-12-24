import SwiftData
import SwiftUI

/// SPEC §10 Live Scanning (skeleton): scanning state, pause/resume,
/// manual capture, recent detections. Real image capture from the CY03
/// (RTSP/BLE photo) arrives in Phase 3 — the screen never pretends a live
/// camera feed is active before that.
struct LiveScanningView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var bluetooth: BluetoothService
    @Query(sort: \ProductObservation.capturedAt, order: .reverse)
    private var recent: [ProductObservation]

    var body: some View {
        NavigationStack {
            List {
                Section(L10n.t("scanning.state")) {
                    Toggle(L10n.t("scanning.toggle"), isOn: $app.isScanning)
                    LabeledContent(L10n.t("dashboard.connection"),
                                   value: L10n.t(bluetooth.state.localizedKey))
                    // SPEC §2: honest capture indicator until Phase 3.
                    LabeledContent(L10n.t("dashboard.capture"),
                                   value: L10n.t("dashboard.capture.off"))
                }

                Section {
                    Button(L10n.t("scanning.capture")) {
                        app.recordManualCapture()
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

                Section(L10n.t("scanning.recent")) {
                    if recent.isEmpty {
                        Text(L10n.t("scanning.empty"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(recent.prefix(10))) { observation in
                            recentRow(observation)
                        }
                    }
                }
            }
            .navigationTitle(L10n.t("tab.scanning"))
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
            }
            Spacer()
            RecommendationBadge(priority: observation.recommendation)
        }
    }
}
