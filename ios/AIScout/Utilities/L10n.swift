import Foundation

/// Single point for user-facing strings (Russian — AGENTS.md).
/// Keys live in `Resources/ru.lproj/Localizable.strings`. The project's
/// development language is Russian, so the app shows Russian on any device
/// language. Keep code keys and the strings file in sync —
/// `LocalizationTests` verifies representative coverage.
enum L10n {
    static func t(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }
}

// MARK: - Localization keys per domain enum
// (kept together so key renames stay in one place)

extension GlassesConnectionState {
    var localizedKey: String {
        switch self {
        case .idle: return "conn.idle"
        case .ready: return "conn.ready"
        case .scanning: return "conn.scanning"
        case .connecting: return "conn.connecting"
        case .connected: return "conn.connected"
        case .disconnected: return "conn.disconnected"
        case .poweredOff: return "conn.poweredOff"
        case .unsupported: return "conn.unsupported"
        case .unauthorized: return "conn.unauthorized"
        }
    }
}

extension OpportunityPriority {
    var localizedKey: String {
        switch self {
        case .ignore: return "rec.ignore"
        case .lowPriority: return "rec.lowPriority"
        case .notify: return "rec.notify"
        case .highPriority: return "rec.highPriority"
        case .inspectCloser: return "rec.inspectCloser"
        }
    }
}

extension PriceEvidenceKind {
    var localizedKey: String {
        switch self {
        case .activeListing: return "evidence.activeListing"
        case .soldPrice: return "evidence.sold"
        case .estimatedValue: return "evidence.estimated"
        }
    }
}

extension CaptureSource {
    var localizedKey: String {
        switch self {
        case .manual: return "source.manual"
        case .bleAIPhoto: return "source.bleAIPhoto"
        case .rtspFrame: return "source.rtspFrame"
        case .wifiSyncedPhoto: return "source.wifiSyncedPhoto"
        }
    }
}

extension AIMode {
    var localizedKey: String {
        switch self {
        case .localOnly: return "settings.ai.localOnly"
        case .hybrid: return "settings.ai.hybrid"
        }
    }
}

extension PriceSourceMode {
    var localizedKey: String {
        switch self {
        case .marketplacesOnly: return "priceSource.marketplacesOnly"
        case .openAIOnly: return "priceSource.openAIOnly"
        case .combined: return "priceSource.combined"
        }
    }
}

extension FrameDecision {
    var localizedKey: String {
        switch self {
        case .keep: return "frame.keep"
        case .rejectedBlurry: return "frame.rejectedBlurry"
        case .rejectedDuplicate: return "frame.rejectedDuplicate"
        case .rejectedNoSignal: return "frame.rejectedNoSignal"
        }
    }
}

extension CaptureMode {
    var localizedKey: String {
        switch self {
        case .liveStream: return "capture.liveStream"
        case .blePhoto: return "capture.blePhoto"
        }
    }
}
