import Foundation
import SwiftData
import UIKit

/// Everything that happens to a kept observation after Level 1 filtering:
///
/// 1. local identification (OCR/barcode rules + Vision classifier),
/// 2. optional cloud verification (budget-capped, deduplicated),
/// 3. price research (cache → marketplaces), deferred when offline,
/// 4. profit, risk and the SPEC §8 recommendation,
/// 5. a Russian voice announcement without duplicates (SPEC §7/§8).
///
/// Everything runs on the main actor because it writes SwiftData models
/// of the main context; the heavy work (Vision, network) is awaited.
@MainActor
final class OpportunityPipeline {
    private let context: ModelContext
    private let settings: AppSettings
    private let priceEngine: PriceEngine
    private let credentials: CredentialProviding
    private let imageCache: ImageCache
    private let speech: SpeechSynthesizing
    private let isOnline: () -> Bool
    private let localIdentifier = LocalIdentifier()

    /// Products already announced in this session (dedup, SPEC §8).
    private var announcedKeys = Set<String>()
    /// Products the user said to ignore in this session.
    private var ignoredKeys = Set<String>()
    private(set) var lastAnnouncement: String?
    /// The observation the voice last talked about ("сохрани", "цена 15").
    private(set) weak var lastAnnounced: ProductObservation?

    /// Max distance for reusing an earlier cloud answer (same scene).
    static let cloudReuseMaxDistance = 6
    /// "Подойдите ближе" is spoken at most this often (DECISIONS D-20).
    static let inspectCloserMinInterval: TimeInterval = 30
    private var lastInspectSpokenAt: Date?

    /// Categories that resell well enough to deserve a closer look.
    nonisolated static let valuableCategories: Set<ProductCategory> = [
        .lego, .tradingCards, .videoGames, .cameras, .watches, .audio,
        .instruments, .jewelry, .fashion,
    ]

    /// A weak identification still worth attention: a known brand, a
    /// barcode, or a category that tends to resell well.
    nonisolated static func isPotentiallyInteresting(_ draft: IdentificationDraft) -> Bool {
        draft.brand != nil || draft.gtin != nil || valuableCategories.contains(draft.category)
    }

    /// A barcode or a LEGO set number already names the exact product.
    nonisolated static func hasExactIdentity(_ draft: IdentificationDraft) -> Bool {
        draft.gtin != nil || (draft.category == .lego && draft.sku != nil)
    }

    /// Whether to ask OpenAI what the item is before pricing it.
    /// Weak guesses always (if interesting); in `.combined` mode also
    /// confident guesses without an exact identity, so the free
    /// marketplace search runs on a precise query (DECISIONS D-33).
    nonisolated static func wantsCloudIdentification(_ draft: IdentificationDraft, isManual: Bool,
                                                     mode: PriceSourceMode,
                                                     uncertainBelow: Double) -> Bool {
        guard isManual || isPotentiallyInteresting(draft) else { return false }
        if draft.confidence < uncertainBelow { return true }
        return mode == .combined && !hasExactIdentity(draft)
    }

    init(context: ModelContext,
         settings: AppSettings,
         priceEngine: PriceEngine,
         credentials: CredentialProviding,
         imageCache: ImageCache,
         speech: SpeechSynthesizing,
         isOnline: @escaping () -> Bool) {
        self.context = context
        self.settings = settings
        self.priceEngine = priceEngine
        self.credentials = credentials
        self.imageCache = imageCache
        self.speech = speech
        self.isOnline = isOnline
    }

    // MARK: - Entry points

