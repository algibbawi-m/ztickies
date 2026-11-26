import Foundation

/// The plain text of every sticky, folded so that case, accents and character width do not matter.
/// A sticky is folded again only when its text changes; a search is then a plain substring test.
public struct SearchIndex: Sendable {
    private var entries: [UUID: (text: String, folded: String)] = [:]

    public init() {}

    public static func fold(_ text: String) -> String {
        let folded = text.decomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        // The system's folding leaves the Arabic and Hebrew vowel marks in place (found by test).
        // They are optional in writing, so a search must not depend on them. The tatweel only stretches a word.
        guard folded.unicodeScalars.contains(where: isOptionalMark) else { return folded }
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { !isOptionalMark($0) }))
    }

    private static func isOptionalMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0591...0x05C7, 0x0610...0x061A, 0x0640, 0x064B...0x065F, 0x0670, 0x06D6...0x06ED: true
        default: false
        }
    }

    /// Makes the index hold exactly these stickies.
    public mutating func sync(_ notes: [(id: UUID, text: String)]) {
        var next: [UUID: (text: String, folded: String)] = [:]
        next.reserveCapacity(notes.count)
        for note in notes {
            if let known = entries[note.id], known.text == note.text { next[note.id] = known }
            else { next[note.id] = (note.text, Self.fold(note.text)) }
        }
        entries = next
    }

    /// The stickies that hold every word of the search. Nil when there is nothing to search for.
    public func matches(_ query: String) -> Set<UUID>? {
        let words = Self.fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        return Set(entries.compactMap { id, entry in words.allSatisfy { entry.folded.contains($0) } ? id : nil })
    }
}
