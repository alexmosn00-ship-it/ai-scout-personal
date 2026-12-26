import Foundation
import XCTest
@testable import AIScout

/// Verifies the single-Russian-strings approach: every referenced key
/// resolves (through the app bundle) to a non-empty Russian string.
/// The app's development language is `ru`, so this holds on any simulator
/// language.
final class LocalizationTests: XCTestCase {
    private var appBundle: Bundle { Bundle(for: AppEnvironment.self) }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, bundle: appBundle, comment: "")
    }

    /// Representative keys from every screen and enum mapping.
    private let sampledKeys = [
        // Tabs
        "tab.dashboard", "tab.scanning", "tab.discoveries", "tab.settings",
        // Dashboard
        "dashboard.title", "dashboard.section.device", "dashboard.connection",
        "dashboard.battery", "dashboard.capture", "dashboard.capture.off",
        "dashboard.capture.on",
        "dashboard.session.notStarted", "dashboard.session.startedAt",
        "dashboard.session.observations", "dashboard.detections",
        "dashboard.opportunities", "dashboard.budget.cap",
        "dashboard.budget.spent", "dashboard.budget.exhausted",
        // Live scanning
        "scanning.state", "scanning.toggle", "scanning.actions",
        "scanning.capture", "scanning.endSession", "scanning.captureNote",
        "scanning.recent", "scanning.empty", "scanning.lastFrame",
        // Frame filter verdicts
        "frame.keep", "frame.rejectedBlurry", "frame.rejectedDuplicate",
        "frame.rejectedNoSignal",
        // Live scanning — Phase 3 dev hook (photo picker)
        "scanning.devTest.section", "scanning.devTest.pick",
        "scanning.devTest.note", "scanning.devTest.processing",
        "scanning.devTest.error", "scanning.devTest.quality",
        "scanning.devTest.quality.usable", "scanning.devTest.quality.tooBlurry",
        "scanning.devTest.skipped", "scanning.devTest.ocr",
        "scanning.devTest.barcodes", "scanning.devTest.nothing",
        "scanning.devTest.hash",
        // Discoveries
        "discoveries.title", "discoveries.empty", "discoveries.unidentified",
        "discoveries.noEstimate", "discoveries.purchaseUnknown",
        "discoveries.profit", "discoveries.roi", "discoveries.confidence",
        // Settings
        "settings.thresholds", "settings.thresholds.ignore",
        "settings.thresholds.notify", "settings.thresholds.roi",
        "settings.thresholds.uncertain", "settings.budget",
        "settings.budget.monthly", "settings.ai", "settings.ai.localOnly",
        "settings.ai.hybrid", "settings.voice", "settings.voice.enabled",
        "settings.marketplaces", "settings.marketplaces.ebay",
        "settings.marketplaces.bricklink", "settings.marketplaces.cardmarket",
        "settings.device", "settings.device.connect",
        "settings.device.disconnect", "settings.data",
        "settings.data.deleteAll", "settings.data.deleteAll.confirm",
        // Common
        "common.notAvailable", "common.cancel",
        // Connection states
        "conn.idle", "conn.ready", "conn.scanning", "conn.connecting",
        "conn.connected", "conn.disconnected", "conn.poweredOff",
        "conn.unsupported", "conn.unauthorized",
        // Recommendations
        "rec.pending", "rec.ignore", "rec.lowPriority", "rec.notify",
        "rec.highPriority", "rec.inspectCloser",
        // Price evidence + sources
        "evidence.activeListing", "evidence.sold", "evidence.estimated",
        "source.manual", "source.bleAIPhoto", "source.rtspFrame",
        "source.wifiSyncedPhoto",
    ]

    func testAllSampledKeysResolve() {
        for key in sampledKeys {
            let value = localized(key)
            XCTAssertNotEqual(value, key,
                              "Missing Russian string for key '\(key)' — add it to AIScout/Resources/ru.lproj/Localizable.strings")
            XCTAssertFalse(value.isEmpty, "Empty value for key '\(key)'")
        }
    }

    func testUserFacingStringsAreRussian() {
        // AGENTS.md: user-facing text must be Russian.
        XCTAssertTrue(containsCyrillic(localized("tab.dashboard")))
        XCTAssertTrue(containsCyrillic(localized("evidence.sold")))
        XCTAssertTrue(containsCyrillic(localized("rec.inspectCloser")))
    }

    /// Keys built from enum cases or used by the Phase 4–7 pipeline.
    func testPipelineKeysResolve() {
        var keys = ProductCategory.allCases.map { "category.\($0.rawValue)" }
        keys += RiskLevel.allCases.map { "risk.level.\($0.rawValue)" }
        keys += IdentificationEngine.allCases.map { "engine.\($0.rawValue)" }
        keys += UserDecision.allCases.map { "decision.\($0.rawValue)" }
        keys += CaptureMode.allCases.map(\.localizedKey)
        keys += PriceSourceMode.allCases.map(\.localizedKey)
        keys += PriceSourceMode.allCases.map { "priceSource.footer.\($0.rawValue)" }
        keys += ["priceSource", "settings.ai.priceSearch", "voice.aiEstimate"]
        keys += CredentialKey.allCases.map { "key.\($0.rawValue)" }
        keys += ["risk.identification", "risk.askingPrices", "risk.noComparables",
                 "risk.fewComparables", "risk.spread",
                 "voice.unknownItem", "voice.notify", "voice.highPriority", "voice.inspectCloser",
                 "voice.resale", "voice.profit", "voice.profitRoi", "voice.maxPurchase",
                 "voice.askingPrices", "voice.euros", "voice.manual.lowValue", "voice.manual.noPrice",
                 "voice.manual.unknown", "voice.blurry", "voice.noGlasses", "voice.saved",
                 "voice.ignored", "voice.paused", "voice.resumed", "voice.priceSet",
                 "voice.nothingToSave", "voice.noPermission", "voice.notUnderstood",
                 "scanning.live.manualJoin", "scanning.syncResult", "detail.pricePending",
                 "discoveries.maxPurchase", "dashboard.capture.periodic"]
        for key in keys {
            XCTAssertNotEqual(localized(key), key, "Missing Russian string for key '\(key)'")
        }
        // Format strings must keep their placeholders.
        XCTAssertTrue(localized("voice.profitRoi").contains("%ld"))
        XCTAssertTrue(localized("voice.euros").contains("%ld"))
        XCTAssertTrue(containsCyrillic(localized("voice.notify")))
    }

    private func containsCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0410...0x04FF).contains($0.value) }
    }
}
