import ImageIO
import SwiftData
import UIKit
import XCTest
@testable import AIScout

/// Phase 4–6 pure logic: OCR rules, local identification, cloud response
/// parsing, marketplace parsing/signing, aggregation, risk and budget.
final class TextAnalyzerTests: XCTestCase {
    func testGTINChecksum() {
        XCTAssertTrue(TextAnalyzer.isValidGTIN("4006381333931"))  // EAN-13
        XCTAssertFalse(TextAnalyzer.isValidGTIN("4006381333932"))
        XCTAssertTrue(TextAnalyzer.isValidGTIN("036000291452"))   // UPC-A
        XCTAssertTrue(TextAnalyzer.isValidGTIN("96385074"))       // EAN-8
        XCTAssertFalse(TextAnalyzer.isValidGTIN("ABC"))
    }

    func testPriceTags() {
        XCTAssertEqual(TextAnalyzer.priceTag(in: "Alles 5 €"), 5)
        XCTAssertEqual(TextAnalyzer.priceTag(in: "€12,50"), 12.5)
        XCTAssertEqual(TextAnalyzer.priceTag(in: "nur 3 EUR"), 3)
        XCTAssertEqual(TextAnalyzer.priceTag(in: "300 руб"), 300)
        XCTAssertNil(TextAnalyzer.priceTag(in: "Model 1985"))
    }

    func testModelCodesAndBrands() {
        XCTAssertEqual(TextAnalyzer.modelCodes(in: "Nintendo Game Boy DMG-01"), ["DMG-01"])
        XCTAssertEqual(TextAnalyzer.modelCodes(in: "Casio F-91W 30cm"), ["F-91W"])
        let analysis = TextAnalyzer.analyze(text: "Canon AE-1 Program\n50mm", barcodes: [])
        XCTAssertEqual(analysis.brand, "Canon")
        XCTAssertEqual(analysis.brandCategory, .cameras)
        // Brand matching respects word boundaries.
        XCTAssertFalse(TextAnalyzer.containsWord("hp", in: "shpere"))
        XCTAssertTrue(TextAnalyzer.containsWord("hp", in: "hp 12c"))
    }

    func testLegoSetNumber() {
        let analysis = TextAnalyzer.analyze(text: "LEGO Star Wars 75192\n7541 pcs", barcodes: [])
        XCTAssertEqual(analysis.legoSetNumber, "75192")
    }
}

final class LocalIdentifierTests: XCTestCase {
    func testConfidenceLadder() {
        let lego = LocalIdentifier.identify(text: "LEGO 75192", barcodes: [], labels: [])
        XCTAssertEqual(lego.category, .lego)
        XCTAssertEqual(lego.sku, "75192")
        XCTAssertEqual(lego.confidence, LocalIdentifier.confidenceLegoSet)
        XCTAssertEqual(lego.searchQuery, "LEGO 75192")

        let gtin = LocalIdentifier.identify(text: "", barcodes: ["4006381333931"], labels: [])
        XCTAssertEqual(gtin.gtin, "4006381333931")
        XCTAssertEqual(gtin.confidence, LocalIdentifier.confidenceGTIN)
        XCTAssertTrue(gtin.hasSearchableIdentity)

        let brandModel = LocalIdentifier.identify(text: "Canon AE-1", barcodes: [], labels: [])
        XCTAssertEqual(brandModel.confidence, LocalIdentifier.confidenceBrandAndModel)
        XCTAssertEqual(brandModel.searchQuery, "Canon AE-1")

        let brandOnly = LocalIdentifier.identify(text: "Rosenthal", barcodes: [], labels: [])
        XCTAssertEqual(brandOnly.confidence, LocalIdentifier.confidenceBrandOnly)
        XCTAssertEqual(brandOnly.category, .porcelain)
    }

    func testImageOnlyStaysUncertain() {
        let draft = LocalIdentifier.identify(text: "",
                                             barcodes: [],
                                             labels: [ClassificationLabel(identifier: "camera", confidence: 0.9)])
        XCTAssertEqual(draft.category, .cameras)
        XCTAssertEqual(draft.engine, .localCoreML)
        XCTAssertLessThanOrEqual(draft.confidence, LocalIdentifier.maxConfidenceImageOnly)
        XCTAssertFalse(draft.hasSearchableIdentity, "an image label alone is not searched")
    }