    /// Full pass for a freshly kept observation.
    func process(_ observation: ProductObservation, image: UIImage?) async {
        let labels: [ClassificationLabel]
        if let cgImage = image?.cgImage {
            labels = await localIdentifier.classify(cgImage)
        } else {
            labels = []
        }
        var draft = LocalIdentifier.identify(text: observation.recognizedText ?? "",
                                             barcodes: observation.barcodePayloads,
                                             labels: labels)
        let tagPrice = draft.priceTag

        // Cloud only for items that hint at value (or a deliberate manual
        // capture) — otherwise every stall photo would spend money
        // (DECISIONS D-21, D-33).
        if Self.wantsCloudIdentification(draft, isManual: observation.source == .manual,
                                         mode: settings.priceSourceMode,
                                         uncertainBelow: settings.uncertainIdentificationConfidence) {
            draft = await cloudCheck(observation, draft: draft) ?? draft
        }
        save(draft, to: observation)
        await price(observation, tagPrice: tagPrice)

        // SPEC §4: "the object may be particularly valuable" → confirm a
        // confident local guess before telling the user to buy.
        if let estimate = observation.priceEstimate,
           estimate.expectedResalePrice >= settings.cloudCheckValueThresholdEUR,
           observation.identification?.engine != .cloud,
           let checked = await cloudCheck(observation, draft: draft) {
            save(checked, to: observation)
            await price(observation, tagPrice: tagPrice)
        }
        finish(observation)
    }

