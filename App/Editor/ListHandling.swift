import AppKit
import ZtickiesCore

/// How a list line is set: wrapped lines start under the item's text, not under its marker.
/// The style follows from the text alone, so it never needs saving, undoing or migrating.
@MainActor
enum ListStyle {
    static func indent(for marker: ListMarker) -> CGFloat { Theme.markerWidth(marker, size: Theme.editorFont) }

    /// Gives each paragraph that touches `range` the indent its first characters ask for.
    static func restyle(_ text: NSMutableAttributedString, in range: NSRange, dark: Bool) {
        let string = text.mutableString
        guard string.length > 0 else { return }
        let start = min(range.location, string.length)
        let whole = string.paragraphRange(for: NSRange(location: start, length: min(range.length, string.length - start)))
        var location = whole.location
        while location < NSMaxRange(whole) {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            let indent = ListRules.prefix(in: string, paragraph: paragraph).map { indent(for: $0.marker) } ?? 0
            var same = NSRange()
            let current = text.attribute(.paragraphStyle, at: paragraph.location, longestEffectiveRange: &same, in: paragraph) as? NSParagraphStyle
            if current == nil || current!.headIndent != indent || current!.firstLineHeadIndent != 0
                || !current!.textLists.isEmpty || NSMaxRange(same) < NSMaxRange(paragraph) {
                let base = current ?? Theme.editorAttributes(dark: dark)[.paragraphStyle] as! NSParagraphStyle
                let style = base.mutableCopy() as! NSMutableParagraphStyle
                style.headIndent = indent
                style.firstLineHeadIndent = 0
                style.textLists = []
                style.tabStops = []
                text.addAttribute(.paragraphStyle, value: style, range: paragraph)
            }
            location = NSMaxRange(paragraph)
        }
    }
}

extension EditorTextView: @preconcurrency NSTextStorageDelegate {
    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                     range: NSRange, changeInLength: Int) {
        // Attributes only: the text itself must not change while an edit is being processed.
        // Live dictated words are only shown (plan R18): restyling around them would change the paragraph a cancel
        // must give back exactly. The words are styled when they go in at the release.
        guard mask.contains(.editedCharacters), !applyingLiveWords else { return }
        ListStyle.restyle(storage, in: range, dark: dark)
        lastEditLocation = range.location
    }
}

/// Lists and checkboxes (PLAN.md 5.6). The rules live in ZtickiesCore's ListRules; this applies them to the view.
extension EditorTextView {
    override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText(), let edit = ListRules.newline(in: string, selection: selectedRange()) else {
            super.insertNewline(sender)
            return
        }
        apply([edit], action: "Typing")
        setSelectedRange(NSRange(location: edit.range.location + (edit.text as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    override func deleteBackward(_ sender: Any?) {
        guard !hasMarkedText(), let edit = ListRules.backspace(in: string, selection: selectedRange()) else {
            super.deleteBackward(sender)
            return
        }
        apply([edit], action: "Typing")
    }

    override func insertText(_ insert: Any, replacementRange: NSRange) {
        super.insertText(insert, replacementRange: replacementRange)
        let typed = insert as? String ?? (insert as? NSAttributedString)?.string
        let caret = selectedRange()
        guard typed == " ", !hasMarkedText(), caret.length == 0 else { return }
        // "- " and "[] " at the start of a line become a bullet and a checkbox.
        let text = string as NSString
        let line = text.paragraphRange(for: NSRange(location: caret.location, length: 0))
        let start = NSRange(location: line.location, length: caret.location - line.location)
        guard let marker = ListRules.shortcut(typed: text.substring(with: start)) else { return }
        apply([ListEdit(range: start, text: marker)], action: "List")
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, event.modifierFlags.intersection([.shift, .command]).isEmpty,
           let box = box(at: convert(event.locationInWindow, from: nil)) {
            tick(at: box)
            return
        }
        super.mouseDown(with: event)
    }

    /// The checkbox under a point, as the index of its character.
    func box(at point: CGPoint) -> Int? {
        guard !hasMarkedText(), let window else { return nil }
        let length = (string as NSString).length
        guard let start = ListRules.box(in: string, line: min(characterIndexForInsertion(at: point), length)) else { return nil }
        let onScreen = firstRect(forCharacterRange: NSRange(location: start, length: 1), actualRange: nil)
        let rect = convert(window.convertFromScreen(onScreen), from: nil)
        return rect.insetBy(dx: -Theme.checkboxSlop, dy: -Theme.checkboxSlop).contains(point) ? start : nil
    }

    func tick(at index: Int) {
        guard let edit = ListRules.tick(in: string, at: index) else { return }
        apply([edit], action: "Tick")
    }

    /// Ticks or unticks the caret's line: the keyboard's way to do what a click on the box does.
    @objc func toggleNoteTick(_ sender: Any?) {
        guard !hasMarkedText(), let box = ListRules.box(in: string, line: selectedRange().location) else { return }
        tick(at: box)
    }

    @objc func toggleNoteChecklist(_ sender: Any?) { toggleList(.checkbox) }
    @objc func toggleNoteBullets(_ sender: Any?) { toggleList(.bullet) }
    @objc func toggleNoteNumbers(_ sender: Any?) { toggleList(.number) }

    func toggleList(_ kind: ListKind) {
        guard !hasMarkedText() else { return }
        apply(ListRules.toggle(kind, in: string, selection: selectedRange()), action: "List")
        publishFormat()
    }

    /// The kind of list the caret's line is, for the format bar.
    var currentList: ListKind? {
        let text = string as NSString
        let location = min(selectedRange().location, text.length)
        return ListRules.prefix(in: text, paragraph: text.paragraphRange(for: NSRange(location: location, length: 0)))?.marker.kind
    }

    /// Applies list edits as one undoable step and keeps the selection on the same text.
    func apply(_ edits: [ListEdit], action: String) {
        guard let storage = textStorage, !edits.isEmpty else { return }
        var start = selectedRange().location, end = NSMaxRange(selectedRange())
        func moved(_ position: Int, by edit: ListEdit) -> Int {
            let length = (edit.text as NSString).length
            if position >= NSMaxRange(edit.range) { return position + length - edit.range.length }
            return position <= edit.range.location ? position : edit.range.location + length
        }
        let attributes = Theme.editorAttributes(dark: dark)
        applyingListEdits = true
        // Last edit first, so the earlier ranges still point at the right text.
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            guard shouldChangeText(in: edit.range, replacementString: edit.text) else { continue }
            undoManager?.setActionName(action)
            storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.text, attributes: attributes))
            start = moved(start, by: edit)
            end = moved(end, by: edit)
            didChangeText()
        }
        applyingListEdits = false
        setSelectedRange(NSRange(location: start, length: max(0, end - start)))
        keepNumbersInStep()
    }

    /// After an edit, the numbered lines around the caret count up by one again.
    func keepNumbersInStep() {
        guard !applyingListEdits, !hasMarkedText(), undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        let edits = ListRules.renumber(in: string, around: selectedRange().location)
        guard !edits.isEmpty else { return }
        apply(edits, action: "Typing")
    }
}
