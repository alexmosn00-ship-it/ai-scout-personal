import SwiftData
import XCTest
@testable import AIScout

/// SwiftData model round-trips, cascade deletes, price-evidence rules and
/// the recommendation snapshot — all against an in-memory store.
final class ModelsRoundTripTests: XCTestCase {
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

    private func freshContext() -> ModelContext {
        ModelContext(container)
    }

    private func fetchAll<T: PersistentModel>(_ type: T.Type,
                                             in context: ModelContext) throws -> [T] {
        try context.fetch(FetchDescriptor<T>())
    }

    // MARK: Round-trip

    func testObservationRoundTrip() throws {
        let context = freshContext()
        let session = ScanSession()
        let observation = ProductObservation(
            id: UUID(),
            source: .rtspFrame,
            imageReference: "observations/abc.jpg",
            session: session)
        context.insert(session)
        context.insert(observation)
        try context.save()

        let fetched = try XCTUnwrap(
            try fetchAll(ProductObservation.self, in: freshContext())
                .first { $0.id == observation.id })
        XCTAssertEqual(fetched.source, .rtspFrame)
        XCTAssertEqual(fetched.imageReference, "observations/abc.jpg")
        XCTAssertEqual(fetched.session?.id, session.id)
        XCTAssertNil(fetched.recommendation)
        XCTAssertNil(fetched.userDecision)
        XCTAssertNil(fetched.notifiedAt)
    }

    func testIdentificationRoundTrip() throws {
        let context = freshContext()
        let observation = ProductObservation(source: .manual)
        let identification = ProductIdentification(
            category: "Консоли",
            brand: "Nintendo",
            productName: "Game Boy",
            model: "DMG-01",
            sku: "CGB-001",
            approximateAge: "1990s",
            condition: "хорошее",
            completeness: "без коробки",
            confidence: 0.9,
            engine: .localCoreML)
        observation.identification = identification
        context.insert(observation)
        context.insert(identification)
        try context.save()

        let fetched = try XCTUnwrap(
            try fetchAll(ProductIdentification.self, in: freshContext()).first)
        XCTAssertEqual(fetched.brand, "Nintendo")
        XCTAssertEqual(fetched.confidence, 0.9, accuracy: 0.0001)
        XCTAssertEqual(fetched.engine, .localCoreML)
        XCTAssertEqual(fetched.observation?.id, observation.id)
        XCTAssertEqual(fetched.displayName, "Nintendo Game Boy DMG-01")
    }

    // MARK: Cascade deletes

    func testDeletingSessionCascadesToObservationsAndChildren() throws {
        let context = freshContext()
        let session = ScanSession()
        context.insert(session)
        for _ in 0..<2 {
            let observation = ProductObservation(source: .manual, session: session)
            let identification = ProductIdentification(productName: "Item", confidence: 0.9)
            let price = PriceEstimate(expectedResalePrice: 25,
                                       purchasePrice: 10,
                                       evidenceKind: .soldPrice)
            observation.identification = identification
            observation.priceEstimate = price
            context.insert(observation)
            context.insert(identification)
            context.insert(price)
        }
        try context.save()

        context.delete(session)
        try context.save()

        let verify = freshContext()
        XCTAssertEqual(try fetchAll(ScanSession.self, in: verify).count, 0)
        XCTAssertEqual(try fetchAll(ProductObservation.self, in: verify).count, 0)
        XCTAssertEqual(try fetchAll(ProductIdentification.self, in: verify).count, 0)
        XCTAssertEqual(try fetchAll(PriceEstimate.self, in: verify).count, 0)
    }

