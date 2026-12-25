import Foundation
import SwiftData

/// SPEC §11: local data lifecycle controls — no cloud, deletable on demand.
enum DataCleanup {
    /// Deletes ALL history: observations with their identifications and price
    /// estimates, plus sessions. Settings are kept.
    ///
    /// Children are deleted first, then parents, each as an individual
    /// `context.delete(_:)` rather than `context.delete(model:)`. Batch delete
    /// is unreliable with `@Relationship(deleteRule: .cascade)` across
    /// SwiftData versions (observed on iOS 17+): it bypasses cascade/nullify
    /// and leaves inconsistent state.
    /// TODO(Phase 3): also delete cached image files referenced by
    /// `ProductObservation.imageReference`.
    static func deleteAllHistory(in context: ModelContext) throws {
        for object in try context.fetch(FetchDescriptor<ProductIdentification>()) {
            context.delete(object)
        }
        for object in try context.fetch(FetchDescriptor<PriceEstimate>()) {
            context.delete(object)
        }
        for object in try context.fetch(FetchDescriptor<ProductObservation>()) {
            context.delete(object)
        }
        for object in try context.fetch(FetchDescriptor<ScanSession>()) {
            context.delete(object)
        }
        try context.save()
    }
}