    func testPriceTagTravelsWithDraft() {
        XCTAssertEqual(LocalIdentifier.identify(text: "Canon AE-1 15 €", barcodes: [], labels: []).priceTag, 15)
    }

    func testLabelMapping() {
        XCTAssertEqual(LocalIdentifier.category(forLabel: "wristwatch"), .watches)
        XCTAssertEqual(LocalIdentifier.category(forLabel: "string_instrument"), .instruments)
        XCTAssertNil(LocalIdentifier.category(forLabel: "sky"))
    }
}

final class CloudVerifierTests: XCTestCase {
    func testParseMergesWithLocalDraft() throws {
        let content = #"{"category":"cameras","brand":"Canon","product_name":"AE-1 Program","model":"AE-1P","sku":null,"condition":"good","confidence":0.92,"search_query":"Canon AE-1 Program"}"#
        let body: [String: Any] = [
            "choices": [["message": ["content": content]]],
            "usage": ["prompt_tokens": 900, "completion_tokens": 120],
        ]
        var local = IdentificationDraft()
        local.sku = "local-sku"
        let result = try CloudVerifier.parse(JSONSerialization.data(withJSONObject: body), local: local)
        XCTAssertEqual(result.draft.engine, .cloud)
        XCTAssertEqual(result.draft.brand, "Canon")
        XCTAssertEqual(result.draft.sku, "local-sku", "null keeps the local value")
        XCTAssertEqual(result.draft.confidence, 0.92)
        XCTAssertEqual(result.inputTokens, 900)
        XCTAssertEqual(result.outputTokens, 120)
    }

    func testBadResponseThrows() {
        XCTAssertThrowsError(try CloudVerifier.parse(Data("{}".utf8), local: IdentificationDraft()))
    }

    // D-10: gpt-4.1-mini bills images per 32 px patch, so photos are shrunk to ≤ 768 px.
    private func jpeg(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .jpegData(withCompressionQuality: 0.8) { ctx in
                UIColor.systemTeal.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
    }

    private func pixelSize(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    func testLargePhotoIsDownscaledTo768KeepingAspect() throws {
        let out = try XCTUnwrap(CloudVerifier.downscaledJPEG(jpeg(width: 3264, height: 2448)))
        let (w, h) = try XCTUnwrap(pixelSize(out))
        XCTAssertEqual(max(w, h), 768)
        XCTAssertEqual(Double(w) / Double(h), 3264.0 / 2448.0, accuracy: 0.01)
        // 24 × 18 patches × 1.62 ≈ 700 tokens — inside the budget worst case.
        let tokens = Int((Double((w + 31) / 32 * ((h + 31) / 32)) * 1.62).rounded(.up))
        XCTAssertLessThan(tokens, 1_000)
    }

    func testSmallPhotoIsSentUnchanged() throws {
        let small = jpeg(width: 640, height: 480)
        XCTAssertEqual(CloudVerifier.downscaledJPEG(small), small)
    }

    func testUndecodableImageIsRejected() {
        XCTAssertNil(CloudVerifier.downscaledJPEG(Data("not a jpeg".utf8)))
    }
}

final class MarketplaceParsingTests: XCTestCase {
    func testEbaySearchIsActiveListingsOnly() throws {
        let json = #"{"itemSummaries":[{"title":"Canon AE-1","price":{"value":"89.00","currency":"EUR"},"itemWebUrl":"https://ebay.de/itm/1"},{"title":"broken","price":{"value":"x","currency":"EUR"}}]}"#
        let items = try EbayClient.parseSearch(Data(json.utf8), marketplace: "eBay")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].price, 89)
        XCTAssertEqual(items[0].evidence, .activeListing, "SPEC §5: asking prices are never sold prices")
    }

    func testBrickLinkPriceGuideIsSoldPrices() throws {
        let json = #"{"meta":{"code":200},"data":{"currency_code":"EUR","price_detail":[{"unit_price":"120.0000"},{"unit_price":"135.5000"}]}}"#
        let items = try BrickLinkClient.parsePriceGuide(Data(json.utf8), marketplace: "BrickLink", setNumber: "75192")
        XCTAssertEqual(items.map(\.price), [120, 135.5])
        XCTAssertTrue(items.allSatisfy { $0.evidence == .soldPrice })

        let error = #"{"meta":{"code":401}}"#
        XCTAssertThrowsError(try BrickLinkClient.parsePriceGuide(Data(error.utf8), marketplace: "BrickLink", setNumber: "1"))
    }