    func testDeletingObservationCascadesToItsChildren() throws {
        let context = freshContext()
        let observation = ProductObservation(source: .bleAIPhoto)
        let identification = ProductIdentification(productName: "Lego set", confidence: 0.8)
        let price = PriceEstimate(expectedResalePrice: 40,
                                  purchasePrice: 15,
                                  evidenceKind: .activeListing)
        observation.identification = identification
        observation.priceEstimate = price
        context.insert(observation)
        context.insert(identification)
        context.insert(price)
        try context.save()

        // Children really were persisted before the delete.
        XCTAssertEqual(try fetchAll(ProductIdentification.self, in: context).count, 1)
        XCTAssertEqual(try fetchAll(PriceEstimate.self, in: context).count, 1)

        context.delete(observation)
        try context.save()

        let verify = freshContext()
        XCTAssertEqual(try fetchAll(ProductObservation.self, in: verify).count, 0)
        XCTAssertEqual(try fetchAll(ProductIdentification.self, in: verify).count, 0)
        XCTAssertEqual(try fetchAll(PriceEstimate.self, in: verify).count, 0)
    }

    // MARK: Recommendation snapshot (SPEC §8 applied through the model)

    func testRecommendationSnapshotHighPriority() throws {
        let context = freshContext()
        let observation = ProductObservation(source: .manual)
        let identification = ProductIdentification(brand: "Nintendo",
                                                    productName: "Game Boy",
                                                    confidence: 0.9)
        // 60 − 20 − 3 = 37 € profit; ROI = 185 % → high priority.
        let price = PriceEstimate(expectedResalePrice: 60,
                                   purchasePrice: 20,
                                   marketplaceFees: 3,
                                   evidenceKind: .soldPrice)
        observation.identification = identification
        observation.priceEstimate = price
        context.insert(observation)
        context.insert(identification)
        context.insert(price)

        observation.updateRecommendation(thresholds: OpportunityThresholds())
        try context.save()

        let fetched = try XCTUnwrap(
            try fetchAll(ProductObservation.self, in: freshContext()).first)
        XCTAssertEqual(fetched.recommendation, .highPriority)
    }

    func testRecommendationSnapshotUncertain() {
        let observation = ProductObservation(source: .manual)
        observation.identification = ProductIdentification(productName: "?", confidence: 0.4)
        observation.priceEstimate = PriceEstimate(expectedResalePrice: 60,
                                                  purchasePrice: 20,
                                                  evidenceKind: .estimatedValue)

        observation.updateRecommendation(thresholds: OpportunityThresholds())
        XCTAssertEqual(observation.recommendation, .inspectCloser)
    }

    func testRecommendationClearedWithoutPriceData() {
        let observation = ProductObservation(source: .manual)
        observation.identification = ProductIdentification(productName: "X", confidence: 0.9)
        observation.updateRecommendation(thresholds: OpportunityThresholds())
        XCTAssertNil(observation.recommendation)

    }

    func testUnknownPurchasePriceJudgedOnPotentialProfit() {
        // DECISIONS D-13: at a flea market the price is usually unknown, so
        // the item is judged on what it could earn if bought cheaply.
        let observation = ProductObservation(source: .manual)
        observation.identification = ProductIdentification(productName: "X", confidence: 0.9)
        observation.priceEstimate = PriceEstimate(expectedResalePrice: 50,
                                                  marketplaceFees: 5,
                                                  shippingCosts: 4.5) // purchase unknown
        observation.updateRecommendation(thresholds: OpportunityThresholds())
        XCTAssertEqual(observation.recommendation, .notify)

        observation.priceEstimate = PriceEstimate(expectedResalePrice: 8, shippingCosts: 4.5)
        observation.updateRecommendation(thresholds: OpportunityThresholds())
        XCTAssertEqual(observation.recommendation, .ignore)
    }

    func testUncertainIdentificationWithoutPriceAsksForCloserLook() {
        let observation = ProductObservation(source: .rtspFrame)
        observation.identification = ProductIdentification(productName: "?", confidence: 0.3)
        observation.updateRecommendation(thresholds: OpportunityThresholds())
        XCTAssertEqual(observation.recommendation, .inspectCloser)
    }

    // MARK: Price evidence (SPEC §5: asking prices are never confirmed)

