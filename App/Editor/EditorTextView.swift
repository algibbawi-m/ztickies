import AppKit
import ZtickiesCore

/// The only live note text view. Keyboard input stays in the panel's normal responder chain.
@MainActor
final class EditorTextView: NSTextView {
    private let noteUndo = UndoManager()
    var onChange: ((NSAttributedString) -> Void)?
    var onHeight: ((CGFloat) -> Void)?
    var onFormat: ((FormatState) -> Void)?
    var onRestoreDone: (() -> Void)?
    var dark = false
    var enteringLink = false
    private var configured = false
    private var pendingAppearance: Bool?
    var onWindowReady: (() -> Void)?
    var preparedForWindow = false
    private var preparationScheduled = false
    /// True while list edits are applied, so that renumbering waits until all of them are in.
    var applyingListEdits = false
    /// Where the latest edit began, for the title's weight (EditorDisplay).
    var lastEditLocation = 0
    override var undoManager: UndoManager? { noteUndo }

    override func menu(for event: NSEvent) -> NSMenu? {
        let original = super.menu(for: event)
        guard onRestoreDone != nil else { return original }
        let menu = (original?.copy() as? NSMenu) ?? NSMenu()
        let restore = NSMenuItem(title: "Restore", action: #selector(restoreDone), keyEquivalent: "")
        restore.target = self
        menu.insertItem(restore, at: 0)
        return menu
    }

    @objc private func restoreDone() { onRestoreDone?() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { scheduleWindowPreparation() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if window != nil { scheduleWindowPreparation() }
    }

    func scheduleWindowPreparation() {
        guard !preparedForWindow, !preparationScheduled else { return }
        preparationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            onWindowReady?()
            preparationScheduled = false
        }
    }

    // The non-activating panel's window manager is not this note's private undo history.
    // While live dictated words show, undo waits: its recorded ranges are for the text without them.
    @objc func undo(_ sender: Any?) {
        guard noteUndo.canUndo, !showsLiveWords else { return }
        breakUndoCoalescing()
        noteUndo.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard noteUndo.canRedo, !showsLiveWords else { return }
        breakUndoCoalescing()
        noteUndo.redo()
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undo(_:)) { return noteUndo.canUndo && !showsLiveWords }
        if item.action == #selector(redo(_:)) { return noteUndo.canRedo && !showsLiveWords }
        if item.action == #selector(copy(_:)) { return !string.isEmpty }
        return super.validateMenuItem(item)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) { return noteUndo.canUndo && !showsLiveWords }
        if item.action == #selector(redo(_:)) { return noteUndo.canRedo && !showsLiveWords }
        return super.validateUserInterfaceItem(item)
    }

    func configure(text: NSAttributedString, dark: Bool, padding: CGFloat = Theme.focusPadding) {
        guard !configured else { return }
        configured = true
        self.dark = dark
        isRichText = true
        importsGraphics = false
        allowsImageEditing = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticLinkDetectionEnabled = true
        writingToolsBehavior = .none
        drawsBackground = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = .zero
        maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = CGSize(width: padding, height: padding)
        textContainer?.widthTracksTextView = true
        textContainer?.lineFragmentPadding = 0
        textContainer?.containerSize = CGSize(width: max(1, frame.width - 2 * padding), height: CGFloat.greatestFiniteMagnitude)
        defaultParagraphStyle = Theme.editorAttributes(dark: dark)[.paragraphStyle] as? NSParagraphStyle
        // Display only: the title's weight, checklist circles and tag capsules (EditorDisplay).
        textContentStorage?.delegate = self
        textLayoutManager?.delegate = self
        // A stored run with no colour, or an older file's ink, shows in this appearance's ink; a chosen colour stays.
        textStorage?.setAttributedString(PasteNormalizer.normalize(text, dark: dark, keepChosenColours: true))
        textStorage?.delegate = self
        typingAttributes = Theme.editorAttributes(dark: dark)
        insertionPointColor = Theme.editorInk(dark: dark)
        linkTextAttributes = [.foregroundColor: Theme.editorInk(dark: dark), .underlineStyle: NSUnderlineStyle.single.rawValue]
        setAccessibilityLabel("Sticky text")
        // Undo may restore an older appearance after the text-change hook; repair only its colours afterwards.
        NotificationCenter.default.addObserver(self, selector: #selector(didReplayUndo(_:)),
                                              name: .NSUndoManagerDidUndoChange, object: noteUndo)
        NotificationCenter.default.addObserver(self, selector: #selector(didReplayUndo(_:)),
                                              name: .NSUndoManagerDidRedoChange, object: noteUndo)
    }

    func setAppearance(dark: Bool) {
        pendingAppearance = dark
        guard self.dark != dark else { pendingAppearance = nil; return }
        // Keep the request pending until composition commits; only then record the applied appearance.
        // Live dictated words hold it too: a cancel must put back the text exactly as it was at the hold.
        guard !hasMarkedText(), !showsLiveWords, let storage = textStorage else { return }
        self.dark = dark
        pendingAppearance = nil
        let normalized = PasteNormalizer.normalize(storage, dark: dark, keepChosenColours: true)
        let selection = selectedRanges
        noteUndo.disableUndoRegistration()
        storage.setAttributedString(normalized)
        noteUndo.enableUndoRegistration()
        selectedRanges = selection
        typingAttributes[.foregroundColor] = Theme.editorInk(dark: dark)
        if typingAttributes[.backgroundColor] != nil {
            typingAttributes[.backgroundColor] = Theme.editorInk(dark: dark).withAlphaComponent(Theme.editorHighlightOpacity)
        }
        insertionPointColor = Theme.editorInk(dark: dark)
        linkTextAttributes = [.foregroundColor: Theme.editorInk(dark: dark), .underlineStyle: NSUnderlineStyle.single.rawValue]
    }

    override func unmarkText() {
        super.unmarkText()
        if let pendingAppearance { setAppearance(dark: pendingAppearance) }
    }

    private func applyCurrentInk() {
        guard let storage = textStorage, storage.length > 0 else { return }
        // Undo can restore attributes recorded in the previous appearance; preserve its text/semantics.
        var highlights: [NSRange] = []
        storage.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil { highlights.append(range) }
        }
        // Only runs in no colour or a default ink take this appearance's ink: a chosen colour stays.
        var inked: [NSRange] = []
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value == nil || RTFCodec.isDefaultInk(value) { inked.append(range) }
        }
        noteUndo.disableUndoRegistration()
        defer { noteUndo.enableUndoRegistration() }
        storage.beginEditing()
        for range in inked { storage.addAttribute(.foregroundColor, value: Theme.editorInk(dark: dark), range: range) }
        for range in highlights {
            storage.addAttribute(.backgroundColor, value: Theme.editorInk(dark: dark).withAlphaComponent(Theme.editorHighlightOpacity), range: range)
        }
        storage.endEditing()
        typingAttributes[.foregroundColor] = Theme.editorInk(dark: dark)
    }

    @objc private func didReplayUndo(_ notification: Notification) {
        guard !hasMarkedText() else { return }
        applyCurrentInk()
        onChange?(attributedString())
        measureContent()
    }

    override func didChangeText() {
        // Native typing and undo both reach this hook, including an editor not currently key.
        latestDictationEdit = nil
        if !hasMarkedText() {
            if let pendingAppearance { setAppearance(dark: pendingAppearance) }
        }
        super.didChangeText()
        refreshTitle(afterEditAt: lastEditLocation)
        keepNumbersInStep()
        refreshNumberColumns()
        if !hasMarkedText() { onChange?(attributedString()) }
        measureContent()
        publishFormat()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting { publishFormat() }
    }

    /// The formats at the selection's start, or the typing formats when nothing is selected.
    var currentFormat: FormatState {
        let range = selectedRange()
        let attributes: [NSAttributedString.Key: Any]
        if range.length > 0, let storage = textStorage, range.location < storage.length {
            attributes = storage.attributes(at: range.location, effectiveRange: nil)
        } else { attributes = typingAttributes }
        let traits = (attributes[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
        func on(_ key: NSAttributedString.Key) -> Bool { ((attributes[key] as? NSNumber)?.intValue ?? 0) != 0 }
        return FormatState(bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask),
                           underline: on(.underlineStyle) && attributes[.link] == nil, strike: on(.strikethroughStyle),
                           highlight: attributes[.backgroundColor] != nil, list: currentList)
    }

    func publishFormat() { onFormat?(currentFormat) }

    func measureContent() {
        // TextKit 2 lays out only the needed viewport; measuring attributed text avoids forcing TK1 compatibility.
        onHeight?(Self.contentHeight(of: attributedString(), viewWidth: bounds.width, padding: textContainerInset.width))
    }

    static func contentHeight(of text: NSAttributedString, viewWidth: CGFloat, padding: CGFloat = Theme.focusPadding) -> CGFloat {
        let width = max(1, viewWidth - 2 * padding)
        // Measured as shown: a semibold title or a checklist's column can wrap a line differently.
        let measured = EditorDisplay.shown(text, dark: false).boundingRect(with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return ceil(measured) + 2 * padding
    }

    override func copy(_ sender: Any?) {
        guard selectedRange().length == 0 else { super.copy(sender); return }
        writeWholeNote(to: .general)
    }

    @discardableResult
    func writeWholeNote(to pasteboard: NSPasteboard) -> Bool {
        do {
            let rtf = try OutgoingText.rtf(attributedString())
            pasteboard.clearContents()
            return pasteboard.setData(rtf, forType: .rtf) && pasteboard.setString(string, forType: .string)
        } catch { NSApp.presentError(error); return false }
    }

    // Copy, Cut and dragging selected text all reach the pasteboard through these two hooks.
    // Only rich text and plain text go out: other rich flavours would carry the theme's ink with them.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.writablePasteboardTypes.filter { $0 == .rtf || $0 == .string }
    }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .rtf else { return super.writeSelection(to: pboard, type: type) }
        // AppKit makes the selection's RTF (several selected ranges included); only its colours change here.
        let scratch = NSPasteboard.withUniqueName()
        defer { scratch.releaseGlobally() }
        scratch.declareTypes([.rtf], owner: nil)
        guard super.writeSelection(to: scratch, type: .rtf), let made = scratch.data(forType: .rtf),
              let rtf = try? OutgoingText.rtf(fromSaved: made) else { return false }
        return pboard.setData(rtf, forType: .rtf)
    }

    override func paste(_ sender: Any?) { _ = paste(from: .general, plain: false) }
    override func pasteAsPlainText(_ sender: Any?) { _ = paste(from: .general, plain: true) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        paste(from: pasteboard, plain: type == .string)
    }

    @discardableResult
    func paste(from pasteboard: NSPasteboard, plain: Bool) -> Bool {
        do {
            guard let incoming = try PasteNormalizer.read(pasteboard, plain: plain) else { return false }
            #if DEBUG
            EditorCheck.inspectSyntheticPaste(incoming, from: pasteboard)
            #endif
            replace(selectedRange(), with: PasteNormalizer.normalize(incoming, dark: dark, plain: plain), action: "Paste")
            return true
        } catch { NSApp.presentError(error); return false }
    }

    @objc func toggleNoteBold(_ sender: Any?) { toggleFontTrait(.boldFontMask) }
    @objc func toggleNoteItalic(_ sender: Any?) { toggleFontTrait(.italicFontMask) }
    @objc func toggleNoteUnderline(_ sender: Any?) { toggleAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue) }
    @objc func toggleNoteStrike(_ sender: Any?) { toggleAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue) }
    @objc func toggleNoteHighlight(_ sender: Any?) {
        toggleAttribute(.backgroundColor, value: Theme.editorInk(dark: dark).withAlphaComponent(Theme.editorHighlightOpacity))
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask) {
        let range = selectedRange()
        if range.length == 0 {
            let font = typingAttributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: Theme.editorFont)
            let traits = NSFontManager.shared.traits(of: font)
            typingAttributes[.font] = PasteNormalizer.font(bold: trait == .boldFontMask ? !traits.contains(.boldFontMask) : traits.contains(.boldFontMask),
                                                          italic: trait == .italicFontMask ? !traits.contains(.italicFontMask) : traits.contains(.italicFontMask))
            publishFormat()
            return
        }
        guard let storage = textStorage else { return }
        let selection = storage.attributedSubstring(from: range)
        let changed = NSMutableAttributedString(attributedString: selection)
        var allHave = true
        selection.enumerateAttribute(.font, in: NSRange(location: 0, length: selection.length)) { value, _, _ in
            if (value as? NSFont).map({ NSFontManager.shared.traits(of: $0).contains(trait) }) != true { allHave = false }
        }
        selection.enumerateAttribute(.font, in: NSRange(location: 0, length: selection.length)) { value, run, _ in
            let traits = (value as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            changed.addAttribute(.font, value: PasteNormalizer.font(bold: trait == .boldFontMask ? !allHave : traits.contains(.boldFontMask),
                                                                   italic: trait == .italicFontMask ? !allHave : traits.contains(.italicFontMask)), range: run)
        }
        replace(range, with: changed, action: "Format", keepSelection: true)
    }

    private func toggleAttribute(_ key: NSAttributedString.Key, value: Any) {
        let range = selectedRange()
        if range.length == 0 {
            if typingAttributes[key] != nil { typingAttributes.removeValue(forKey: key) } else { typingAttributes[key] = value }
            publishFormat()
            return
        }
        guard let storage = textStorage else { return }
        let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        var allHave = true
        changed.enumerateAttribute(key, in: NSRange(location: 0, length: changed.length)) { value, _, _ in
            if value == nil || (value as? NSNumber)?.intValue == 0 { allHave = false }
        }
        let whole = NSRange(location: 0, length: changed.length)
        if allHave { changed.removeAttribute(key, range: whole) } else { changed.addAttribute(key, value: value, range: whole) }
        replace(range, with: changed, action: "Format", keepSelection: true)
    }

    @discardableResult
    func replace(_ range: NSRange, with replacement: NSAttributedString, action: String, keepSelection: Bool = false) -> Bool {
        // A paste was normalized before it got here, so only the sticky's own chosen colours can remain.
        let replacement = PasteNormalizer.normalize(replacement, dark: dark, keepChosenColours: true)
        // NSTextView records the attributed inverse here. A second registration undoes a paste twice.
        guard let storage = textStorage, shouldChangeText(in: range, replacementString: replacement.string) else { return false }
        noteUndo.setActionName(action)
        storage.replaceCharacters(in: range, with: replacement)
        setSelectedRange(keepSelection ? NSRange(location: range.location, length: replacement.length)
                         : NSRange(location: range.location + replacement.length, length: 0))
        didChangeText()
        return true
    }

    // MARK: Live dictated words (docs/plans/2026-11-18-open-board-pointer-plan.md, R18)

    /// The session's rule (core): where the live words stand, and what a cancel puts back. Nil with no session.
    private var caretDictation: CaretDictation?
    /// Identifies the dictation at the top of this editor's Undo stack. Formatting is an edit too.
    private(set) var latestDictationEdit: UUID?
    /// The formats the words take, as typing at the hold would give them.
    private var liveTyping: [NSAttributedString.Key: Any] = [:]
    /// True while a live edit is applied, so lists are not restyled around words that are only shown.
    private(set) var applyingLiveWords = false

    /// Dictated words show in the text and are not part of the note yet.
    var showsLiveWords: Bool { caretDictation != nil }

    /// The note as it is saved: the text with the live words taken out and the selection put back. The same as
    /// `attributedString()` when no live words show. A save while words show (the board closing) uses this, so the
    /// stored bytes never hold words a cancel would take back.
    var savedText: NSAttributedString {
        guard let caret = caretDictation else { return attributedString() }
        let saved = NSMutableAttributedString(attributedString: attributedString())
        saved.replaceCharacters(in: caret.restore().edit.range, with: takenText)
        return saved
    }

    /// The selected text as it was at the hold, formats and all, so a cancel puts it back exactly.
    private var takenText = NSAttributedString()

    /// A dictation starts at the caret: the selection is taken out for the session and kept in memory, so the live
    /// words stand in its place. Nothing is saved and nothing goes on the undo list. False when a session runs.
    @discardableResult
    func beginLiveWords() -> Bool {
        guard caretDictation == nil, let storage = textStorage else { return false }
        // Composition under way is committed first, as a save does: the session's text is the note's own.
        if hasMarkedText() { unmarkText() }
        breakUndoCoalescing()
        let selection = selectedRange()
        var caret = CaretDictation(text: string, selection: selection)
        liveTyping = typingAttributes
        takenText = storage.attributedSubstring(from: caret.selection)
        let shown = caret.show(confirmed: "", provisional: "")
        caretDictation = caret
        applyLive(shown)
        return true
    }

    /// The words heard so far. Words that may still change are lighter (design 5), in the out sticky's share of ink.
    func showLiveWords(confirmed: String, provisional: String) {
        guard var caret = caretDictation else { return }
        let shown = caret.show(confirmed: confirmed, provisional: provisional)
        caretDictation = caret
        applyLive(shown)
    }

    /// The release: the original text comes back, then the words go in as one edit, through `replace` as a paste
    /// does. That is one undo step, and it saves through `didChangeText` as typing does. Empty words put nothing in:
    /// the text and the selection are as they were. True when words went in.
    @discardableResult
    func commitLiveWords(_ words: String) -> Bool {
        guard let caret = caretDictation else { return false }
        endLive(caret)
        guard let edit = caret.commit(words, preservingBoundaryBreaks: true) else { return false }
        breakUndoCoalescing()
        let inserted = replace(edit.range, with: NSAttributedString(string: edit.text, attributes: liveTyping), action: "Dictation")
        breakUndoCoalescing()
        if inserted { latestDictationEdit = UUID() }
        return inserted
    }

    /// A cancel, a failure or nothing heard: the original text and selection come back exactly. Nothing was saved
    /// and nothing went on the undo list, so nothing else needs undoing.
    func cancelLiveWords() {
        guard let caret = caretDictation else { return }
        endLive(caret)
    }

    private func endLive(_ caret: CaretDictation) {
        let restore = caret.restore()
        caretDictation = nil
        unregistered(restore.edit.range, with: takenText)
        takenText = NSAttributedString()
        setSelectedRange(restore.selection)
        // Setting the selection takes the formats of the text before it, which may have been a live word.
        typingAttributes = liveTyping
        measureContent()
        if let pendingAppearance { setAppearance(dark: pendingAppearance) }
    }

    private func applyLive(_ shown: CaretDictation.Shown) {
        let words = NSMutableAttributedString(string: shown.edit.text, attributes: liveTyping)
        let start = shown.edit.range.location
        let lighter = NSRange(location: shown.provisional.location - start, length: shown.provisional.length)
        if lighter.length > 0 {
            let ink = liveTyping[.foregroundColor] as? NSColor ?? Theme.editorInk(dark: dark)
            words.addAttribute(.foregroundColor, value: ink.withAlphaComponent(CGFloat(Theme.listeningProvisionalInk)), range: lighter)
        }
        unregistered(shown.edit.range, with: words)
        let end = NSRange(location: start + words.length, length: 0)
        setSelectedRange(end)
        scrollRangeToVisible(end)
        measureContent()
    }

    /// A change to the shown text only: no undo registration and no `didChangeText`, so neither the undo list nor
    /// autosave ever sees it (`onChange` saves only from `didChangeText`).
    private func unregistered(_ range: NSRange, with text: NSAttributedString) {
        guard let storage = textStorage else { return }
        applyingLiveWords = true
        noteUndo.disableUndoRegistration()
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: text)
        storage.endEditing()
        noteUndo.enableUndoRegistration()
        applyingLiveWords = false
    }

    // While live words show, no other edit goes in: input during a session is used up (plan R8), and an edit here
    // would move the text the session's ranges point at.
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard !showsLiveWords else { return false }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    @objc func editNoteLink(_ sender: Any?) {
        guard let window, !enteringLink else { return }
        guard let storage = textStorage else { return }
        enteringLink = true
        let selection = selectedRange()
        // With only a caret in a linked word, the plan covers that whole link (LinkEditing).
        let plan = LinkEditing.plan(selection: selection, in: storage)
        let alert = NSAlert()
        alert.messageText = "Link"
        let apply = alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")
        if plan.removeRange != nil { alert.addButton(withTitle: "Remove Link") }
        let input = LinkAddressField(frame: CGRect(origin: .zero, size: CGSize(width: Theme.searchWidth, height: Theme.searchHeight)))
        input.placeholderString = "https://example.com"
        input.setAccessibilityLabel("Link address")
        input.stringValue = plan.existing ?? ""
        alert.accessoryView = input
        // Apply closes the sheet only for an allowed address; otherwise it beeps and the sheet stays open.
        let gate = LinkSheetApply(alert: alert, window: window) { LinkEditing.address(from: input.stringValue) != nil }
        apply.target = gate
        apply.action = #selector(LinkSheetApply.press(_:))
        alert.beginSheetModal(for: window) { [weak self] response in
            withExtendedLifetime(gate) {}
            guard let self else { return }
            enteringLink = false
            if response == .alertFirstButtonReturn, let url = LinkEditing.address(from: input.stringValue) {
                if plan.applyRange.length == 0 {
                    let typed = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    let link = NSMutableAttributedString(string: typed, attributes: Theme.editorAttributes(dark: dark))
                    link.addAttributes([.link: url, .underlineStyle: NSUnderlineStyle.single.rawValue], range: NSRange(location: 0, length: link.length))
                    replace(plan.applyRange, with: link, action: "Link")
                } else {
                    let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: plan.applyRange))
                    changed.addAttributes([.link: url, .underlineStyle: NSUnderlineStyle.single.rawValue], range: NSRange(location: 0, length: changed.length))
                    replace(plan.applyRange, with: changed, action: "Link", keepSelection: true)
                    setSelectedRange(selection)
                }
            } else if response == .alertThirdButtonReturn, let range = plan.removeRange {
                // The words stay; the link and its underline go.
                let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
                let whole = NSRange(location: 0, length: changed.length)
                changed.removeAttribute(.link, range: whole)
                changed.removeAttribute(.underlineStyle, range: whole)
                replace(range, with: changed, action: "Remove Link", keepSelection: true)
                setSelectedRange(selection)
            }
            window.makeFirstResponder(self)
        }
        window.attachedSheet?.makeFirstResponder(input)
    }

    @objc func findInNote(_ sender: Any?) {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        performFindPanelAction(item)
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender); return }
        if enclosingScrollView?.isFindBarVisible == true {
            enclosingScrollView?.isFindBarVisible = false
            window?.makeFirstResponder(self)
            return
        }
        (window as? OverlayPanel)?.onEscape?()
    }
}

