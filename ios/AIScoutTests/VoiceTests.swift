import XCTest
import UIKit
@testable import AIScout

/// Phase 7: Russian voice commands and spoken announcements.
final class VoiceCommandParserTests: XCTestCase {
    func testCommands() {
        XCTAssertEqual(VoiceCommandParser.parse("Сохрани это"), .save)
        XCTAssertEqual(VoiceCommandParser.parse("пропусти"), .ignore)
        XCTAssertEqual(VoiceCommandParser.parse("Что это такое?"), .analyze)
        XCTAssertEqual(VoiceCommandParser.parse("повтори"), .repeatLast)
        XCTAssertEqual(VoiceCommandParser.parse("пауза"), .pauseScanning)
        XCTAssertEqual(VoiceCommandParser.parse("продолжай"), .resumeScanning)
        XCTAssertNil(VoiceCommandParser.parse("привет"))
        XCTAssertNil(VoiceCommandParser.parse("   "))
    }

    func testPrices() {
        XCTAssertEqual(VoiceCommandParser.parse("цена 15 евро"), .setPrice(15))
        XCTAssertEqual(VoiceCommandParser.parse("цена 12,5"), .setPrice(12.5))
        XCTAssertEqual(VoiceCommandParser.parse("цена пятнадцать"), .setPrice(15))
        XCTAssertEqual(VoiceCommandParser.parse("стоит сто двадцать"), .setPrice(120))
        XCTAssertEqual(VoiceCommandParser.parse("за двадцать пять"), .setPrice(25))
    }

    func testShortStemsDoNotMatchInsideWords() {
        // "сто" must not be read out of "стоит".
        XCTAssertNil(VoiceCommandParser.number(in: "стоит"))
        XCTAssertEqual(VoiceCommandParser.number(in: "двадцати"), 20)
    }
}

final class AnnouncerTests: XCTestCase {
    func testWhatIsSpoken() {
        XCTAssertTrue(Announcer.shouldSpeak(.notify))
        XCTAssertTrue(Announcer.shouldSpeak(.highPriority))
        XCTAssertTrue(Announcer.shouldSpeak(.inspectCloser))
        XCTAssertFalse(Announcer.shouldSpeak(.lowPriority))
        XCTAssertFalse(Announcer.shouldSpeak(.ignore))
        XCTAssertFalse(Announcer.shouldSpeak(nil))
    }

    func testDedupKeyPrefersStrongIdentity() {
        XCTAssertEqual(Announcer.dedupKey(gtin: "123", sku: "x", brand: nil, model: nil, perceptualHash: 1), "gtin:123")
        XCTAssertEqual(Announcer.dedupKey(gtin: nil, sku: nil, brand: "Canon", model: "AE-1", perceptualHash: 1),
                       "bm:canon|ae-1")
        XCTAssertEqual(Announcer.dedupKey(gtin: nil, sku: nil, brand: nil, model: nil, perceptualHash: 7), "hash:7")
    }

    func testTextContainsTheNumbers() {
        let text = Announcer.text(for: .init(priority: .highPriority, name: "Canon AE-1", categoryName: nil,
                                             resale: 80, netProfit: 52, roiPercent: 260,
                                             maxPurchasePrice: nil, isUncertainPrice: true))
        XCTAssertTrue(text.contains("Canon AE-1"))
        XCTAssertTrue(text.contains("80"))
        XCTAssertTrue(text.contains("52"))
        XCTAssertTrue(text.contains("260"))
        XCTAssertTrue(text.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil, "spoken in Russian")
    }

    func testUnknownPurchaseSaysMaxPrice() {
        let text = Announcer.text(for: .init(priority: .notify, name: nil, categoryName: "часы",
                                             resale: 60, netProfit: nil, roiPercent: nil,
                                             maxPurchasePrice: 33, isUncertainPrice: false))
        XCTAssertTrue(text.contains("часы"))
        XCTAssertTrue(text.contains("33"))
    }
}

/// End-to-end pipeline on the in-memory store: no network, no keys —
/// the local-only path must still produce an answer (SPEC §3).
@MainActor
final class OpportunityPipelineTests: XCTestCase {
    func testManualCaptureWithoutPriceStillAnswers() async throws {
        let speech = SilentSpeech()
        let app = AppEnvironment(inMemory: true, speech: speech)
        defer { try? app.imageCache.removeAll() }
        let frame = CapturedImage(data: UIImage(cgImage: SyntheticImage.checkerboard(size: 256, cell: 8)).pngData()!,
                                  source: .manual, capturedAt: Date())
        let outcome = await app.ingest(frame)
        guard case let .kept(observation, _) = outcome else {
            return XCTFail("sharp manual frame must be kept, got \(outcome)")
        }
        XCTAssertNotNil(observation.identification)
        XCTAssertEqual(speech.spoken.count, 1, "a deliberate capture always gets a spoken answer")
    }

    func testSaveAndIgnoreCommandsNeedAnAnnouncement() {
        let speech = SilentSpeech()
        let app = AppEnvironment(inMemory: true, speech: speech)
        app.handle(.save)
        XCTAssertEqual(speech.spoken, [L10n.t("voice.nothingToSave")])
    }

    /// No marketplace keys yet (eBay developer account under review): the
    /// item must keep waiting so it is priced once keys are saved.
    func testItemWithoutMarketplaceKeysStaysWaitingForPrice() async throws {
        let speech = SilentSpeech()
        let app = AppEnvironment(inMemory: true, credentials: NoCredentials(), speech: speech)
        defer { try? app.imageCache.removeAll() }
        let context = app.container.mainContext
        var draft = IdentificationDraft()
        draft.gtin = "4006381333931"
        draft.confidence = 0.9
        let identification = ProductIdentification(draft: draft)
        let observation = ProductObservation(source: .manual)
        context.insert(identification)
        context.insert(observation)
        observation.identification = identification
        observation.isPricePending = true
        try context.save()

        await app.pipeline.retryPending()

        XCTAssertTrue(observation.isPricePending)
        XCTAssertNil(observation.priceEstimate)
        XCTAssertTrue(speech.spoken.isEmpty, "a re-check without a price must not repeat the answer")
    }

    func testPauseAndResumeToggleScanning() {
        let app = AppEnvironment(inMemory: true)
        app.handle(.resumeScanning)
        XCTAssertTrue(app.isScanning)
        app.handle(.pauseScanning)
        XCTAssertFalse(app.isScanning)
    }
}

private final class NoCredentials: CredentialProviding {
    func value(for key: CredentialKey) -> String? { nil }
}
