import SwiftData
import SwiftUI

/// SPEC §10 Dashboard: CY03 connection status, camera/capture status,
/// current session, detection counts, API budget usage.
/// All values are live state; recognition results arrive in later phases.
struct DashboardView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var bluetooth: BluetoothService
    @Query private var observations: [ProductObservation]

    private var opportunities: Int {
        observations.filter {
            $0.recommendation == .notify || $0.recommendation == .highPriority
        }.count
    }

    var body: some View {
        NavigationStack {
            List {
                deviceSection
                sessionSection
                statsSection
                budgetSection
            }
            .navigationTitle(L10n.t("dashboard.title"))
        }
    }

    // MARK: - Sections

    private var deviceSection: some View {
        Section(L10n.t("dashboard.section.device")) {
            LabeledContent(L10n.t("dashboard.connection"),
                           value: L10n.t(bluetooth.state.localizedKey))
            LabeledContent(L10n.t("dashboard.battery"), value: batteryText)
            // SPEC §2: show the truth about continuous capture — Phase 3.
            LabeledContent(L10n.t("dashboard.capture"),
                           value: L10n.t(app.capture.isContinuousCaptureAvailable
                                         ? "dashboard.capture.on"
                                         : "dashboard.capture.off"))
        }
    }

    private var batteryText: String {
        if let battery = bluetooth.deviceInfo.batteryPercent {
            return "\(battery) %"
        }
        return L10n.t("common.notAvailable")
    }

    @ViewBuilder private var sessionSection: some View {
        Section(L10n.t("dashboard.section.session")) {
            if let session = app.currentSession {
                LabeledContent(L10n.t("dashboard.session.startedAt"),
                               value: Fmt.time(session.startedAt))
                LabeledContent(L10n.t("dashboard.session.observations"),
                               value: "\(session.observations.count)")
            } else {
                Text(L10n.t("dashboard.session.notStarted"))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statsSection: some View {
        Section(L10n.t("dashboard.section.stats")) {
            LabeledContent(L10n.t("dashboard.detections"), value: "\(observations.count)")
            LabeledContent(L10n.t("dashboard.opportunities"), value: "\(opportunities)")
        }
    }

    private var budgetSection: some View {
        Section {
            LabeledContent(L10n.t("dashboard.budget.cap"),
                           value: Fmt.money(app.settings.monthlyBudgetEUR))
            // TODO(Phase 4/5): real usage tracking + local-only fallback
            // when the SPEC §9 cap is exhausted.
            LabeledContent(L10n.t("dashboard.budget.spent"),
                           value: L10n.t("common.notAvailable"))
        } header: {
            Text(L10n.t("dashboard.section.budget"))
        } footer: {
            Text(L10n.t("dashboard.budget.trackingTodo"))
        }
    }
}
