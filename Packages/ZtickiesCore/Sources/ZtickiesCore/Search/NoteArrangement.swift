import Foundation

/// How the spread and the peek show the stickies. My order is the owner's own; a date order is a view
/// beside it that changes nothing on disk (SPATIAL.md 4.2).
public enum NoteArrangement: String, CaseIterable, Sendable {
    case myOrder, createdNewest, createdOldest, editedNewest, editedOldest

    public var isDateView: Bool { self != .myOrder }

    /// `notes` come in My order. Pinned stickies stay first; stickies with the same date keep My order.
    /// `textEdited` says when a sticky's text last changed.
    @MainActor
    public func arranged(_ notes: [Note], textEdited: (UUID) -> Date) -> [Note] {
        guard isDateView else { return notes }
        let newestFirst = self == .createdNewest || self == .editedNewest
        let byText = self == .editedNewest || self == .editedOldest
        let keyed = notes.enumerated().map { (place: $0.offset, note: $0.element, date: byText ? textEdited($0.element.id) : $0.element.details.created) }
        return keyed.sorted { a, b in
            if a.note.details.pinned != b.note.details.pinned { return a.note.details.pinned }
            if a.date != b.date { return newestFirst ? a.date > b.date : a.date < b.date }
            return a.place < b.place
        }.map(\.note)
    }
}
