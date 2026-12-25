import Foundation
import SwiftData

/// How an image/frame entered the app. Mirrors the two-tier capture from
/// Phase 1 research (docs/RESEARCH-CY03.md §4): RTSP live stream (primary),
/// low-res BLE "AI photo" (fallback), full-res Wi-Fi sync (high detail).
enum CaptureSource: String, Codable, CaseIterable {
    /// Low-res (~320×180) BLE "AI photo" — lightweight triage only.
    case bleAIPhoto
    /// Frame from the Wi-Fi RTSP live stream (Phase 3, MobileVLCKit seam).
    case rtspFrame
    /// Full-res photo synced over the glasses Wi-Fi HTTP server.
    case wifiSyncedPhoto
    /// User-triggered capture from the app.
    case manual
}

/// SPEC §8 recommendation ladder (order = increasing attention).
enum OpportunityPriority: String, Codable, CaseIterable {
    case ignore
    case lowPriority
    case notify
    case highPriority
    /// Uncertain identification: ask the user to inspect closer.
    case inspectCloser
}

/// SPEC §8: the user can override automatic recommendations.
enum UserDecision: String, Codable, CaseIterable {
    case saved
    case ignored
}

/// One captured detection event from the glasses (SPEC §3).
/// An observation may later receive an identification and a price estimate;
/// until then it is a pending record with no recommendation.
@Model
final class ProductObservation {
    var id: UUID
    var capturedAt: Date
    var sourceRaw: String
    /// On-device relative path of the cached image (never a remote URL).
    /// SPEC §11 privacy: photos stay local and are deletable via DataCleanup.
    var imageReference: String?
    /// Snapshot of the SPEC §8 decision (see `updateRecommendation`).
    var recommendationRaw: String?
    /// SPEC §8: user override of the automatic recommendation.
    var userDecisionRaw: String?
    /// Duplicate-notification guard (SPEC §8): set once the user was alerted.
    var notifiedAt: Date?

    // MARK: Level 1 local processing output (SPEC §4) — input for Phase 4

    /// aHash of the kept frame (`UInt64` bit pattern stored as `Int64`).
    var perceptualHash: Int64?
    /// OCR text in reading order (`ImageProcessingResult.joinedText`);
    /// nil when nothing readable was found.
    var recognizedText: String?
    /// Decoded barcode/QR payloads (EAN, UPC, …) for product lookup.
    var barcodePayloads: [String] = []

    var session: ScanSession?

    @Relationship(deleteRule: .cascade, inverse: \ProductIdentification.observation)
    var identification: ProductIdentification?

    @Relationship(deleteRule: .cascade, inverse: \PriceEstimate.observation)
    var priceEstimate: PriceEstimate?

    // MARK: Typed accessors (raw storage is String for Codable enums)

    var source: CaptureSource {
        get { CaptureSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var recommendation: OpportunityPriority? {
        get { recommendationRaw.flatMap(OpportunityPriority.init(rawValue:)) }
        set { recommendationRaw = newValue?.rawValue }
    }

    var userDecision: UserDecision? {
        get { userDecisionRaw.flatMap(UserDecision.init(rawValue:)) }
        set { userDecisionRaw = newValue?.rawValue }
    }

    init(id: UUID = UUID(),
         capturedAt: Date = Date(),
         source: CaptureSource,
         imageReference: String? = nil,
         session: ScanSession? = nil) {
        self.id = id
        self.capturedAt = capturedAt
        self.sourceRaw = source.rawValue
        self.imageReference = imageReference
        self.session = session
        self.recommendationRaw = nil
        self.userDecisionRaw = nil
        self.notifiedAt = nil
        self.perceptualHash = nil
        self.recognizedText = nil
        self.barcodePayloads = []
        self.identification = nil
        self.priceEstimate = nil
    }

    /// Recomputes and stores the SPEC §8 decision snapshot from the current
    /// identification + price data. Called by Phase 4–6 logic once those
    /// are filled in; clears the snapshot while no price data exists.
    func updateRecommendation(thresholds: OpportunityThresholds) {
        guard let price = priceEstimate, let profit = price.netProfit else {
            recommendationRaw = nil
            return
        }
        recommendationRaw = OpportunityEvaluator
            .evaluate(netProfit: profit,
                      roiPercent: price.roiPercent,
                      identificationConfidence: identification?.confidence,
                      thresholds: thresholds)
            .rawValue
    }
}