    func testOAuth1MatchesRFC5849Example() {
        // RFC 5849 §1.2 example request.
        let parameters = [
            "file": "vacation.jpg", "size": "original",
            "oauth_consumer_key": "dpf43f3p2l4k3l03", "oauth_token": "nnch734d00sl2jdk",
            "oauth_signature_method": "HMAC-SHA1", "oauth_timestamp": "1191242096",
            "oauth_nonce": "kllo9940pd9333jh", "oauth_version": "1.0",
        ]
        let signature = OAuth1.signature(method: "GET", url: "http://photos.example.net/photos",
                                         parameters: parameters,
                                         consumerSecret: "kd94hf93k423kf44", tokenSecret: "pfkkdhi9sl3r4s00")
        XCTAssertEqual(signature, "tR3+Ty81lMeYAr/Fid0kMTYa/WM=")
        XCTAssertEqual(OAuth1.encode("a b&c~é"), "a%20b%26c~%C3%A9")
    }
}

final class PricingMathTests: XCTestCase {
    private func comparable(_ price: Double, _ evidence: PriceEvidenceKind, _ marketplace: String = "eBay") -> PriceComparable {
        PriceComparable(title: nil, price: price, currencyCode: "EUR", evidence: evidence,
                        marketplace: marketplace, listingURL: nil)
    }

    func testSoldPricesWinOverAskingPrices() throws {
        let research = try XCTUnwrap(PriceAggregator.aggregate([
            comparable(100, .activeListing), comparable(40, .soldPrice, "BrickLink"),
            comparable(50, .soldPrice, "BrickLink"), comparable(60, .soldPrice, "BrickLink"),
        ]))
        XCTAssertEqual(research.evidenceKind, .soldPrice)
        XCTAssertEqual(research.expectedResalePrice, 50)
        XCTAssertEqual(research.marketplace, "BrickLink")
    }

    func testAskingPricesAreDiscountedAndOutliersTrimmed() throws {
        let research = try XCTUnwrap(PriceAggregator.aggregate([
            comparable(20, .activeListing), comparable(22, .activeListing),
            comparable(24, .activeListing), comparable(26, .activeListing),
            comparable(500, .activeListing),
        ]))
        XCTAssertEqual(research.evidenceKind, .activeListing)
        XCTAssertEqual(research.comparableCount, 4, "the 500 € outlier is dropped")
        XCTAssertEqual(research.expectedResalePrice, 23 * PriceAggregator.askingToSaleFactor, accuracy: 0.01)
        XCTAssertEqual(research.highPrice, 26)
    }

    func testAggregateNeedsData() {
        XCTAssertNil(PriceAggregator.aggregate([]))
        XCTAssertNil(PriceAggregator.aggregate([PriceComparable(title: nil, price: 10, currencyCode: "USD",
                                                                evidence: .soldPrice, marketplace: "eBay",
                                                                listingURL: nil)]))
    }

    func testRiskLevels() {
        XCTAssertEqual(RiskAssessor.assess(identificationConfidence: 0.9, evidence: .soldPrice,
                                           comparableCount: 10, dispersion: 0.1).level, .low)
        let risky = RiskAssessor.assess(identificationConfidence: 0.5, evidence: .activeListing,
                                        comparableCount: 2, dispersion: 0.8)
        XCTAssertEqual(risky.level, .high)
        XCTAssertTrue(risky.reasons.contains("risk.askingPrices"))
    }

    func testCostsAndMaxPurchase() {
        let costs = CostModel(feePercent: 10, fixedFee: 0.35, shipping: 4.5, other: 0)
        XCTAssertEqual(costs.fees(forSalePrice: 100), 10.35, accuracy: 0.001)
        XCTAssertEqual(OpportunityMath.potentialProfit(resale: 100, costs: costs), 85.15, accuracy: 0.001)
        XCTAssertEqual(OpportunityMath.maxPurchasePrice(resale: 100, costs: costs, targetProfit: 15), 70.15, accuracy: 0.001)
    }