    func testPriceEstimateEvidenceFlags() {
        let sold = PriceEstimate(expectedResalePrice: 80,
                                 purchasePrice: 30,
                                 marketplaceFees: 4,
                                 evidenceKind: .soldPrice)
        XCTAssertFalse(sold.isUncertain)
        XCTAssertEqual(sold.netProfit ?? -1, 46, accuracy: 0.001)
        XCTAssertEqual(sold.roiPercent ?? -1, 153.333, accuracy: 0.001)

        let listing = PriceEstimate(expectedResalePrice: 80,
                                    purchasePrice: 30,
                                    evidenceKind: .activeListing)
        XCTAssertTrue(listing.isUncertain) // asking price, not a sale

        let estimated = PriceEstimate(expectedResalePrice: 80,
                                       purchasePrice: 30,
                                       evidenceKind: .estimatedValue)
        XCTAssertTrue(estimated.isUncertain)
    }

    func testPriceEstimateUnknownPurchaseYieldsNoProfitOrROI() {
        let estimate = PriceEstimate(expectedResalePrice: 50,
                                     purchasePrice: nil,
                                     evidenceKind: .estimatedValue,
                                     riskLevel: .high)
        XCTAssertNil(estimate.netProfit)
        XCTAssertNil(estimate.roiPercent)
        XCTAssertTrue(estimate.isUncertain)
        XCTAssertEqual(estimate.riskLevel, .high)
    }

    func testPriceEstimateZeroPurchaseHasProfitButNoROI() {
        // A free item: profit exists (resale − fees), ROI is undefined.
        let estimate = PriceEstimate(expectedResalePrice: 20,
                                      purchasePrice: 0,
                                      marketplaceFees: 2,
                                      evidenceKind: .soldPrice)
        XCTAssertEqual(estimate.netProfit ?? -1, 18, accuracy: 0.001)
        XCTAssertNil(estimate.roiPercent) // division-by-zero guard
    }

    // MARK: Session

    func testSessionLifecycle() {
        let session = ScanSession()
        XCTAssertTrue(session.isActive)
        session.endedAt = Date()
        XCTAssertFalse(session.isActive)
    }

    // MARK: Settings defaults (SPEC §8/§9)

    func testAppSettingsDefaultsMatchSpec() {
        let settings = AppSettings()
        XCTAssertEqual(settings.ignoreBelowNetProfit, 5)       // §8: ignore < €5
        XCTAssertEqual(settings.lowPriorityMaxNetProfit, 15)  // §8: low 5–15, notify > 15
        XCTAssertEqual(settings.highPriorityROIPercent, 100)   // §8: high ROI > 100%
        XCTAssertEqual(settings.uncertainIdentificationConfidence, 0.6)
        XCTAssertEqual(settings.monthlyBudgetEUR, 5)           // §9: €5/month cap
        XCTAssertEqual(settings.aiMode, .hybrid)
        XCTAssertTrue(settings.voiceEnabled)
        XCTAssertTrue(settings.marketplaceEbayEnabled)
        XCTAssertTrue(settings.marketplaceBricklinkEnabled)    // DECISIONS D-16
        XCTAssertFalse(settings.marketplaceCardmarketEnabled)
        XCTAssertEqual(settings.currencyCode, "EUR")
        XCTAssertEqual(settings.thresholds, OpportunityThresholds())
    }

    // MARK: Enum storage round-trips

    func testEnumRawValuesRoundTrip() {
        assertRawValueRoundTrip(CaptureSource.self)
        assertRawValueRoundTrip(OpportunityPriority.self)
        assertRawValueRoundTrip(UserDecision.self)
        assertRawValueRoundTrip(AIMode.self)
        assertRawValueRoundTrip(PriceSourceMode.self)
        assertRawValueRoundTrip(PriceEvidenceKind.self)
        assertRawValueRoundTrip(RiskLevel.self)
        assertRawValueRoundTrip(IdentificationEngine.self)
        assertRawValueRoundTrip(GlassesConnectionState.self)
    }

    private func assertRawValueRoundTrip<T: RawRepresentable & CaseIterable & Equatable>(
        _ type: T.Type) where T.RawValue == String {
        for value in T.allCases {
            XCTAssertEqual(T(rawValue: value.rawValue), value)
        }
    }
}
