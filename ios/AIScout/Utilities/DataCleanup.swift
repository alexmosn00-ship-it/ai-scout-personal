import Foundation
import SwiftData

/// SPEC §11: local data lifecycle controls — no cloud, deletable on demand.
enum DataCleanup {
    /// Deletes ALL history: observations with their identifications and price
    /// estimates, plus sessions. Settings are kept.
    ///
    /// Children are deleted explicitly (in dependency order) rather than
    /// relying on bulk-delete cascade behavior, which has been unreliable
    /// across iOS 17 minor versions.
    /// TODO(Phase 3): also delete cached image files referenced by
    /// `ProductObservation.imageReference`.
    static func deleteAllHistory(in context: ModelContext) throws {
        try context.delete(model: ProductIdentification.self)
        try context.delete(model: PriceEstimate.self)
        try context.delete(model: ProductObservation.self)
        try context.delete(model: ScanSession.self)
        try context.save()
    }
}
