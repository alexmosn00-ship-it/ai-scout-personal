import SwiftData
import SwiftUI

/// SPEC §10 Settings: notification thresholds (§8), API budget (§9),
/// AI processing mode, voice, marketplace preferences, device connection,
/// and local-data controls (§11). Everything persists via the SwiftData
/// `AppSettings` row; SwiftData autosaves on change.
struct SettingsView: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var bluetooth: BluetoothService
    @Environment(\.modelContext) private var context

    @State private var confirmDeleteAll = false

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                // SPEC §8 — notification thresholds (EUR).
                Section(L10n.t("settings.thresholds")) {
                    Stepper(value: $settings.ignoreBelowNetProfit, in: 0...50, step: 0.5) {
                        LabeledContent(L10n.t("settings.thresholds.ignore"),
                                       value: Fmt.money(settings.ignoreBelowNetProfit))
                    }
                    Stepper(value: $settings.lowPriorityMaxNetProfit, in: 0...100, step: 0.5) {
                        LabeledContent(L10n.t("settings.thresholds.notify"),
                                       value: Fmt.money(settings.lowPriorityMaxNetProfit))
                    }
                    Stepper(value: $settings.highPriorityROIPercent, in: 0...500, step: 5) {
                        LabeledContent(L10n.t("settings.thresholds.roi"),
                                       value: Fmt.percent(settings.highPriorityROIPercent))
                    }
                    Stepper(value: $settings.uncertainIdentificationConfidence,
                            in: 0...1, step: 0.05) {
                        LabeledContent(L10n.t("settings.thresholds.uncertain"),
                                       value: Fmt.percent(
                                           settings.uncertainIdentificationConfidence * 100))
                    }
                }

                // SPEC §9 — monthly API budget cap.
                Section(L10n.t("settings.budget")) {
                    Stepper(value: $settings.monthlyBudgetEUR, in: 0...20, step: 0.5) {
                        LabeledContent(L10n.t("settings.budget.monthly"),
                                       value: Fmt.money(settings.monthlyBudgetEUR))
                    }
                }

                // SPEC §4/§9 — AI processing mode.
                Section(L10n.t("settings.ai")) {
                    Picker(L10n.t("settings.ai"), selection: $settings.aiMode) {
                        ForEach(AIMode.allCases, id: \.self) { mode in
                            Text(L10n.t(mode.localizedKey)).tag(mode)
                        }
                    }
                }

                // SPEC §7 — voice notifications.
                Section(L10n.t("settings.voice")) {
                    Toggle(L10n.t("settings.voice.enabled"), isOn: $settings.voiceEnabled)
                }

                // SPEC §5 — marketplace preferences.
                Section(L10n.t("settings.marketplaces")) {
                    Toggle(L10n.t("settings.marketplaces.ebay"),
                           isOn: $settings.marketplaceEbayEnabled)
                    Toggle(L10n.t("settings.marketplaces.bricklink"),
                           isOn: $settings.marketplaceBricklinkEnabled)
                    Toggle(L10n.t("settings.marketplaces.cardmarket"),
                           isOn: $settings.marketplaceCardmarketEnabled)
                }

                // SPEC §10 — device connection.
                Section(L10n.t("settings.device")) {
                    LabeledContent(L10n.t("dashboard.connection"),
                                   value: L10n.t(bluetooth.state.localizedKey))
                    if let battery = bluetooth.deviceInfo.batteryPercent {
                        LabeledContent(L10n.t("dashboard.battery"), value: "\(battery) %")
                    }
                    Button(L10n.t("settings.device.connect")) {
                        bluetooth.startScan()
                    }
                    Button(L10n.t("settings.device.disconnect"), role: .destructive) {
                        bluetooth.disconnect()
                    }
                }

                // SPEC §11 — local data controls.
                Section(L10n.t("settings.data")) {
                    Button(L10n.t("settings.data.deleteAll"), role: .destructive) {
                        confirmDeleteAll = true
                    }
                }
            }
            .navigationTitle(L10n.t("tab.settings"))
            .confirmationDialog(L10n.t("settings.data.deleteAll.confirm"),
                                isPresented: $confirmDeleteAll,
                                titleVisibility: .visible) {
                Button(L10n.t("settings.data.deleteAll"), role: .destructive) {
                    do {
                        try DataCleanup.deleteAllHistory(in: context, imageCache: app.imageCache)
                    } catch {
                        // Personal app: nothing to recover into, keep silent.
                    }
                    app.discardCurrentSession()
                }
                Button(L10n.t("common.cancel"), role: .cancel) {}
            }
        }
    }
}
