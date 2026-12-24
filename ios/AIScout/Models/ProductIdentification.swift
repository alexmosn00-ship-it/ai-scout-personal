import Foundation
import SwiftData

/// Which engine produced an identification (SPEC §4 levels).
enum IdentificationEngine: String, Codable, CaseIterable {
    /// Apple Vision OCR / barcode reading (Phase 3).
    case localVision
    /// Core ML lightweight classification (Phase 3).
    case localCoreML
    /// Optional cloud VLM verification (Phase 4, budget-capped).
    case cloud
    /// Typed by the user.
    case manual
}

/// What the app thinks the observed product is (SPEC §4 Level 2).
@Model
final class ProductIdentification {
    var id: UUID
    var createdAt: Date
    var category: String?
    var brand: String?
    var productName: String?
    var model: String?
    /// SKU or serial number, when visible (SPEC §4).
    var sku: String?
    var serialNumber: String?
    /// Free text, e.g. "1990s" — more honest than a fake year.
    var approximateAge: String?
    var condition: String?
    var completeness: String?
    /// 0…1 identification confidence (SPEC §6).
    var confidence: Double
    var engineRaw: String

    var observation: ProductObservation?

    var engine: IdentificationEngine {
        get { IdentificationEngine(rawValue: engineRaw) ?? .localVision }
        set { engineRaw = newValue.rawValue }
    }

    /// Compact human label for lists, e.g. "Nintendo Game Boy DMG-01".
    var displayName: String? {
        let parts = [brand, productName, model]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    init(id: UUID = UUID(),
         createdAt: Date = Date(),
         category: String? = nil,
         brand: String? = nil,
         productName: String? = nil,
         model: String? = nil,
         sku: String? = nil,
         serialNumber: String? = nil,
         approximateAge: String? = nil,
         condition: String? = nil,
         completeness: String? = nil,
         confidence: Double = 0,
         engine: IdentificationEngine = .localVision) {
        self.id = id
        self.createdAt = createdAt
        self.category = category
        self.brand = brand
        self.productName = productName
        self.model = model
        self.sku = sku
        self.serialNumber = serialNumber
        self.approximateAge = approximateAge
        self.condition = condition
        self.completeness = completeness
        self.confidence = confidence
        self.engineRaw = engine.rawValue
        self.observation = nil
    }
}
