import Foundation

/// A dictation into the sticky open in Focus (docs/plans/2026-11-18-open-board-pointer-plan.md, R18): the words go
/// in at the caret and replace a selection. While the person speaks, the live words stand in the text where the
/// selection was; they are shown only, never saved. At the release the original text comes back first and the words
/// go in as one edit, so they are one undo step and save as typing does. A cancel gives the original text and
/// selection back exactly.
///
/// Spaces around the words (orchestrator's rule, task 19): one space goes before the words when the character before
/// the caret is there and is not whitespace, a line break, an opening bracket or an opening quote; one space goes after
/// them when the character after the caret (after a replaced selection) is a letter or a digit. So no space is added at
/// the start of the text or a line, before a line break, at the end of the text, or before punctuation. The words
/// themselves are not changed. The live words and the release's edit get the same spaces, and the live range holds
/// them, so each live edit still replaces the last live text whole.
///
/// Ranges are in UTF-16 units, as `NSString` and the text view count them. All edits are worked out on the plain
/// text; the editor applies them to its rich text.
public struct CaretDictation: Equatable, Sendable {
    /// The selection at the hold, held to the text: where the words go, and what a cancel selects again.
    public let selection: NSRange
    /// The selected text taken out for the session, kept so a cancel or the release can put it back.
    public let taken: String
    /// Where the live words stand in the text as it is shown now. At the hold, before any edit, it is the selection.
    public private(set) var live: NSRange
    /// A space goes before the words: worked out once from the text at the hold.
    public let spaceBefore: Bool
    /// A space goes after the words: worked out once from the text at the hold.
    public let spaceAfter: Bool
    private let listNeedsLeadingBreak: Bool
    private let listNeedsTrailingBreak: Bool
    private let emptyMarkerLength: Int

    /// The live words as one edit to the text as shown, and the part of them that may still change.
    public struct Shown: Equatable, Sendable {
        /// Replaces the last live words (or, the first time, the selection) with the new ones.
        public let edit: ListEdit
        /// The provisional words and the space before them, in the text after `edit`: drawn lighter.
        public let provisional: NSRange
    }

    public init(text: String, selection: NSRange) {
        let length = (text as NSString).length
        let start = min(max(0, selection.location), length)
        let held = NSRange(location: start, length: min(max(0, selection.length), length - start))
        self.selection = held
        taken = (text as NSString).substring(with: held)
        live = held
        let string = text as NSString
        let before = string.substring(to: held.location)
        let after = string.substring(from: NSMaxRange(held))
        spaceBefore = before.last.map(Self.takesSpaceAfter) ?? false
        spaceAfter = after.first.map { $0.isLetter || $0.isNumber } ?? false
        listNeedsLeadingBreak = before.last.map { !$0.isNewline } ?? false
        listNeedsTrailingBreak = after.first.map { !$0.isNewline } ?? false
        // Only consume an existing marker when the insertion would otherwise leave two markers on an empty line.
        let lineStart = before.lastIndex(where: \.isNewline).map { before.index(after: $0) } ?? before.startIndex
        let line = before[lineStart...]
        let lineLength = line.utf16.count
        if !listNeedsTrailingBreak, ListRules.prefix(of: String(line))?.length == lineLength {
            emptyMarkerLength = lineLength
        } else {
            emptyMarkerLength = 0
        }
    }

    /// Whether a character before the caret wants a space between it and the words.
    private static func takesSpaceAfter(_ character: Character) -> Bool {
        let openers: Set<Character> = ["(", "[", "{", "\u{201C}", "\u{2018}", "\u{00AB}"]
        return !character.isWhitespace && !character.isNewline && !openers.contains(character)
    }

    /// The words with the spaces the text around the caret asks for; no spaces for no words.
    private func needsLeadingSpace(_ words: String) -> Bool {
        guard spaceBefore, let first = words.first else { return false }
        return !first.isWhitespace && (!".,;:!?".contains(first) || DictationText.startsWithDecimalFraction(words[...]))
    }

    private func padded(_ words: String) -> String {
        guard let last = words.last else { return "" }
        return (needsLeadingSpace(words) ? " " : "") + words + (spaceAfter && !last.isWhitespace ? " " : "")
    }

    /// The live words as they are now. Called at the hold with no words, to take the selection out, and then at
    /// every change of the words. The words are trimmed and joined as the saved words are (`DictationText`), so the
    /// live text is the text the release puts in.
    public mutating func show(confirmed: String, provisional: String) -> Shown {
        let settled = Self.trimmed(confirmed), guess = Self.trimmed(provisional)
        let gap = DictationText.separator(between: settled, and: guess)
        let words = settled + gap + guess
        let text = padded(words)
        let edit = ListEdit(range: live, text: text)
        live = NSRange(location: selection.location, length: (text as NSString).length)
        // The provisional words and the gap before them; the added spaces are not marked.
        let lead = needsLeadingSpace(words) ? 1 : 0
        let settledLength = (settled as NSString).length
        return Shown(edit: edit, provisional: NSRange(location: selection.location + lead + settledLength,
                                                       length: ((gap + guess) as NSString).length))
    }

    /// Puts the original text back in place of the live words, and the selection to set after it: for a cancel, and
    /// before the release's one edit.
    public func restore() -> (edit: ListEdit, selection: NSRange) {
        (ListEdit(range: live, text: taken), selection)
    }

    /// The release's one edit, to the original text (after `restore()`): the trimmed words, with their spaces, in
    /// place of the selection.
    /// Nil when no word was said; then `restore()` alone leaves the text and the selection as they were.
    public func commit(_ words: String, preservingBoundaryBreaks: Bool = false) -> ListEdit? {
        let text = preservingBoundaryBreaks ? words : Self.trimmed(words)
        if ListRules.prefix(of: text) != nil {
            let range = NSRange(location: selection.location - emptyMarkerLength, length: selection.length + emptyMarkerLength)
            let lead = listNeedsLeadingBreak && emptyMarkerLength == 0 ? "\n" : ""
            let tail = listNeedsTrailingBreak && text.last?.isNewline != true ? "\n" : ""
            return ListEdit(range: range, text: lead + text + tail)
        }
        return text.isEmpty ? nil : ListEdit(range: selection, text: padded(text))
    }

    private static func trimmed(_ words: String) -> String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
}
