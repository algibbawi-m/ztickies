import Foundation

/// The words of one dictation. The engine sends provisional words, which each replace the last, and final
/// segments, which are kept in order. Segments are joined with one space, with no space before a segment
/// that starts with punctuation.
public struct DictationText: Equatable, Sendable {
    public private(set) var confirmed = ""
    public private(set) var provisional = ""
    private var latestProvisionalWasEmpty = false

    public init() {}

    /// What the slip shows: the confirmed words, then the provisional ones.
    public var shown: String { Self.join(confirmed, provisional) }

    public mutating func receive(_ text: String, final: Bool) {
        let segment = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if final {
            confirmed = Self.join(confirmed, segment)
            provisional = ""
            latestProvisionalWasEmpty = false
        } else {
            // A live pass can hear nothing while revising the same stretch of audio.
            latestProvisionalWasEmpty = segment.isEmpty
            if !segment.isEmpty { provisional = segment }
        }
    }

    /// One recognition pass can confirm an older segment and revise the tail together.
    public mutating func receive(confirmed segment: String?, provisional tail: String) {
        if let segment { receive(segment, final: true) }
        receive(tail, final: false)
    }

    /// One text for the whole session (the built-in engine's last pass over all of it, orchestrator's ruling 9):
    /// it replaces every word shown. Let an empty result retract a guess only if the latest live pass also heard nothing.
    public mutating func replaceAll(with text: String) {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !whole.isEmpty else {
            if latestProvisionalWasEmpty { provisional = "" }
            return
        }
        confirmed = whole
        provisional = ""
        latestProvisionalWasEmpty = false
    }

    /// The text to save, or nil when nothing was said. The dictation flow keeps the provisional words in every
    /// case, a cut-off or an engine failure too (losing the last words is worse, orchestrator's ruling 10).
    public func result(keepProvisional: Bool) -> String? {
        let text = keepProvisional ? shown : confirmed
        return text.isEmpty ? nil : SpokenFormatting.format(text)
    }

    /// A line break goes in as a space in a field so it cannot submit the field like Return.
    public static func singleLine(_ formatted: String) -> String {
        formatted.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// What goes between two segments: one space, or nothing when either is empty, the second starts with
    /// punctuation, or a line break sits between them (a spoken "new line": a space there would indent the line).
    /// The slip uses it to draw confirmed and provisional words in two inks.
    public static func separator(between head: String, and tail: String) -> String {
        guard let first = tail.first, let last = head.last, !first.isNewline, !last.isNewline else { return "" }
        let noSpace: Set<Character> = [",", ".", ";", ":", "!", "?"]
        return noSpace.contains(first) && !startsWithDecimalFraction(tail[...]) ? "" : " "
    }

    /// A leading decimal point belongs to the number, including when speech arrives in separate segments.
    static func startsWithDecimalFraction(_ text: Substring) -> Bool {
        text.first == "." && text.dropFirst().first?.isNumber == true
    }

    private static func join(_ head: String, _ tail: String) -> String {
        head + separator(between: head, and: tail) + tail
    }
}
