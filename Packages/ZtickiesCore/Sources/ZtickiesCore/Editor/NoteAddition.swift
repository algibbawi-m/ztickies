import Foundation

/// Dictated words added to the end of a stored note (docs/plans/2026-11-18-open-board-pointer-plan.md, R10, R11).
/// Undo writes back the stored bytes from before the addition, never a text diff, so nothing else in the note
/// can change with it.
@MainActor
public enum NoteAddition {
    /// Live text has the same insertion point and list marker as the eventual edit, including any blank lines after it.
    public static func preview(in original: String, confirmed: String, provisional: String)
        -> (confirmed: String, provisional: String, following: String) {
        let confirmed = confirmed.trimmingCharacters(in: .whitespacesAndNewlines)
        let provisional = provisional.trimmingCharacters(in: .whitespacesAndNewlines)
        let gap = DictationText.separator(between: confirmed, and: provisional)
        let words = confirmed + gap + provisional
        guard let edit = ListRules.ontoTheEnd(of: original, words: words) else { return (original, "", "") }
        let old = original as NSString
        let start = old.substring(to: edit.range.location) + String(edit.text.dropLast(provisional.count))
        return (start, provisional, old.substring(from: NSMaxRange(edit.range)))
    }
    /// The note's bytes before and after the words. Nil when the words are empty.
    /// `typing` is the editor's plain typing attributes: the new text takes them, with the paragraph style of the
    /// last paragraph, so no bold, colour or link from the end of the note carries over.
    public static func apply(words: String, to rtf: Data, typing: [NSAttributedString.Key: Any]) throws -> (before: Data, after: Data)? {
        let text = try RTFCodec.decode(rtf)
        guard let edit = ListRules.ontoTheEnd(of: text.string, words: words, preservingBoundaryBreaks: true) else { return nil }
        var attributes = typing
        if edit.range.location > 0,
           let style = text.attribute(.paragraphStyle, at: edit.range.location - 1, effectiveRange: nil) {
            attributes[.paragraphStyle] = style
        }
        let note = NSMutableAttributedString(attributedString: text)
        note.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.text, attributes: attributes))
        return (rtf, try RTFCodec.encode(note))
    }

    /// The bytes to write back for Undo: "before", only while the note still holds exactly "after".
    public static func undo(before: Data, after: Data, current: Data) -> Data? {
        current == after ? before : nil
    }
}
