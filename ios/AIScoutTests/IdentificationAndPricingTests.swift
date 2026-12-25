import ImageIO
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
