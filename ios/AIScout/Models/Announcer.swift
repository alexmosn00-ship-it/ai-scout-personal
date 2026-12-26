import Foundation

/// Builds the Russian spoken text for an evaluated observation (SPEC §7)
/// and decides whether it should be spoken at all (SPEC §8 thresholds and
/// "avoid duplicate notifications"). Pure — unit-tested.
enum Announcer {
    /// Priorities that are spoken. `.lowPriority` and `.ignore` only show
    /// up in Discoveries (DECISIONS D-19).
    static func shouldSpeak(_ priority: OpportunityPriority?) -> Bool {
        switch priority {
        case .notify, .highPriority, .inspectCloser: return true
        default: return false
        }
    }

    /// Stable identity of "the same product" for duplicate suppression.
    static func dedupKey(gtin: String?, sku: String?, brand: String?, model: String?,
                         perceptualHash: Int64?) -> String {
        if let gtin { return "gtin:\(gtin)" }
        if let sku { return "sku:\(sku.lowercased())" }
        if let brand, let model { return "bm:\(brand.lowercased())|\(model.lowercased())" }
        if let perceptualHash { return "hash:\(perceptualHash)" }
        return "unknown"
    }

    struct Facts: Equatable {
        var priority: OpportunityPriority
        var name: String?
        var categoryName: String?
        var resale: Double?
        var netProfit: Double?
        var roiPercent: Double?
        var maxPurchasePrice: Double?
        var isUncertainPrice: Bool
        /// Price is an estimate (OpenAI web search), not marketplace data.
        var isAIEstimate: Bool = false
    }

    static func text(for facts: Facts) -> String {
        let subject = facts.name ?? facts.categoryName ?? L10n.t("voice.unknownItem")
        if facts.priority == .inspectCloser {
            return String(format: L10n.t("voice.inspectCloser"), subject)
        }
        var parts: [String] = []
        parts.append(String(format: L10n.t(facts.priority == .highPriority
                                           ? "voice.highPriority" : "voice.notify"), subject))
        if let resale = facts.resale {
            parts.append(String(format: L10n.t("voice.resale"), spokenEuros(resale)))
        }
        if let profit = facts.netProfit {
            if let roi = facts.roiPercent {
                parts.append(String(format: L10n.t("voice.profitRoi"),
                                    spokenEuros(profit), Int(roi.rounded())))
            } else {
                parts.append(String(format: L10n.t("voice.profit"), spokenEuros(profit)))
            }
        } else if let max = facts.maxPurchasePrice, max > 0 {
            parts.append(String(format: L10n.t("voice.maxPurchase"), spokenEuros(max)))
        }
        if facts.isAIEstimate {
            parts.append(L10n.t("voice.aiEstimate"))
        } else if facts.isUncertainPrice {
            parts.append(L10n.t("voice.askingPrices"))
        }
        return parts.joined(separator: " ")
    }

    /// "12 евро" — whole euros read better aloud than "12,40 €".
    static func spokenEuros(_ value: Double) -> String {
        let euros = Int(value.rounded())
        return String(format: L10n.t("voice.euros"), euros)
    }
}