/// The link sheet's Apply button. An NSAlert closes on any button press; taking over this one's action
/// lets a refused address beep and keep the sheet open for a correction, instead of vanishing silently.
@MainActor
private final class LinkSheetApply: NSObject {
    private weak var alert: NSAlert?
    private weak var window: NSWindow?
    private let accepts: () -> Bool

    init(alert: NSAlert, window: NSWindow, accepts: @escaping () -> Bool) {
        self.alert = alert
        self.window = window
        self.accepts = accepts
    }

    @objc func press(_ sender: Any?) {
        guard accepts(), let sheet = alert?.window else { NSSound.beep(); return }
        window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
    }
}

/// The link sheet's address field. Ztickies is fully local (owner decision), so Writing Tools stay off here
/// as in the editor, and the system's typing suggestions too: an address is typed exactly, not predicted.
@MainActor
private final class LinkAddressField: NSTextField {
    override init(frame: NSRect) {
        super.init(frame: frame)
        // The field's own switch, which configures its field editor for Writing Tools.
        allowsWritingTools = false
        allowsWritingToolsAffordance = false
        isAutomaticTextCompletionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("The link field is made in code only") }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        // Inline prediction is set on the field editor, which exists only while the field is being edited.
        // The sheet has its own window and so its own field editor; no other field is changed by this.
        if let editor = currentEditor() as? NSTextView {
            editor.writingToolsBehavior = .none
            editor.inlinePredictionType = .no
            editor.isAutomaticTextCompletionEnabled = false
        }
        return true
    }
}
