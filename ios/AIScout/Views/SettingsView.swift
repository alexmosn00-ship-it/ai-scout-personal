import SwiftData
import SwiftUI

/// SPEC §10 Settings: notification thresholds (§8), API budget (§9),
/// AI processing mode, capture source, voice, marketplaces + API keys +
/// selling costs, device connection, and local-data controls (§11).
/// Settings persist via the SwiftData `AppSettings` row; API keys go to
/// the Keychain (never to the database, source code or Git).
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

                // SPEC §9 — monthly API budget cap + cloud model.
                Section {
                    Stepper(value: $settings.monthlyBudgetEUR, in: 0...20, step: 0.5) {
                        LabeledContent(L10n.t("settings.budget.monthly"),
                                       value: Fmt.money(settings.monthlyBudgetEUR))
                    }
                    LabeledContent(L10n.t("dashboard.budget.spent"),
                                   value: Fmt.money(app.pipeline.monthSpend()))
                    Picker(L10n.t("settings.ai"), selection: $settings.aiMode) {
                        ForEach(AIMode.allCases, id: \.self) { mode in
                            Text(L10n.t(mode.localizedKey)).tag(mode)
                        }
                    }
                    Stepper(value: $settings.cloudCheckValueThresholdEUR, in: 20...1000, step: 10) {
                        LabeledContent(L10n.t("settings.ai.valueCheck"),
                                       value: Fmt.money(settings.cloudCheckValueThresholdEUR))
                    }
                    NavigationLink(L10n.t("settings.ai.advanced")) {
                        CloudModelSettings(settings: settings)
                    }
                } header: {
                    Text(L10n.t("settings.budget"))
                } footer: {
                    Text(L10n.t("settings.budget.footer"))
                }

                // SPEC §2 — capture source.
                Section {
                    Picker(L10n.t("settings.capture.mode"), selection: $settings.captureMode) {
                        ForEach(CaptureMode.allCases, id: \.self) { mode in
                            Text(L10n.t(mode.localizedKey)).tag(mode)
                        }
                    }
                } header: {
                    Text(L10n.t("settings.capture"))
                } footer: {
                    Text(L10n.t("settings.capture.footer"))
                }

                // SPEC §7 — voice.
                Section(L10n.t("settings.voice")) {
                    Toggle(L10n.t("settings.voice.enabled"), isOn: $settings.voiceEnabled)
                    Toggle(L10n.t("settings.voice.commands"), isOn: $settings.voiceCommandsEnabled)
                }

                // SPEC §5/§6 — marketplaces, keys, selling costs.
                Section {
                    Picker(L10n.t("priceSource"), selection: $settings.priceSourceMode) {
                        ForEach(PriceSourceMode.allCases, id: \.self) { mode in
                            Text(L10n.t(mode.localizedKey)).tag(mode)
                        }
                    }
                    Toggle(L10n.t("settings.marketplaces.ebay"),
                           isOn: $settings.marketplaceEbayEnabled)
                    Toggle(L10n.t("settings.marketplaces.bricklink"),
                           isOn: $settings.marketplaceBricklinkEnabled)
                    Toggle(L10n.t("settings.marketplaces.cardmarket"),
                           isOn: $settings.marketplaceCardmarketEnabled)
                        .disabled(true)
                    NavigationLink(L10n.t("settings.keys")) {
                        APIKeysView()
                    }
                    NavigationLink(L10n.t("settings.costs")) {
                        CostSettings(settings: settings)
                    }
                } header: {
                    Text(L10n.t("settings.marketplaces"))
                } footer: {
                    Text(L10n.t("priceSource.footer." + settings.priceSourceMode.rawValue)
                         + "\n\n" + L10n.t("settings.marketplaces.footer"))
                }

                // SPEC §10 — device connection.
                Section(L10n.t("settings.device")) {
                    LabeledContent(L10n.t("dashboard.connection"),
                                   value: L10n.t(bluetooth.state.localizedKey))
                    if let battery = bluetooth.deviceInfo.batteryPercent {
                        LabeledContent(L10n.t("dashboard.battery"), value: "\(battery) %")
                    }
                    if let project = bluetooth.deviceInfo.project {
                        LabeledContent(L10n.t("settings.device.model"), value: project)
                    }
                    if let firmware = bluetooth.deviceInfo.firmwareVersion {
                        LabeledContent(L10n.t("settings.device.firmware"), value: firmware)
                    }
                    Button(L10n.t("settings.device.connect")) {
                        bluetooth.startScan()
                    }
                    Button(L10n.t("settings.device.disconnect"), role: .destructive) {
                        bluetooth.disconnect()
                    }
                    NavigationLink(L10n.t("glassesLog.title")) {
                        GlassesLogView()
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

/// API keys, stored in the Keychain only (SPEC §9).
struct APIKeysView: View {
    @EnvironmentObject private var app: AppEnvironment
    private let store = CredentialStore()
    @State private var values: [CredentialKey: String] = [:]
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                field(.openAIKey)
            } header: {
                Text("OpenAI")
            } footer: {
                Text(L10n.t("settings.keys.openai.footer"))
            }
            Section {
                field(.ebayClientID)
                field(.ebayClientSecret)
            } header: {
                Text("eBay")
            } footer: {
                Text(L10n.t("settings.keys.ebay.footer"))
            }
            Section {
                field(.brickLinkConsumerKey)
                field(.brickLinkConsumerSecret)
                field(.brickLinkToken)
                field(.brickLinkTokenSecret)
            } header: {
                Text("BrickLink")
            } footer: {
                Text(L10n.t("settings.keys.bricklink.footer"))
            }
            Section {
                Button(L10n.t("settings.keys.save")) {
                    for (key, value) in values { store.set(value, for: key) }
                    saved = true
                    // Price items that were waiting for these keys.
                    Task { await app.pipeline.retryPending() }
                }
                if saved {
                    Text(L10n.t("settings.keys.saved")).foregroundStyle(.green)
                }
            }
        }
        .navigationTitle(L10n.t("settings.keys"))
        .onAppear {
            for key in CredentialKey.allCases {
                values[key] = store.value(for: key) ?? ""
            }
        }
    }

    private func field(_ key: CredentialKey) -> some View {
        SecureField(L10n.t("key.\(key.rawValue)"), text: Binding(
            get: { values[key] ?? "" },
            set: { values[key] = $0; saved = false }))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

/// Selling costs per marketplace (SPEC §6, DECISIONS D-14).
struct CostSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section("eBay") {
                Stepper(value: $settings.ebayFeePercent, in: 0...30, step: 0.5) {
                    LabeledContent(L10n.t("settings.costs.feePercent"),
                                   value: Fmt.percent(settings.ebayFeePercent))
                }
                Stepper(value: $settings.ebayFixedFee, in: 0...5, step: 0.05) {
                    LabeledContent(L10n.t("settings.costs.fixedFee"), value: Fmt.money(settings.ebayFixedFee))
                }
                TextField("EBAY_DE", text: $settings.ebayMarketplaceID)
                    .textInputAutocapitalization(.characters)
            }
            Section("BrickLink") {
                Stepper(value: $settings.brickLinkFeePercent, in: 0...30, step: 0.5) {
                    LabeledContent(L10n.t("settings.costs.feePercent"),
                                   value: Fmt.percent(settings.brickLinkFeePercent))
                }
            }
            Section(L10n.t("settings.costs.common")) {
                Stepper(value: $settings.shippingCostEUR, in: 0...30, step: 0.5) {
                    LabeledContent(L10n.t("settings.costs.shipping"), value: Fmt.money(settings.shippingCostEUR))
                }
                Stepper(value: $settings.otherCostsEUR, in: 0...30, step: 0.5) {
                    LabeledContent(L10n.t("settings.costs.other"), value: Fmt.money(settings.otherCostsEUR))
                }
            }
        }
        .navigationTitle(L10n.t("settings.costs"))
    }
}

/// Cloud model and its prices (DECISIONS D-10).
struct CloudModelSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                TextField("gpt-4.1-mini", text: $settings.openAIModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Stepper(value: $settings.openAIInputPricePerMillion, in: 0...20, step: 0.05) {
                    LabeledContent(L10n.t("settings.ai.priceIn"),
                                   value: Fmt.money(settings.openAIInputPricePerMillion))
                }
                Stepper(value: $settings.openAIOutputPricePerMillion, in: 0...50, step: 0.1) {
                    LabeledContent(L10n.t("settings.ai.priceOut"),
                                   value: Fmt.money(settings.openAIOutputPricePerMillion))
                }
                Stepper(value: $settings.openAIWebSearchPricePerCallEUR, in: 0...0.1, step: 0.001) {
                    LabeledContent(L10n.t("settings.ai.priceSearch"),
                                   value: String(format: "%.3f €", settings.openAIWebSearchPricePerCallEUR))
                }
            } footer: {
                Text(L10n.t("settings.ai.advanced.footer"))
            }
        }
        .navigationTitle(L10n.t("settings.ai.advanced"))
    }
}