    func testBudget() {
        let now = Date()
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        XCTAssertEqual(BudgetMath.monthToDate([(date: now, cost: 1.2), (date: lastMonth, cost: 9)], now: now), 1.2,
                       accuracy: 0.0001)
        XCTAssertTrue(BudgetMath.canSpend(estimatedCost: 0.01, spent: 4.98, monthlyCap: 5))
        XCTAssertFalse(BudgetMath.canSpend(estimatedCost: 0.03, spent: 4.98, monthlyCap: 5))
        XCTAssertEqual(BudgetMath.cost(inputTokens: 1_000_000, outputTokens: 500_000,
                                       inputPricePerMillion: 0.4, outputPricePerMillion: 1.6), 1.2, accuracy: 0.0001)
    }

    func testQueryForDraft() {
        var draft = IdentificationDraft()
        XCTAssertNil(PriceEngine.query(for: draft))
        draft.category = .lego
        draft.sku = "10179"
        draft.searchQuery = "LEGO 10179"
        let query = PriceEngine.query(for: draft)
        XCTAssertEqual(query?.legoSetNumber, "10179")
        XCTAssertEqual(query?.cacheKey, "lego:10179|q:lego 10179")
    }
}

extension LocalIdentifierTests {
    func testBrandOnlyQueryDoesNotRepeatBrand() {
        XCTAssertEqual(LocalIdentifier.identify(text: "Rosenthal", barcodes: [], labels: []).searchQuery, "Rosenthal")
        XCTAssertEqual(LocalIdentifier.identify(text: "Studio Linie\nRosenthal", barcodes: [], labels: []).searchQuery,
                       "Rosenthal Studio Linie")
    }
}

// MARK: - OpenAI web-search prices (DECISIONS D-33)

final class AIPriceSearchTests: XCTestCase {
    private let query = PriceQuery(searchText: "Canon AE-1 Program", gtin: nil,
                                   legoSetNumber: nil, category: .cameras)

    /// A Responses API answer with two searches and a fenced JSON reply.
    private func response(text: String, searches: Int = 2) -> Data {
        var output: [[String: Any]] = (0..<searches).map { _ in
            ["type": "web_search_call", "status": "completed"]
        }
        output.append(["type": "message", "role": "assistant", "content": [
            ["type": "output_text", "text": text, "annotations": []],
        ]])
        let root: [String: Any] = ["output": output,
                                   "usage": ["input_tokens": 1_200, "output_tokens": 300]]
        return try! JSONSerialization.data(withJSONObject: root)
    }

    func testRequestUsesWebSearchInGermanyWithCappedCalls() throws {
        let body = AIPriceSearch.requestBody(for: query, model: "gpt-4.1-mini")
        XCTAssertEqual(body["model"] as? String, "gpt-4.1-mini")
        XCTAssertEqual(body["max_tool_calls"] as? Int, AIPriceSearch.maxSearchCalls)
        let tool = try XCTUnwrap((body["tools"] as? [[String: Any]])?.first)
        XCTAssertEqual(tool["type"] as? String, "web_search")
        XCTAssertEqual((tool["user_location"] as? [String: String])?["country"], "DE")
        XCTAssertTrue((body["input"] as? String)?.contains("Canon AE-1 Program") == true)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
    }

