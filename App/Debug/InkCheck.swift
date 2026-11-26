#if DEBUG
import AppKit
import ZtickiesCore

/// The stored-colour rule of Nov 17, on made-up notes in temporary folders only:
/// - the save path: text typed through the real editor in light and dark mode is stored without ink;
/// - display: a file that still carries the ink opens in the current ink; a chosen colour survives opening,
///   a light/dark switch, a format, typing, undo, a save and reopening, and none of the display changes enters
///   the undo history; the next save drops the old ink;
/// - cards and minis: a chosen colour shows, an old file's ink stays the paper's.
/// Run with `-ZtickiesInkCheck YES`. It never opens the owner's notes.
@MainActor
enum InkCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesInkCheck") }
    private static let files = FileManager.default
    private static let red = NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1)
    /// The default inks as a Cocoa RTF colour table writes them, opaque (an entry ends at ";").
    private static let inkEntries = ["\\c11373\\c10588\\c8627;", "\\c95294\\c93725\\c90196;"]

    /// The app runs on an empty notes folder of its own while the check works in folders of its own.
    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = files.temporaryDirectory.appendingPathComponent("Ink-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        report("isolated fixture ready: made-up notes in temporary folders; the owner's notes untouched")
        return store
    }

    static func runIfRequested(store: NoteStore?) {
        guard isRequested, store != nil else { return }
        var passed = 0
        do {
            for dark in [false, true] { try checkTypedIsStoredWithoutInk(dark: dark); passed += 1 }
            try checkChosenColourInEditor(); passed += 1
            try checkColourPanelReachesEditor(); passed += 1
            try checkCards(); passed += 1
            report("PASS all \(passed) ink checks")
        } catch { fail(error.localizedDescription) }
        NSApp.terminate(nil)
    }

    // MARK: Fixtures

    /// The bytes an older build wrote: Cocoa's RTF of the text as the editor held it, ink and all.
    private static func oldRTF(_ text: NSAttributedString) throws -> Data {
        try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// Text as the editor holds it in that appearance: Ztickies' fonts, ink and highlight.
    private static func edited(_ words: String, dark: Bool, _ dress: (NSMutableAttributedString) -> Void = { _ in }) -> NSAttributedString {
        let raw = NSMutableAttributedString(string: words)
        dress(raw)
        return PasteNormalizer.normalize(raw, dark: dark)
    }

    private static func range(_ word: String, in text: NSAttributedString) -> NSRange { (text.string as NSString).range(of: word) }

    private static func isRed(_ value: Any?) -> Bool {
        guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return false }
        return abs(color.redComponent - 0.85) < 0.003 && abs(color.greenComponent - 0.1) < 0.003 && abs(color.blueComponent - 0.1) < 0.003
    }

    // MARK: The save path

    private static func checkTypedIsStoredWithoutInk(dark: Bool) throws {
        let root = files.temporaryDirectory.appendingPathComponent("Ink-save-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
        let note = try drafts.newNote(color: .butter)
        let document = try EditorDocument(note: note, drafts: drafts)
        let editor = editorView(document)
        editor.configure(text: document.text, dark: dark)
        editor.onChange = { document.changed($0) }
        document.textView = editor
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.insertText("Typed \(dark ? "at night" : "by day")\nA second line", replacementRange: editor.selectedRange())
        try check(RTFCodec.isDefaultInk(editor.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil)),
                  "the editor shows the typed words in its ink")
        try check(document.flush(), "the typed sticky saves")
        let data = try Data(contentsOf: store.layout.rtf(note.id))
        let saved = try RTFCodec.decode(data)
        try check(saved.string.hasPrefix("Typed"), "the saved file holds the typed words")
        var colours = 0
        saved.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: saved.length)) { value, _, _ in if value != nil { colours += 1 } }
        try check(colours == 0, "the saved file carries no text colour")
        let text = String(decoding: data, as: UTF8.self)
        try check(!inkEntries.contains { text.contains($0) }, "the saved RTF text names no ink")
        report("PASS typed in \(dark ? "dark" : "light") mode through the editor: stored without ink")
    }

    private static func editorView(_ document: EditorDocument) -> EditorTextView {
        let editor = EditorTextView(usingTextLayoutManager: true)
        editor.frame = CGRect(origin: .zero, size: CGSize(width: Theme.focusMetrics.minimumWidth, height: Theme.focusMetrics.minimumWidth))
        return editor
    }

    // MARK: A chosen colour in the editor

    private static func checkChosenColourInEditor() throws {
        let root = files.temporaryDirectory.appendingPathComponent("Ink-colour-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let made = try store.create(text: "x")
        // An old note written in dark mode, with one word in a colour chosen on purpose.
        let old = NSMutableAttributedString(attributedString: edited("one red word", dark: true))
        old.addAttribute(.foregroundColor, value: red, range: range("red", in: old))
        try oldRTF(old).write(to: store.layout.rtf(made.id))
        try store.load()
        guard let note = store.notes[made.id] else { throw CheckError.failed("fixture note did not load") }
        let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
        let document = try EditorDocument(note: note, drafts: drafts)
        let editor = editorView(document)
        editor.configure(text: document.text, dark: false)
        editor.onChange = { document.changed($0) }
        document.textView = editor
        let undo = try unwrap(editor.undoManager, "undo history")
        func colour(_ word: String) -> Any? {
            editor.textStorage?.attribute(.foregroundColor, at: (editor.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        func inkIs(_ dark: Bool, _ word: String) -> Bool { (colour(word) as? NSColor) == Theme.editorInk(dark: dark) }
        try check(isRed(colour("red")) && inkIs(false, "one") && inkIs(false, "word"), "opened in light: red kept, the rest in the light ink")
        try check(!undo.canUndo, "opening put nothing in the undo history")
        editor.setAppearance(dark: true)
        try check(isRed(colour("red")) && inkIs(true, "one"), "switched to dark: red kept, the rest in the dark ink")
        editor.setAppearance(dark: false)
        try check(isRed(colour("red")) && inkIs(false, "one"), "switched back to light")
        try check(!undo.canUndo, "switching light and dark put nothing in the undo history")
        // A format on the red word goes through the editor's replace path.
        editor.setSelectedRange((editor.string as NSString).range(of: "red"))
        editor.toggleNoteBold(nil)
        try check(isRed(colour("red")), "bold on the red word keeps it red")
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        undo.beginUndoGrouping()
        editor.insertText(" and more", replacementRange: editor.selectedRange())
        undo.endUndoGrouping()
        editor.breakUndoCoalescing()
        try check(inkIs(false, "more"), "typed after a plain word: in the ink")
        editor.setAppearance(dark: true)
        editor.undo(nil)
        try check(isRed(colour("red")) && inkIs(true, "one"), "undo in dark: red kept, the rest in the dark ink")
        editor.redo(nil)
        try check(document.flush(), "saves")
        let data = try Data(contentsOf: store.layout.rtf(note.id))
        let saved = try RTFCodec.decode(data)
        try check(saved.string == "one red word and more", "saved words")
        try check(isRed(saved.attribute(.foregroundColor, at: range("red", in: saved).location, effectiveRange: nil)), "saved: red kept")
        try check(!RTFCodec.hasDefaultInk(saved), "saved: no default ink")
        // Reopen, as after quitting.
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        let reopened = editorView(document)
        reopened.configure(text: try RTFCodec.decode(try unwrap(fresh.notes[note.id], "reopened note").rtfData), dark: true)
        let at = (reopened.string as NSString).range(of: "red").location
        try check(isRed(reopened.textStorage?.attribute(.foregroundColor, at: at, effectiveRange: nil)), "reopened in dark: red kept")
        try check((reopened.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == Theme.editorInk(dark: true),
                  "reopened in dark: the rest in the dark ink")
        report("PASS a chosen colour survives opening, light/dark switches, bold, typing, undo, saving and reopening; "
               + "display changes stay out of the undo history")
    }

    // MARK: Can a person choose a colour?

    /// The editor keeps the stock right-click menu of a rich text view, whose Font submenu has Show Colors,
    /// and the colour panel's `changeColor:` colours the selection. Only the physical right-click is not driven.
    private static func checkColourPanelReachesEditor() throws {
        let root = files.temporaryDirectory.appendingPathComponent("Ink-panel-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
        let note = try drafts.newNote(color: .butter)
        let document = try EditorDocument(note: note, drafts: drafts)
        let editor = editorView(document)
        editor.configure(text: document.text, dark: true)
        editor.onChange = { document.changed($0) }
        document.textView = editor
        editor.insertText("pick a colour", replacementRange: NSRange(location: 0, length: 0))
        let event = try unwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [],
                                                  timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                                  clickCount: 1, pressure: 1), "right-click event")
        func offers(_ menu: NSMenu?, _ action: Selector) -> Bool {
            menu?.items.contains { $0.action == action || offers($0.submenu, action) } ?? false
        }
        let menu = editor.menu(for: event)
        try check(offers(menu, NSSelectorFromString("orderFrontColorPanel:")), "the editor's right-click menu offers Show Colors")
        try check(editor.usesFontPanel, "the editor answers the Fonts and Colors panels")
        let word = (editor.string as NSString).range(of: "colour")
        editor.setSelectedRange(word)
        let panel = NSColorPanel.shared
        panel.color = red
        editor.changeColor(panel)
        try check(isRed(editor.textStorage?.attribute(.foregroundColor, at: word.location, effectiveRange: nil)), "the colour panel colours the word")
        try check(document.flush(), "saves")
        let saved = try RTFCodec.decode(Data(contentsOf: store.layout.rtf(note.id)))
        try check(isRed(saved.attribute(.foregroundColor, at: word.location, effectiveRange: nil)), "the chosen colour is saved")
        try check(saved.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil, "the other words are saved without ink")
        report("PASS a person can choose a text colour: the right-click menu offers Show Colors, the colour panel colours "
               + "the word and the colour is saved; the physical right-click remains manual")
    }

    // MARK: Cards and minis

    private static func checkCards() throws {
        let text = NSMutableAttributedString(string: "one red word")
        text.addAttribute(.foregroundColor, value: red, range: range("red", in: text))
        let runs = CardText.lines(from: text).first?.runs ?? []
        try check(runs.contains { $0.text == "red" && isRed($0.color) }, "a card's red run carries its colour")
        try check(runs.filter { $0.text != "red" }.allSatisfy { $0.color == nil }, "a card's other runs take the paper's ink")
        for dark in [false, true] {
            // A file that still carries the light or the dark ink, read back as a card reads it.
            let inked = try RTFCodec.decode(oldRTF(edited("plain words", dark: dark)))
            try check(CardText.lines(from: inked).first?.runs.allSatisfy { $0.color == nil } == true,
                      "an old file's \(dark ? "dark" : "light") ink is not a chosen colour on a card")
        }
        report("PASS cards and minis show a chosen colour; the default ink stays the paper's")
    }

    // MARK: Helpers

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func check(_ condition: Bool, _ label: String) throws {
        guard condition else { throw CheckError.failed(label) }
    }

    private static func unwrap<T>(_ value: T?, _ label: String) throws -> T {
        guard let value else { throw CheckError.failed("missing \(label)") }
        return value
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesInkCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
