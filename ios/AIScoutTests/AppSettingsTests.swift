import SwiftData
import XCTest
@testable import AIScout

/// Settings persistence: singleton fetch-or-create, mutation durability
/// across contexts, and the SPEC §11 delete-history control.
final class AppSettingsTests: XCTestCase {
    private var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema([
            ProductObservation.self,
            ProductIdentification.self,
            PriceEstimate.self,
            ScanSession.self,
            AppSettings.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [configuration])
    }

    // MARK: Singleton row

    func testFetchOrCreateIsSingleton() throws {
        let context = ModelContext(container)
        let first = AppSettings.fetchOrCreate(in: context)
        try context.save()

        let second = AppSettings.fetchOrCreate(in: context)
        XCTAssertTrue(first === second)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppSettings>()).count, 1)
    }

    func testFetchOrCreateSeedsSpecDefaults() throws {
        let context = ModelContext(container)
        let settings = AppSettings.fetchOrCreate(in: context)
        try context.save()

        XCTAssertEqual(settings.thresholds, OpportunityThresholds()) // SPEC §8
        XCTAssertEqual(settings.monthlyBudgetEUR, 5)                 // SPEC §9
        XCTAssertEqual(settings.aiMode, .hybrid)
        XCTAssertEqual(settings.priceSourceMode, .combined)
    }

    // MARK: Persistence

    func testSettingsChangesPersistAcrossContexts() throws {
        let context = ModelContext(container)
        let settings = AppSettings.fetchOrCreate(in: context)
        settings.ignoreBelowNetProfit = 10
        settings.lowPriorityMaxNetProfit = 25
        settings.highPriorityROIPercent = 80
        settings.monthlyBudgetEUR = 3
        settings.aiMode = .localOnly
        settings.voiceEnabled = false
        settings.marketplaceBricklinkEnabled = true
        try context.save()

        let fresh = ModelContext(container)
        let reloaded = try XCTUnwrap(try fresh.fetch(FetchDescriptor<AppSettings>()).first)
        XCTAssertEqual(reloaded.ignoreBelowNetProfit, 10)
        XCTAssertEqual(reloaded.lowPriorityMaxNetProfit, 25)
        XCTAssertEqual(reloaded.highPriorityROIPercent, 80)
        XCTAssertEqual(reloaded.monthlyBudgetEUR, 3)
        XCTAssertEqual(reloaded.aiMode, .localOnly)
        XCTAssertFalse(reloaded.voiceEnabled)
        XCTAssertTrue(reloaded.marketplaceBricklinkEnabled)
    }

    func testThresholdsSnapshotWritesBack() {
        let settings = AppSettings()
        var tuned = OpportunityThresholds()
        tuned.ignoreBelowNetProfit = 8
        tuned.uncertainIdentificationConfidence = 0.75
        settings.thresholds = tuned

        XCTAssertEqual(settings.ignoreBelowNetProfit, 8)
        XCTAssertEqual(settings.uncertainIdentificationConfidence, 0.75)
        XCTAssertEqual(settings.thresholds, tuned)
    }

    // MARK: History deletion (SPEC §11)

    func testDeleteAllHistoryRemovesObservationsAndSessionsButKeepsSettings() throws {
        let context = ModelContext(container)
        _ = AppSettings.fetchOrCreate(in: context)

        let session = ScanSession()
        context.insert(session)
        for source in [CaptureSource.manual, .bleAIPhoto, .rtspFrame] {
            let observation = ProductObservation(source: source, session: session)
            let identification = ProductIdentification(productName: "X", confidence: 0.9)
            let price = PriceEstimate(expectedResalePrice: 10,
                                       purchasePrice: 4,
                                       evidenceKind: .soldPrice)
            observation.identification = identification
            observation.priceEstimate = price
            context.insert(observation)
            context.insert(identification)
            context.insert(price)
        }
        context.insert(ProductObservation(source: .manual)) // orphan, no session
        try context.save()

        // Everything really is persisted before the cleanup runs.
        XCTAssertEqual(try context.fetch(FetchDescriptor<ProductObservation>()).count, 4)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ProductIdentification>()).count, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PriceEstimate>()).count, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ScanSession>()).count, 1)

        let cache = ImageCache(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("AIScoutTests-\(UUID().uuidString)", isDirectory: true))
        _ = try cache.store(Data([0xFF, 0xD8, 0xFF]), id: UUID())
        XCTAssertEqual(cache.fileCount(), 1)

        try DataCleanup.deleteAllHistory(in: context, imageCache: cache)

        XCTAssertEqual(cache.fileCount(), 0, "Cached image files must be deleted too (SPEC §11)")
        XCTAssertEqual(try context.fetch(FetchDescriptor<ProductObservation>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ScanSession>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ProductIdentification>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PriceEstimate>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AppSettings>()).count, 1)
    }
}
