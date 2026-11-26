import Foundation

/// Device-local information for undoing one reminder during the toast's lifetime.
public struct ReminderUndoRecord: Codable, Equatable, Sendable {
    public let identifier: String
    public let note: UUID
    public let date: Date
    public let expiresAt: Date

    public init(identifier: String, note: UUID, date: Date, expiresAt: Date) {
        self.identifier = identifier
        self.note = note
        self.date = date
        self.expiresAt = expiresAt
    }

    public func isAvailable(at time: Date) -> Bool { time < expiresAt }
}