    func testParsesSoldAndListingPricesAndSkipsOtherCurrencies() throws {
        let text = """
        Here you go:
        ```json
        {"results":[
          {"title":"Canon AE-1 Program body","price":95,"kind":"sold","source":"eBay","url":"https://ebay.de/itm/1"},
          {"title":"Canon AE-1 Program","price":120.5,"kind":"listing","source":"Kleinanzeigen","url":null},
          {"title":"Canon AE-1 Program","price":150,"currency":"USD","kind":"sold","source":"eBay.com"},
          {"title":"no price","kind":"sold"}
        ],"estimate":null}
        ```
        """
        let found = try AIPriceSearch.comparables(in: response(text: text))
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].evidence, .soldPrice)
        XCTAssertEqual(found[0].price, 95)
        XCTAssertEqual(found[0].title, "eBay: Canon AE-1 Program body")
        XCTAssertEqual(found[0].listingURL, "https://ebay.de/itm/1")
        XCTAssertEqual(found[1].evidence, .activeListing)
        XCTAssertTrue(found.allSatisfy { $0.marketplace == "OpenAI" && $0.currencyCode == "EUR" })
    }

    func testEstimateOnlyAnswerBecomesOneEstimate() throws {
        let found = try AIPriceSearch.comparables(in: response(text: #"{"results":[],"estimate":80}"#))
        XCTAssertEqual(found.map(\.evidence), [.estimatedValue])
        XCTAssertEqual(found.first?.price, 80)
        XCTAssertEqual(try AIPriceSearch.comparables(in: response(text: #"{"results":[],"estimate":null}"#)), [])
    }

    func testProseWithoutJSONIsABadResponse() {
        XCTAssertThrowsError(try AIPriceSearch.comparables(in: response(text: "Sorry, nothing found.")))
        XCTAssertThrowsError(try AIPriceSearch.comparables(in: Data("{}".utf8)))
    }

    func testUsageCountsSearchCallsAndCostIncludesSearchFees() throws {
        let usage = try XCTUnwrap(AIPriceSearch.usage(in: response(text: "{}", searches: 2)))
        XCTAssertEqual(usage, AIPriceSearch.Usage(searchCalls: 2, inputTokens: 1_200, outputTokens: 300))
        // 2 × €0.01 + (1,200 + 2 × 8,000) × 0.40/1M + 300 × 1.60/1M
        let cost = AIPriceSearch.cost(usage, pricePerCall: 0.01,
                                      inputPricePerMillion: 0.40, outputPricePerMillion: 1.60)
        XCTAssertEqual(cost, 0.02 + 17_200 * 0.40 / 1_000_000 + 300 * 1.60 / 1_000_000, accuracy: 1e-9)
        XCTAssertNil(AIPriceSearch.usage(in: Data("{}".utf8)))
    }

    func testWorstCaseFitsTheMonthlyBudgetManyTimes() {
        let worst = AIPriceSearch.worstCaseCost(pricePerCall: 0.01, inputPricePerMillion: 0.40,
                                                outputPricePerMillion: 1.60)
        XCTAssertLessThan(worst, 0.04)
        XCTAssertGreaterThan(worst, 0.02)
    }

    func testEstimatesAreNotDiscountedLikeAskingPrices() throws {
        let research = try XCTUnwrap(PriceAggregator.aggregate([
            PriceComparable(title: nil, price: 80, currencyCode: "EUR", evidence: .estimatedValue,
                            marketplace: "OpenAI", listingURL: nil),
        ]))
        XCTAssertEqual(research.evidenceKind, .estimatedValue)
        XCTAssertEqual(research.expectedResalePrice, 80)
    }
}

/// Source selection per `PriceSourceMode` (DECISIONS D-33).
@MainActor
final class PriceSourceModeTests: XCTestCase {
    // Fresh in-memory store per test (no setUp: this class is main-actor bound).
    private lazy var container: ModelContainer = {
        let schema = Schema([PriceCacheEntry.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try! ModelContainer(for: schema, configurations: [configuration])
    }()

    private let query = PriceQuery(searchText: "Canon AE-1", gtin: nil, legoSetNumber: nil, category: .cameras)

    private func sold(_ price: Double, _ marketplace: String) -> PriceComparable {
        PriceComparable(title: nil, price: price, currencyCode: "EUR", evidence: .soldPrice,
                        marketplace: marketplace, listingURL: nil)
    }

    private func engine(ebay: FakeSource, ai: FakeSource, online: Bool = true) -> PriceEngine {
        PriceEngine(context: ModelContext(container), clients: [ebay], aiClient: ai,
                    isEnabled: { _ in true }, isOnline: { online })
    }

    func testCombinedPrefersTheFreeMarketplace() async throws {
        let ebay = FakeSource(name: "ebay", available: true, result: [sold(90, "eBay"), sold(100, "eBay")])
        let ai = FakeSource(name: "openai", available: true, result: [sold(500, "OpenAI")])
        let research = try await engine(ebay: ebay, ai: ai).research(query, mode: .combined)
        XCTAssertEqual(research.marketplace, "eBay")
        XCTAssertEqual(research.evidenceKind, .soldPrice)
        XCTAssertEqual(ai.calls, 0)
    }

    func testCombinedFallsBackToAIWithoutMarketplaceKeys() async throws {
        let ebay = FakeSource(name: "ebay", available: false, result: [])
        let ai = FakeSource(name: "openai", available: true, result: [sold(90, "OpenAI")])
        let research = try await engine(ebay: ebay, ai: ai).research(query, mode: .combined)
        XCTAssertEqual(research.marketplace, "OpenAI")
        XCTAssertEqual(research.evidenceKind, .estimatedValue, "AI prices are never confirmed sales")
        XCTAssertEqual(ai.calls, 1)
    }

    func testCombinedFallsBackWhenTheMarketplaceFindsNothing() async throws {
        let ebay = FakeSource(name: "ebay", available: true, result: [])
        let ai = FakeSource(name: "openai", available: true, result: [sold(90, "OpenAI")])
        let research = try await engine(ebay: ebay, ai: ai).research(query, mode: .combined)
        XCTAssertEqual(research.marketplace, "OpenAI")
        XCTAssertEqual(ebay.calls, 1)
    }

    func testCombinedWithNoSourceAtAllWaitsForKeys() async {
        let ebay = FakeSource(name: "ebay", available: false, result: [])
        let ai = FakeSource(name: "openai", available: false, result: [])
        do {
            _ = try await engine(ebay: ebay, ai: ai).research(query, mode: .combined)
            XCTFail("expected noMarketplace")
        } catch {
            XCTAssertEqual(error as? PriceEngineError, .noMarketplace)
        }
    }

    func testCombinedOfflineSpendsNothing() async {
        let ebay = FakeSource(name: "ebay", available: true, result: [sold(90, "eBay")])
        let ai = FakeSource(name: "openai", available: true, result: [sold(90, "OpenAI")])
        do {
            _ = try await engine(ebay: ebay, ai: ai, online: false).research(query, mode: .combined)
            XCTFail("expected offline")
        } catch {
            XCTAssertEqual(error as? PriceEngineError, .offline)
        }
        XCTAssertEqual(ai.calls, 0)
    }

    func testMarketplacesOnlyNeverCallsAI() async {
        let ebay = FakeSource(name: "ebay", available: false, result: [])
        let ai = FakeSource(name: "openai", available: true, result: [sold(90, "OpenAI")])
        _ = try? await engine(ebay: ebay, ai: ai).research(query, mode: .marketplacesOnly)
        XCTAssertEqual(ai.calls, 0)
    }

    func testOpenAIOnlySkipsMarketplaces() async throws {
        let ebay = FakeSource(name: "ebay", available: true, result: [sold(90, "eBay")])
        let ai = FakeSource(name: "openai", available: true, result: [sold(70, "OpenAI")])
        let research = try await engine(ebay: ebay, ai: ai).research(query, mode: .openAIOnly)
        XCTAssertEqual(research.expectedResalePrice, 70)
        XCTAssertEqual(ebay.calls, 0)
    }

    func testCombinedAsksOpenAIToIdentifyBeforeTheMarketplaceSearch() {
        var draft = IdentificationDraft()
        draft.category = .cameras
        draft.confidence = 0.9
        XCTAssertTrue(OpportunityPipeline.wantsCloudIdentification(
            draft, isManual: false, mode: .combined, uncertainBelow: 0.6))
        XCTAssertFalse(OpportunityPipeline.wantsCloudIdentification(
            draft, isManual: false, mode: .marketplacesOnly, uncertainBelow: 0.6),
            "a confident guess is not re-checked outside combined mode")

        draft.gtin = "4006381333931"
        XCTAssertFalse(OpportunityPipeline.wantsCloudIdentification(
            draft, isManual: false, mode: .combined, uncertainBelow: 0.6),
            "a barcode already names the exact product")

        var boring = IdentificationDraft()
        boring.confidence = 0.2
        XCTAssertFalse(OpportunityPipeline.wantsCloudIdentification(
            boring, isManual: false, mode: .combined, uncertainBelow: 0.6),
            "no money on items that do not hint at value")
        XCTAssertTrue(OpportunityPipeline.wantsCloudIdentification(
            boring, isManual: true, mode: .combined, uncertainBelow: 0.6))
    }
}

@MainActor
private final class FakeSource: MarketplaceClient {
    let name: String
    let available: Bool
    let result: [PriceComparable]
    private(set) var calls = 0

    init(name: String, available: Bool, result: [PriceComparable]) {
        self.name = name
        self.available = available
        self.result = result
    }

    func canHandle(_ query: PriceQuery) -> Bool { available }

    func fetchComparables(for query: PriceQuery) async throws -> [PriceComparable] {
        calls += 1
        return result
    }
}
