import AppKit
import SwiftUI
import ZtickiesCore

struct FormatState: Equatable {
    var bold = false, italic = false, underline = false, strike = false, highlight = false
    /// The kind of list the caret's line is, if it is one.
    var list: ListKind?
}

/// Lives beyond the native view so an encoding or disk error cannot discard the latest text.
@MainActor @Observable
final class EditorDocument: Identifiable {
    let id: UUID
    var colorIndex: Int
    var pinned: Bool
    /// What the format bar shows as active: the selection's formats, or the typing formats.
    var format = FormatState()
    var text: NSAttributedString
    var contentHeight: CGFloat = 0
    private var dirty = false
    /// Writing that the last save could not store. Such a sticky must never be thrown away as "left empty".
    var holdsUnsavedText: Bool { dirty }
    @ObservationIgnored weak var textView: EditorTextView?
    @ObservationIgnored private let drafts: NoteDrafts
    @ObservationIgnored var encode: @MainActor (NSAttributedString) throws -> Data = RTFCodec.encode
    @ObservationIgnored var onError: ((any Error) -> Void)?

    init(note: Note, drafts: NoteDrafts) throws {
        id = note.id
        colorIndex = Preferences.shownIndex(of: note)
        pinned = note.details.pinned
        text = try RTFCodec.decode(note.rtfData)
        self.drafts = drafts
    }

    func changed(_ value: NSAttributedString) {
        dirty = true
        text = value.copy() as! NSAttributedString
        do { try drafts.update(id: id, rtfData: encode(text)) }
        catch { onError?(error) }
    }

    @discardableResult
    func flush() -> Bool {
        // Commit marked text before saving/tearing down its view; do not interrupt composition on updates.
        if let view = textView, view.hasMarkedText() { view.unmarkText(); dirty = true }
        guard dirty else { return true }
        // Live dictated words are not the note's until their release (open-board plan R18): never stored here.
        if let view = textView { text = view.savedText }
        do {
            try drafts.update(id: id, rtfData: encode(text))
            try drafts.flush()
            dirty = false
            return true
        } catch { onError?(error); return false }
    }
}
