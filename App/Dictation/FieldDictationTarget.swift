import AppKit
import ZtickiesCore

/// AppKit can reuse the same field editor when focus moves between controls in one window.
@MainActor
final class FieldDictationTarget {
    private weak var field: NSTextField?
    private weak var editor: NSTextView?
    private let value: String
    private let selection: NSRange
    private let singleLine: Bool

    private init(field: NSTextField?, editor: NSTextView) {
        self.field = field
        self.editor = editor
        value = editor.string
        selection = editor.selectedRange()
        singleLine = field != nil
    }

    static func focusedControl() -> (field: NSTextField, editor: NSTextView)? {
        guard let key = NSApp.keyWindow else { return nil }
        let window = key.attachedSheet ?? key
        guard window.isKeyWindow, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        let field = (editor.delegate as? NSTextField).flatMap { $0.currentEditor() === editor ? $0 : nil }
            ?? window.contentView.flatMap { owner(of: editor, in: $0) }
        guard let field, field.isEnabled, field.isEditable else { return nil }
        return (field, editor)
    }

    static func capture(field: NSTextField, editor: NSTextView) -> FieldDictationTarget {
        FieldDictationTarget(field: field, editor: editor)
    }

    static func captureNoteEditor() -> FieldDictationTarget? {
        guard let window = NSApp.keyWindow, window.isKeyWindow,
              let editor = window.firstResponder as? EditorTextView,
              editor.isEditable, !editor.hasMarkedText() else { return nil }
        return FieldDictationTarget(field: nil, editor: editor)
    }

    private static func owner(of editor: NSTextView, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.currentEditor() === editor { return field }
        return view.subviews.lazy.compactMap { owner(of: editor, in: $0) }.first
    }

    func insert(_ text: String) -> Bool {
        guard let editor, editor.isEditable, !editor.hasMarkedText(),
              editor.string == value, editor.selectedRange() == selection else { return false }
        if singleLine {
            guard let field, let current = Self.focusedControl(),
                  current.field === field, current.editor === editor else { return false }
        } else {
            guard let window = NSApp.keyWindow, window.isKeyWindow, window.firstResponder === editor else { return false }
        }
        let replacement = singleLine ? DictationText.singleLine(text) : text
        guard !replacement.isEmpty else { return true }
        let original = value as NSString
        guard selection.location <= original.length, selection.length <= original.length - selection.location else { return false }
        if let noteEditor = editor as? EditorTextView {
            let words = NSAttributedString(string: replacement, attributes: noteEditor.typingAttributes)
            noteEditor.breakUndoCoalescing()
            defer { noteEditor.breakUndoCoalescing() }
            return noteEditor.replace(selection, with: words, action: "Dictation")
        }
        editor.allowsUndo = true
        // One Undo restores the selection, even if the last edit in the field was ordinary typing.
        editor.breakUndoCoalescing()
        editor.insertText(replacement, replacementRange: selection)
        editor.breakUndoCoalescing()
        return editor.string == original.replacingCharacters(in: selection, with: replacement)
    }
}