    /// Re-runs price research for observations deferred while offline or
    /// while no marketplace had keys.
    func retryPending() async {
        guard isOnline() else { return }
        let descriptor = FetchDescriptor<ProductObservation>(predicate: #Predicate { $0.isPricePending })
        for observation in (try? context.fetch(descriptor)) ?? [] {
            let tag = observation.recognizedText.flatMap(TextAnalyzer.priceTag(in:))
            await price(observation, tagPrice: tag)
            // Speak only news: an item still without a price was already
            // answered when it was captured.
            finish(observation, announce: observation.priceEstimate != nil)
        }
    }

    /// User-requested cloud check from the Discoveries detail screen.
    func forceCloudCheck(_ observation: ProductObservation) async -> Bool {
        let current = observation.identification?.draft ?? IdentificationDraft()
        guard let checked = await cloudCheck(observation, draft: current, reuse: false) else { return false }
        save(checked, to: observation)
        await price(observation, tagPrice: nil)
        finish(observation, announce: false)
        return true
    }

    /// Sets the purchase price (voice "цена 15" or manual entry) and
    /// re-evaluates.
    func setPurchasePrice(_ value: Double, for observation: ProductObservation, source: String) {
        guard let estimate = observation.priceEstimate else { return }
        estimate.purchasePrice = value
        estimate.purchasePriceSource = source
        finish(observation, announce: false)
    }

    /// SPEC §8 user override.
    func setDecision(_ decision: UserDecision, for observation: ProductObservation) {
        observation.userDecision = decision
        if decision == .ignored { ignoredKeys.insert(dedupKey(observation)) }
        try? context.save()
    }

    func resetSession() {
        announcedKeys.removeAll()
        ignoredKeys.removeAll()
        lastAnnouncement = nil
        lastAnnounced = nil
    }

    func repeatLastAnnouncement() {
        if let lastAnnouncement { speech.speak(lastAnnouncement) }
    }

    /// Budget numbers for the dashboard.
    func monthSpend() -> Double {
        let records = (try? context.fetch(FetchDescriptor<APIUsageRecord>())) ?? []
        return BudgetMath.monthToDate(records.map { (date: $0.date, cost: $0.costEUR) })
    }

    // MARK: - Steps

    private func save(_ draft: IdentificationDraft, to observation: ProductObservation) {
        if let old = observation.identification { context.delete(old) }
        let identification = ProductIdentification(draft: draft)
        context.insert(identification)
        observation.identification = identification
        try? context.save()
    }

    private func price(_ observation: ProductObservation, tagPrice: Double?) async {
        // Only a specific identity is searched: random OCR text would
        // return random listings (and burn API quota).
        guard let draft = observation.identification?.draft,
              draft.hasSearchableIdentity,
              let query = PriceEngine.query(for: draft) else {
            observation.isPricePending = false
            return
        }
        do {
            let research = try await priceEngine.research(query, mode: settings.priceSourceMode)
            apply(research, to: observation, tagPrice: tagPrice)
            observation.isPricePending = false
        } catch PriceEngineError.offline {
            observation.isPricePending = true
        } catch PriceEngineError.noMarketplace {
            // No keys yet (e.g. eBay developer account still under review):
            // keep the item waiting so it is priced once keys are saved.
            observation.isPricePending = true
        } catch {
            observation.isPricePending = false
        }
        try? context.save()
    }

    private func apply(_ research: PriceResearch, to observation: ProductObservation, tagPrice: Double?) {
        let costs = settings.costModel(for: research.marketplace)
        let resale = research.expectedResalePrice
        let confidence = observation.identification?.confidence ?? 0
        let risk = RiskAssessor.assess(identificationConfidence: confidence,
                                       evidence: research.evidenceKind,
                                       comparableCount: research.comparableCount,
                                       dispersion: research.dispersion)
        let previous = observation.priceEstimate
        let estimate = PriceEstimate(expectedResalePrice: resale,
                                     purchasePrice: previous?.purchasePrice ?? tagPrice,
                                     marketplaceFees: (costs.fees(forSalePrice: resale) * 100).rounded() / 100,
                                     shippingCosts: costs.shipping,
                                     otherCosts: costs.other,
                                     currencyCode: settings.currencyCode,
                                     evidenceKind: research.evidenceKind,
                                     evidenceMarketplace: research.marketplace,
                                     comparableCount: research.comparableCount,
                                     riskLevel: risk.level,
                                     note: risk.reasons.map(L10n.t).joined(separator: " "))
        estimate.lowPrice = research.lowPrice
        estimate.highPrice = research.highPrice
        estimate.dispersion = research.dispersion
        estimate.purchasePriceSource = previous?.purchasePriceSource ?? (tagPrice != nil ? "tag" : nil)
        if let previous { context.delete(previous) }
        context.insert(estimate)
        observation.priceEstimate = estimate
    }

    private func finish(_ observation: ProductObservation, announce: Bool = true) {
        observation.updateRecommendation(thresholds: settings.thresholds)
        try? context.save()
        guard announce else { return }
        announceIfNeeded(observation)
    }

    // MARK: - Cloud (SPEC §4 Level 3, §9 budget)

    /// Returns a cloud-verified draft, or nil when not allowed/failed.
    private func cloudCheck(_ observation: ProductObservation,
                            draft: IdentificationDraft,
                            reuse: Bool = true) async -> IdentificationDraft? {
        // Dedup: same scene already verified → reuse, no new spend.
        if reuse, let hash = observation.perceptualHash, let earlier = earlierCloudDraft(near: hash) {
            return earlier
        }
        guard settings.aiMode == .hybrid, isOnline(),
              let key = credentials.value(for: .openAIKey),
              let reference = observation.imageReference,
              let jpeg = try? Data(contentsOf: imageCache.url(for: reference)) else { return nil }

        let worstCase = BudgetMath.cost(inputTokens: CloudVerifier.worstCaseInputTokens,
                                        outputTokens: CloudVerifier.worstCaseOutputTokens,
                                        inputPricePerMillion: settings.openAIInputPricePerMillion,
                                        outputPricePerMillion: settings.openAIOutputPricePerMillion)
        guard BudgetMath.canSpend(estimatedCost: worstCase, spent: monthSpend(),
                                  monthlyCap: settings.monthlyBudgetEUR) else { return nil }

        let verifier = CloudVerifier(apiKey: key, model: settings.openAIModel)
        do {
            let result = try await verifier.verify(jpeg: jpeg, ocrText: observation.recognizedText,
                                                   barcodes: observation.barcodePayloads, local: draft)
            let cost = BudgetMath.cost(inputTokens: result.inputTokens, outputTokens: result.outputTokens,
                                       inputPricePerMillion: settings.openAIInputPricePerMillion,
                                       outputPricePerMillion: settings.openAIOutputPricePerMillion)
            // Unknown usage → charge the worst case, never zero.
            let charged = result.inputTokens + result.outputTokens > 0 ? cost : worstCase
            context.insert(APIUsageRecord(service: "openai", costEUR: charged,
                                          inputTokens: result.inputTokens,
                                          outputTokens: result.outputTokens))
            try? context.save()
            return result.draft
        } catch {
            return nil
        }
    }

    private func earlierCloudDraft(near hash: Int64) -> IdentificationDraft? {
        var descriptor = FetchDescriptor<ProductObservation>(
            sortBy: [SortDescriptor(\.capturedAt, order: .reverse)])
        descriptor.fetchLimit = 300
        let recent = (try? context.fetch(descriptor)) ?? []
        let target = UInt64(bitPattern: hash)
        return recent.first { other in
            guard other.identification?.engine == .cloud, let otherHash = other.perceptualHash else { return false }
            return PerceptualHash.hammingDistance(UInt64(bitPattern: otherHash), target) <= Self.cloudReuseMaxDistance
        }?.identification?.draft
    }

    // MARK: - Voice

    private func dedupKey(_ observation: ProductObservation) -> String {
        let id = observation.identification
        return Announcer.dedupKey(gtin: id?.gtin, sku: id?.sku, brand: id?.brand,
                                  model: id?.model, perceptualHash: observation.perceptualHash)
    }

    private func announceIfNeeded(_ observation: ProductObservation) {
        guard settings.voiceEnabled, observation.userDecision != .ignored else { return }
        let isManual = observation.source == .manual
        guard Announcer.shouldSpeak(observation.recommendation),
              let priority = observation.recommendation else {
            // A deliberate "analyse this" always gets an answer.
            if isManual { speakManualFallback(observation) }
            return
        }
        if priority == .inspectCloser {
            // Only for items that hint at value, and not more than once per
            // interval — otherwise every unreadable stall would be spoken.
            let draft = observation.identification?.draft ?? IdentificationDraft()
            guard observation.source == .manual || Self.isPotentiallyInteresting(draft) else { return }
            if let last = lastInspectSpokenAt,
               Date().timeIntervalSince(last) < Self.inspectCloserMinInterval,
               observation.source != .manual { return }
            lastInspectSpokenAt = Date()
        }
        let key = dedupKey(observation)
        guard !ignoredKeys.contains(key), announcedKeys.insert(key).inserted || isManual else { return }

        let estimate = observation.priceEstimate
        let facts = Announcer.Facts(
            priority: priority,
            name: observation.identification?.displayName,
            categoryName: observation.identification.map { L10n.t("category.\($0.productCategory.rawValue)") },
            resale: estimate?.expectedResalePrice,
            netProfit: estimate?.netProfit,
            roiPercent: estimate?.roiPercent,
            maxPurchasePrice: estimate?.maxPurchasePrice(targetProfit: settings.lowPriorityMaxNetProfit),
            isUncertainPrice: estimate?.isUncertain ?? false,
            isAIEstimate: estimate?.evidenceKind == .estimatedValue)
        let text = Announcer.text(for: facts)
        observation.announcement = text
        observation.notifiedAt = Date()
        lastAnnouncement = text
        lastAnnounced = observation
        try? context.save()
        speech.speak(text)
    }

    /// Short answer for a manual capture that is not worth a notification.
    private func speakManualFallback(_ observation: ProductObservation) {
        let text: String
        if let estimate = observation.priceEstimate {
            text = String(format: L10n.t("voice.manual.lowValue"),
                          Announcer.spokenEuros(estimate.expectedResalePrice))
        } else if let name = observation.identification?.displayName {
            text = String(format: L10n.t("voice.manual.noPrice"), name)
        } else {
            text = L10n.t("voice.manual.unknown")
        }
        observation.announcement = text
        lastAnnouncement = text
        lastAnnounced = observation
        try? context.save()
        speech.speak(text)
    }
}
