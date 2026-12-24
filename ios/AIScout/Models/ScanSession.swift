import Foundation
import SwiftData

/// One scanning outing (SPEC §3 "Session" — named `ScanSession` to avoid the
/// generic "Session"). Deleting a session cascades to its observations.
@Model
final class ScanSession {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    /// Optional free-text note, e.g. "Sunday flea market".
    var note: String?

    @Relationship(deleteRule: .cascade, inverse: \ProductObservation.session)
    var observations: [ProductObservation]

    var isActive: Bool { endedAt == nil }

    init(id: UUID = UUID(),
         startedAt: Date = Date(),
         note: String? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = nil
        self.note = note
        self.observations = []
    }
}
