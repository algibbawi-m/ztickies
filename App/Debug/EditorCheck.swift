#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated native M6 check. Its stable temporary store also supports restart and TextEdit checks.
@MainActor
enum EditorCheck {
    private static var step = "startup"
    private static var focusStarted: TimeInterval?
    private static var focusLabel = ""
    private static var probeDestinationMatches = true
    private static var mode: String? { UserDefaults.standard.string(forKey: "ZtickiesEditorCheck") }
    static var isRequested: Bool { ["auto", "manual", "reopen", "direct", "regression", "components", "focusbench", "lists"].contains(mode ?? "") }
    /// The owner's hands-on fixture (`manual`) keeps its folder from run to run, so he can quit, reopen
    /// and compare. The self-running modes have a folder of their own: `auto` empties it first, because
    /// it types the same words and toggles the same formats each time, and on a sticky that still held the
    /// last run's work a toggle switched the format off and the check then reported it as lost. `reopen`
    /// reads what `auto` left.
    static var fixtureRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(mode == "manual" ? "M6-EditorCheck" : "M6-EditorCheck-auto")
    }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        // These two edit their notes freely, so each run gets a folder of its own.
        if mode == "focusbench" || mode == "lists" {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("M6-FocusProbe-\(UUID().uuidString)")
            let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
            for index in (1...12).reversed() {
                // 12 is long; 11 is very long, so that the editor's own set-up takes longer than a frame or two.
                let lines = index == 12 ? 300 : index == 11 ? 3000 : 0
                let body = lines > 0 ? (1...lines).map { "Synthetic line \($0), with some more words to wrap it." }.joined(separator: "\n")
                    : "Short synthetic text."
                _ = try store.create(text: "Focus sample \(index)\n\(body)", color: .mint)
            }
            report("isolated Focus probe ready; normal notes untouched")
            return store
        }
        // Only this check's own made-up stickies are in that folder.
        if mode == "auto" || mode == "direct" { try? FileManager.default.removeItem(at: fixtureRoot) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: fixtureRoot, development: true))
        try store.load()
        if store.notes.isEmpty {
            for index in (1...12).reversed() {
                _ = try store.create(text: "Editor sample \(index)\nType here.", color: .mint)
            }
        }
        report("isolated fixture ready; existing notes untouched")
        if let note = store.orderedNotes.first {
            report("synthetic RTF for TextEdit: \(store.layout.rtf(note.id).path)")
        }
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        if mode == "components" {
            do { try checkComponents(store: store) }
            catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            // The promise is that the app in front stays in front. The system's frontmost app is the truth for
            // that; `NSApp.isActive` turns true once our non-activating panel is key, even though no app switch happened.
            let frontAtLaunch = NSWorkspace.shared.frontmostApplication?.processIdentifier
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else { fail("spread did not open"); NSApp.terminate(nil); return }
            guard mode != "manual" else { return }
            do {
                if mode == "focusbench" {
                    FrameMeter.shared.onReport = { report in
                        if report.label.hasPrefix("Focus probe") { self.report(report.text) }
                    }
                    for (label, index) in [("short cold", 0), ("short warm", 0), ("long cold", 11), ("long warm", 11),
                                           ("very long cold", 10), ("very long warm", 10),
                                           ("short scrolled", 1), ("long scrolled", 11), ("long escaped", 11)] {
                        focusLabel = label
                        coordinator.checkFocus(index)
                        // Escape during the flight: the paper turns back from where it is.
                        if label.hasSuffix("escaped") {
                            try? await Task.sleep(for: .seconds(0.18))
                            FocusTrace.note("Escape sent")
                            coordinator.checkEscapeKey()
                            guard await wait({ coordinator.checkSpreadModel?.focus == nil && coordinator.phase == .spread }) else {
                                throw CheckError.failed("Focus probe return after Escape in flight")
                            }
                            FocusTrace.end { self.report("\(label) \($0)") }
                            continue
                        }
                        // A scroll or a key during the flight finishes it (AGENTS.md: no animation blocks input).
                        if label.hasSuffix("scrolled") {
                            try? await Task.sleep(for: .seconds(0.12))
                            FocusTrace.note("scroll sent")
                            coordinator.checkScroll()
                        }
                        guard await wait({ coordinator.checkSpreadModel?.focus?.isAnimating == false }) else {
                            throw CheckError.failed("Focus probe opening")
                        }
                        // The spring settles after the probe's end; follow it to rest.
                        try? await Task.sleep(for: .seconds(0.4))
                        FocusTrace.end { self.report("\(label) \($0)") }
                        try check((coordinator.checkSpreadModel?.focus?.document.contentHeight ?? 0) > 0, "Focus editor measured")
                        try check(probeDestinationMatches, "snapshot and live editor share their destination")
                        guard let editor = coordinator.checkEditor else { throw CheckError.failed("Focus probe editor missing") }
                        try check(editor.window?.firstResponder === editor, "Focus editor receives keyboard")
                        coordinator.checkEscape()
                        guard await wait({ coordinator.checkSpreadModel?.focus == nil && coordinator.phase == .spread }) else {
                            throw CheckError.failed("Focus probe return")
                        }
                    }
                    NSApp.terminate(nil)
                    return
                }
                if mode == "lists" {
                    try await checkBoxClick(coordinator)
                    try checkNumberColumn(coordinator, store: store)
                    NSApp.terminate(nil)
                    return
                }
                if mode == "regression" {
                    try await checkHiddenEncodingFailure(coordinator, store: store)
                    try await checkNewStickyKeptWhenSaveFails(coordinator, store: store)
                    try await checkDeferredAppearance()
                    report("PASS hidden encode-failed document and deferred appearance regressions")
                    NSApp.terminate(nil)
                    return
                }
                if mode == "reopen" {
                    guard let note = store.orderedNotes.first else { throw CheckError.failed("missing fixture note") }
                    try verifySaved(try RTFCodec.decode(note.rtfData))
                    report("PASS fresh-process RTF reload with formatting and Arabic")
                    NSApp.terminate(nil)
                    return
                }
                guard let model = coordinator.checkSpreadModel,
                      let panel = coordinator.filmWindows.first(where: { $0.title == "Ztickies Spread" }) else {
                    throw CheckError.failed("no spread model/window")
                }
                if mode == "direct" {
                    report("direct mode: physical card click and keyboard delivery are UNVERIFIED")
                    step = "controller Focus"
                    coordinator.checkFocus(0)
                    report("direct controller Focus requested")
                    panel.contentView?.layoutSubtreeIfNeeded()
                    report("direct layout returned")
                } else {
                // Real mouse events aimed at our own non-activating panel, without a global monitor.
                let point = model.cards[0].lean.center(in: model.layout.slots[0])
                let location = CGPoint(x: point.x, y: panel.frame.height - point.y)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                        throw CheckError.failed("mouse event")
                    }
                    NSApp.sendEvent(event)
                    try? await Task.sleep(for: .milliseconds(40))
                }
                }
                guard await wait({ coordinator.checkEditor != nil && coordinator.phase == .focus }),
                      let editor = coordinator.checkEditor else { throw CheckError.failed("card click did not focus") }
                step = "mounted editor configuration"
                report("native editor mounted")
                try check(editor.textLayoutManager != nil, "TextKit 2 is active")
                if mode != "direct" {
                    let front = NSWorkspace.shared.frontmostApplication
                    report("frontmost app with Focus open: \(front?.localizedName ?? "none"); NSApp.isActive=\(NSApp.isActive)")
                    try check(front?.processIdentifier == frontAtLaunch && front?.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                              "spread and Focus left the frontmost app unchanged")
                }
                try check(editor.writingToolsBehavior == .none && editor.importsGraphics == false, "local text-only configuration")
                guard let undo = editor.undoManager else { throw CheckError.failed("no hosted undo manager") }
                // This task invokes many actions without native input events; supply their event boundaries.
                undo.groupsByEvent = false
                @MainActor func edit(_ body: () throws -> Void) rethrows {
                    undo.beginUndoGrouping()
                    defer { undo.endUndoGrouping(); editor.breakUndoCoalescing() }
                    try body()
                }
                // A key immediately finishes Focus, then native text input handles it.
                if mode == "direct" {
                    model.focus?.finishNow()
                    editor.selectAll(nil)
                } else { key(panel, "a", flags: .command, code: 0) }
                step = "native initial insertion"
                report("initial selection ready")
                edit { editor.insertText("M6 editor check\nBold italic under strike mark link\nالعربية نص تجريبي", replacementRange: editor.selectedRange()) }
                await boundary(editor)
                let source = editor.string as NSString
                let formats: [(String, () -> Void)] = [
                    ("Bold", { editor.toggleNoteBold(nil) }),
                    ("italic", { editor.toggleNoteItalic(nil) }),
                    ("under", { editor.toggleNoteUnderline(nil) }),
                    ("strike", { editor.toggleNoteStrike(nil) }),
                    ("mark", { editor.toggleNoteHighlight(nil) })
                ]
                for (word, action) in formats {
                    step = "format \(word)"
                    editor.setSelectedRange(source.range(of: word))
                    edit(action)
                    await boundary(editor)
                }
                let linkRange = source.range(of: "link")
                let link = NSMutableAttributedString(attributedString: editor.attributedString().attributedSubstring(from: linkRange))
                link.addAttribute(.link, value: URL(string: "https://example.invalid/m6")!, range: NSRange(location: 0, length: link.length))
                edit { editor.replace(linkRange, with: link, action: "Link", keepSelection: true) }
                await boundary(editor)
                do { try verifySaved(editor.attributedString()) } catch {
                    // What the sticky holds, so a failure can be read without running it again.
                    report("on failure the sticky reads \(editor.string.debugDescription)")
                    throw error
                }
                let beforeUndo = editor.attributedString()
                editor.undoManager?.undo()
                try check(editor.attributedString().length > linkRange.location, "format undo preserves note text")
                try check(editor.textStorage?.attribute(.link, at: linkRange.location, effectiveRange: nil) == nil, "format undo")
                editor.undoManager?.redo()
                await boundary(editor)
                try check(editor.attributedString().isEqual(to: beforeUndo), "format redo")
                report("PASS \(mode == "direct" ? "controller Focus" : "card click"), native input methods, formats, undo and redo")

                step = "rich and plain paste"
                let pasteboard = NSPasteboard.withUniqueName()
                defer { pasteboard.releaseGlobally() }
                let foreign = NSMutableAttributedString(string: "Foreign Bold italic under strike mark link\nList item\n", attributes: [
                    .font: NSFont(name: "Times New Roman", size: 36)!, .foregroundColor: NSColor.red])
                let foreignText = foreign.string as NSString
                foreign.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 36), range: foreignText.range(of: "Bold"))
                foreign.addAttribute(.font, value: NSFontManager.shared.convert(NSFont.systemFont(ofSize: 36), toHaveTrait: .italicFontMask), range: foreignText.range(of: "italic"))
                foreign.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: foreignText.range(of: "under"))
                foreign.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: foreignText.range(of: "strike"))
                foreign.addAttribute(.backgroundColor, value: NSColor.yellow, range: foreignText.range(of: "mark"))
                foreign.addAttribute(.link, value: URL(string: "https://example.invalid/paste")!, range: foreignText.range(of: "link"))
                let list = NSMutableParagraphStyle()
                list.textLists = [NSTextList(markerFormat: .disc, options: 0)]
                foreign.addAttribute(.paragraphStyle, value: list, range: foreignText.range(of: "List item"))
                pasteboard.setData(try RTFCodec.encode(foreign), forType: .rtf)
                pasteboard.setString(foreign.string, forType: .string)
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                try edit { try check(editor.paste(from: pasteboard, plain: false), "rich paste accepted") }
                await boundary(editor)
                try check((editor.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == Theme.editorFont, "foreign font size removed")
                try verifyPasteSemantics(editor, listText: "List item")
                editor.undoManager?.undo()
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                try edit { try check(editor.paste(from: pasteboard, plain: true), "plain paste accepted") }
                await boundary(editor)
                let plainLink = (editor.string as NSString).range(of: "link")
                try check(editor.textStorage?.attribute(.link, at: plainLink.location, effectiveRange: nil) == nil, "plain paste discarded link")
                let plainBold = (editor.string as NSString).range(of: "Bold")
                let plainFont = editor.textStorage?.attribute(.font, at: plainBold.location, effectiveRange: nil) as? NSFont
                try check(plainFont.map { !NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true, "plain paste discarded emphasis")
                editor.undoManager?.undo()
                pasteboard.clearContents()
                pasteboard.setString("<p><b>Bold</b> <i>italic</i> <u>under</u> <s>strike</s> <mark>mark</mark> <a href='https://example.invalid/html'>link</a><img src='https://resource.invalid/x'></p><ul><li>HTML list item</li></ul>", forType: .html)
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                try edit { try check(editor.paste(from: pasteboard, plain: false), "HTML paste accepted") }
                await boundary(editor)
                try verifyPasteSemantics(editor, listText: "HTML list item")
                editor.undoManager?.undo()
                try check(editor.attributedString().isEqual(to: beforeUndo), "pastes undo to original")
                report("PASS RTF/HTML emphasis, underline, strike, highlight, links, lists and normalized typography; plain paste discards formats")
                try await checkDeferredAppearance()

                step = "copy and find"
                let output = NSPasteboard.withUniqueName()
                defer { output.releaseGlobally() }
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                try check(editor.writeWholeNote(to: output), "copy whole note")
                try check(output.string(forType: .string) == editor.string && output.data(forType: .rtf) != nil, "whole-note text and RTF")
                editor.findInNote(nil)
                try check(editor.enclosingScrollView?.isFindBarVisible == true, "native find bar")
                escape(panel, coordinator: coordinator)
                try check(coordinator.phase == .focus && editor.enclosingScrollView?.isFindBarVisible == false, "Escape closes find before Focus")
                report("PASS whole-note copy and native find/Escape")

                step = "Arabic composition and closing"
                // Commit a synthetic marked-text sequence through the actual input client.
                editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
                edit {
                    editor.setMarkedText(" مؤقت", selectedRange: NSRange(location: 5, length: 0), replacementRange: editor.selectedRange())
                    editor.insertText(" عربي", replacementRange: editor.markedRange())
                }
                editor.undoManager?.undo()
                // Restore expected fixture deterministically, then close before the 0.4-second debounce.
                edit { editor.replace(NSRange(location: 0, length: (editor.string as NSString).length), with: beforeUndo, action: "Fixture") }
                escape(panel, coordinator: coordinator)
                try check(coordinator.phase == .spread, "first Escape returns to spread")
                escape(panel, coordinator: coordinator)
                guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("second Escape did not collect") }
                coordinator.toggleSpread()
                guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("reopen") }
                coordinator.checkFocus(0)
                guard await wait({ coordinator.checkEditor != nil }), let reopened = coordinator.checkEditor else { throw CheckError.failed("refocus") }
                try verifySaved(reopened.attributedString())
                let fresh = try NoteStore(layout: store.layout)
                try fresh.load()
                try verifySaved(try RTFCodec.decode(fresh.orderedNotes[0].rtfData))
                report("PASS two Escapes, reopen, immediate autosave flush and fresh store RTF reload")
                report("PASS native M6 check; actual Arabic input-source selection and visual TextEdit comparison remain manual")
                NSApp.terminate(nil)
            } catch { fail(error.localizedDescription); NSApp.terminate(nil) }
        }
    }

    static func beginFocusProbe(screen: NSScreen?) {
        guard mode == "focusbench" else { return }
        focusStarted = ProcessInfo.processInfo.systemUptime
        probeDestinationMatches = true
        FrameMeter.shared.begin("Focus probe \(focusLabel)", screen: screen)
        FocusTrace.begin(screen: screen)
        focusStage("request")
    }

    static func focusStage(_ label: String) {
        guard let focusStarted else { return }
        report(String(format: "Focus %@ +%.2f ms %@", focusLabel,
                      (ProcessInfo.processInfo.systemUptime - focusStarted) * 1000, label))
    }

    static func focusGeometry(snapshot: CGRect, editor: CGRect) {
        guard focusStarted != nil else { return }
        probeDestinationMatches = snapshot == editor
        focusStage(String(format: "snapshot %.1fx%.1f live %.1fx%.1f centres %.1f/%.1f",
                          snapshot.width, snapshot.height, editor.width, editor.height, snapshot.midY, editor.midY))
    }

    static func finishFocusProbe() {
        guard focusStarted != nil else { return }
        focusStage("complete")
        FrameMeter.shared.end()
        focusStarted = nil
    }

    static func inspectSyntheticPaste(_ text: NSAttributedString, from pasteboard: NSPasteboard) {
        guard mode == "manual", text.string.contains("WEB BOLD") else { return }
        let index = (text.string as NSString).range(of: "WEB BOLD").location
        let attributes = text.attributes(at: index, effectiveRange: nil)
        let font = attributes[.font] as? NSFont
        report("synthetic paste types: \(pasteboard.types?.map(\.rawValue).joined(separator: ",") ?? "none")")
        report("synthetic source font=\(font?.fontName ?? "none") traits=\(font.map { NSFontManager.shared.traits(of: $0).rawValue } ?? 0) stroke=\(String(describing: attributes[.strokeWidth])) oblique=\(String(describing: attributes[.obliqueness]))")
        if let rtf = pasteboard.data(forType: .rtf) {
            let source = String(decoding: rtf, as: UTF8.self)
            let hasBold = source.range(of: #"\\b(?=[\s\\{}\d-]|$)"#, options: .regularExpression) != nil
            report("synthetic RTF contains any bold control=\(hasBold)")
        }
        if let html = pasteboard.string(forType: .html), let decoded = try? RTFCodec.decodePastedHTML(html) {
            let range = (decoded.string as NSString).range(of: "WEB BOLD")
            if range.location != NSNotFound, let font = decoded.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont {
                report("synthetic HTML flavor bold=\(NSFontManager.shared.traits(of: font).contains(.boldFontMask))")
            }
        }
    }

    /// Independent component checks do not mount Focus or claim physical input delivery.
    private static func checkComponents(store: NoteStore) throws {
        report("components mode: hosted Focus, physical clicks and keyboard delivery are UNVERIFIED")
        guard let note = store.orderedNotes.first else { throw CheckError.failed("no synthetic component note") }
        let autosaver = Autosaver(store: store)
        let drafts = NoteDrafts(store: store, autosaver: autosaver)
        let document = try EditorDocument(note: note, drafts: drafts)
        var encodeError: (any Error)?
        document.onError = { encodeError = $0 }
        let editor = EditorTextView(usingTextLayoutManager: true)
        editor.frame = CGRect(origin: .zero, size: CGSize(width: Theme.focusMetrics.minimumWidth, height: Theme.focusMetrics.minimumWidth))
        editor.configure(text: document.text, dark: false)
        editor.onChange = { document.changed($0) }
        document.textView = editor
        guard let undo = editor.undoManager else { throw CheckError.failed("no native undo manager") }
        undo.groupsByEvent = false
        func edit(_ action: () throws -> Void) rethrows {
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping(); editor.breakUndoCoalescing() }
            try action()
        }
        editor.selectAll(nil)
        edit { editor.insertText("M6 editor check\nBold italic under strike mark link\nالعربية نص تجريبي", replacementRange: editor.selectedRange()) }
        for (word, action) in [
            ("Bold", { editor.toggleNoteBold(nil) }), ("italic", { editor.toggleNoteItalic(nil) }),
            ("under", { editor.toggleNoteUnderline(nil) }), ("strike", { editor.toggleNoteStrike(nil) }),
            ("mark", { editor.toggleNoteHighlight(nil) })
        ] {
            editor.setSelectedRange((editor.string as NSString).range(of: word))
            edit(action)
        }
        let linkRange = (editor.string as NSString).range(of: "link")
        let link = NSMutableAttributedString(attributedString: editor.attributedString().attributedSubstring(from: linkRange))
        link.addAttribute(.link, value: URL(string: "https://example.invalid/m6")!, range: NSRange(location: 0, length: link.length))
        edit { editor.replace(linkRange, with: link, action: "Link", keepSelection: true) }
        try verifySaved(editor.attributedString())
        let undoItem = NSMenuItem(title: "Undo", action: #selector(EditorTextView.undo(_:)), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: #selector(EditorTextView.redo(_:)), keyEquivalent: "z")
        try check(editor.validateMenuItem(undoItem), "note Undo action enabled")
        editor.undo(nil)
        try check(editor.textStorage?.attribute(.link, at: linkRange.location, effectiveRange: nil) == nil, "component formatting undo")
        try check(editor.validateMenuItem(redoItem), "note Redo action enabled")
        editor.redo(nil)
        try verifySaved(editor.attributedString())
        let baseline = editor.attributedString().copy() as! NSAttributedString
        report("PASS offscreen native typing, formats, undo and redo")
        try checkReplacementUndo()
        try checkCardInsertion()
        try checkLists()

        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let rich = NSMutableAttributedString(string: "Bold italic under strike mark link\nList item\n", attributes: [.font: NSFont(name: "Times New Roman", size: 36)!, .foregroundColor: NSColor.red])
        let richText = rich.string as NSString
        rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 36), range: richText.range(of: "Bold"))
        rich.addAttribute(.font, value: NSFontManager.shared.convert(NSFont.systemFont(ofSize: 36), toHaveTrait: .italicFontMask), range: richText.range(of: "italic"))
        rich.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: richText.range(of: "under"))
        rich.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: richText.range(of: "strike"))
        rich.addAttribute(.backgroundColor, value: NSColor.yellow, range: richText.range(of: "mark"))
        rich.addAttribute(.link, value: URL(string: "https://example.invalid/paste")!, range: richText.range(of: "link"))
        let list = NSMutableParagraphStyle()
        list.textLists = [NSTextList(markerFormat: .disc, options: 0)]
        rich.addAttribute(.paragraphStyle, value: list, range: richText.range(of: "List item"))
        clipboard.setData(try RTFCodec.encode(rich), forType: .rtf)
        clipboard.setString(rich.string, forType: .string)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        try edit { try check(editor.paste(from: clipboard, plain: false), "component RTF paste") }
        try verifyPasteSemantics(editor, listText: "List item")
        undo.undo()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        try edit { try check(editor.paste(from: clipboard, plain: true), "component plain paste") }
        try check(editor.textStorage?.attribute(.link, at: (editor.string as NSString).range(of: "link").location, effectiveRange: nil) == nil, "component plain paste removes links")
        undo.undo()
        clipboard.clearContents()
        clipboard.setString("<p><b>Bold</b> <i>italic</i> <u>under</u> <s>strike</s> <mark>mark</mark> <a href='https://example.invalid/html'>link</a><img src='https://resource.invalid/x'></p><ul><li>HTML list item</li></ul>", forType: .html)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        try edit { try check(editor.paste(from: clipboard, plain: false), "component HTML paste") }
        try verifyPasteSemantics(editor, listText: "HTML list item")
        undo.undo()
        report("PASS offscreen RTF/HTML supported semantics, list structure and normalized typography; plain paste removes formatting")

        let copied = NSPasteboard.withUniqueName()
        defer { copied.releaseGlobally() }
        try check(editor.writeWholeNote(to: copied) && copied.string(forType: .string) == baseline.string && copied.data(forType: .rtf) != nil, "component whole-note copy")
        try check(document.flush() && encodeError == nil, "component flush")
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        guard let saved = fresh.notes[note.id] else { throw CheckError.failed("component reload") }
        try verifySaved(try RTFCodec.decode(saved.rtfData))
        try check(saved.details.color == note.details.color && saved.details.rank == note.details.rank && saved.details.lean == note.details.lean, "component metadata preserved")
        report("PASS offscreen whole-note copy and immediate autosave flush/fresh store RTF reload with Arabic and metadata")
    }

    private static func boundary(_ editor: EditorTextView) async {
        editor.breakUndoCoalescing()
        // Distinct user actions belong to distinct event groups, unlike one long diagnostic task.
        try? await Task.sleep(for: .milliseconds(20))
    }

    private static func checkReplacementUndo() throws {
        let editor = EditorTextView(usingTextLayoutManager: true)
        let original = "Start 😀 العربية end"
        editor.configure(text: NSAttributedString(string: original), dark: false)
        let undoItem = NSMenuItem(title: "Undo", action: #selector(EditorTextView.undo(_:)), keyEquivalent: "z")
        try check(!editor.validateMenuItem(undoItem), "empty undo history is disabled")
        editor.undo(nil)
        editor.redo(nil)
        try check(editor.string == original, "empty undo actions preserve text")
        guard let undo = editor.undoManager else { throw CheckError.failed("replacement undo manager") }
        undo.groupsByEvent = false
        func edit(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
            editor.breakUndoCoalescing()
        }
        let selected = (original as NSString).range(of: "😀 العربية")
        editor.setSelectedRange(selected)
        // Text-only normalization removes the object before AppKit records the replacement length.
        edit { editor.replace(selected, with: NSAttributedString(string: "X\u{FFFC}Y"), action: "Paste") }
        try check(editor.string == "Start XY end", "selection replacement uses normalized text")
        undo.undo()
        try check(editor.string == original, "selection replacement undo preserves Unicode")
        undo.redo()
        try check(editor.string == "Start XY end", "selection replacement redo")
        undo.undo()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        edit { editor.replace(editor.selectedRange(), with: NSAttributedString(string: "First "), action: "Paste") }
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        edit { editor.insertText(" Last", replacementRange: editor.selectedRange()) }
        undo.undo()
        try check(editor.string == "First " + original, "native typing undo after paste")
        undo.undo()
        try check(editor.string == original, "paste undo after native typing")
        undo.redo()
        undo.redo()
        try check(editor.string == "First " + original + " Last", "mixed paste and typing redo")
        report("PASS selection replacement, normalized lengths, Unicode and mixed typing/paste undo-redo")
    }

    /// M9: a real mouse-down on a checkbox in the live editor ticks it; a mouse-down on its text does not.
    /// The events are made inside the app and handed to the window, so no permission is involved.
    private static func checkBoxClick(_ coordinator: OverlayCoordinator) async throws {
        coordinator.checkFocus(0)
        guard await wait({ coordinator.checkSpreadModel?.focus?.isAnimating == false }),
              let editor = coordinator.checkEditor, let panel = editor.window else {
            throw CheckError.failed("the editor did not open")
        }
        try check(panel.firstResponder === editor, "the editor has the keyboard")
        editor.selectAll(nil)
        // Key by key, as a keyboard sends them: the shortcut answers the space key.
        for character in "[] milk\neggs" {
            if character == "\n" { editor.insertNewline(nil) }
            else { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
        }
        try check(editor.string == "☐ milk\n☐ eggs", "two checkboxes typed: \(editor.string.debugDescription)")
        try? await Task.sleep(for: .milliseconds(100))
        func centre(of index: Int) -> CGPoint {
            let rect = panel.convertFromScreen(editor.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil))
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)
        }
        func click(_ point: CGPoint) {
            guard let down = event(.leftMouseDown, point), let up = event(.leftMouseUp, point) else { return }
            // A text view follows the mouse until the button comes up; the release must already be waiting.
            NSApp.postEvent(up, atStart: false)
            panel.sendEvent(down)
        }
        // A window that is not key spends its first click on becoming key, and a locked screen keeps it from that.
        try check(panel.isKeyWindow, "the spread window is not the key window (a locked screen does this)")
        try check(editor.box(at: editor.convert(centre(of: 0), from: nil)) == 0, "the first box is found under its own centre")
        click(centre(of: 0))
        try? await Task.sleep(for: .milliseconds(100))
        try check(editor.string == "☑ milk\n☐ eggs", "a click on the first box ticks it: \(editor.string.debugDescription)")
        click(centre(of: 7))
        try? await Task.sleep(for: .milliseconds(100))
        try check(editor.string == "☑ milk\n☑ eggs", "a click on the second box ticks it: \(editor.string.debugDescription)")
        click(centre(of: 0))
        try? await Task.sleep(for: .milliseconds(100))
        try check(editor.string == "☑ milk\n☑ eggs".replacingOccurrences(of: "☑ milk", with: "☐ milk"), "a second click unticks it")
        click(centre(of: 4))
        try? await Task.sleep(for: .milliseconds(100))
        try check(editor.string == "☐ milk\n☑ eggs", "a click on the words ticks nothing")
        try check(editor.selectedRange().length == 0 && (3...5).contains(editor.selectedRange().location), "a click on the words places the caret there: \(editor.selectedRange())")
        try check(panel.firstResponder === editor, "the editor keeps the keyboard")
        report("PASS a click on a checkbox ticks and unticks it; a click on its words only places the caret")
    }

    /// The words of a numbered list start at one x on every line, whatever the width of the number before them:
    /// "1.", "2." and "10." within 0.25 pt. In the live editor as typed, in a fresh editor reading the saved
    /// file, and in a right-to-left list (where the words start at the right).
    private static func checkNumberColumn(_ coordinator: OverlayCoordinator, store: NoteStore) throws {
        guard let editor = coordinator.checkEditor, let id = coordinator.checkSpreadModel?.focus?.document.id else {
            throw CheckError.failed("no editor for the number column")
        }
        func type(_ text: String) {
            editor.selectAll(nil)
            editor.insertText("", replacementRange: editor.selectedRange())
            for character in text {
                if character == "\n" { editor.insertNewline(nil) }
                else { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
            }
        }
        var failures: [String] = []
        func aligned(_ starts: [Int: CGFloat], _ what: String) throws {
            let shown = starts.keys.sorted().map { String(format: "%d.→%.2f", $0, starts[$0]!) }.joined(separator: " ")
            report("number column, \(what): \(shown)")
            guard let one = starts[1], let two = starts[2], let ten = starts[10] else {
                throw CheckError.failed("\(what): lines 1, 2 and 10 not found")
            }
            let passed = abs(one - two) <= 0.25 && abs(one - ten) <= 0.25
            report("\(passed ? "PASS" : "FAIL") \(what): the words after 1., 2. and 10. start at one x")
            if !passed { failures.append(what) }
        }
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        type("Numbers\n1. " + words.joined(separator: "\n"))
        try check(editor.string.hasSuffix("\n10. ten"), "ten numbered lines typed: \(editor.string.debugDescription)")
        try aligned(numberedWordStarts(in: editor), "typed")

        // The saved file, read by a fresh editor as a reopened sticky is.
        try check(coordinator.flushEditor(), "the typed list is saved")
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        guard let saved = fresh.notes[id] else { throw CheckError.failed("the typed list is not on disk") }
        let reopened = EditorTextView(usingTextLayoutManager: true)
        reopened.frame = editor.frame
        reopened.configure(text: try RTFCodec.decode(saved.rtfData), dark: false)
        try aligned(numberedWordStarts(in: reopened), "reopened from the file")

        let arabic = ["واحد", "اثنان", "ثلاثة", "أربعة", "خمسة", "ستة", "سبعة", "ثمانية", "تسعة", "عشرة"]
        type("أرقام\n1. " + arabic.joined(separator: "\n"))
        try aligned(numberedWordStarts(in: editor), "right to left")
        try check(failures.isEmpty, "a numbered list's words start at one x; ragged: \(failures)")
        report("PASS a numbered list's words start at one x, typed, reopened and right to left")
    }

    /// Where the words of each numbered line start, in the editor's own coordinates, by the line's number.
    private static func numberedWordStarts(in editor: EditorTextView) -> [Int: CGFloat] {
        guard let manager = editor.textLayoutManager, let content = manager.textContentManager else { return [:] }
        manager.ensureLayout(for: content.documentRange)
        let text = editor.string as NSString
        var starts: [Int: CGFloat] = [:]
        var location = 0
        while location < text.length {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(paragraph)
            guard let prefix = ListRules.prefix(in: text, paragraph: paragraph), case .number(let value) = prefix.marker,
                  let start = content.location(content.documentRange.location, offsetBy: paragraph.location + prefix.length),
                  let end = content.location(start, offsetBy: 1), let word = NSTextRange(location: start, end: end) else { continue }
            let shown = (manager.textLayoutFragment(for: start)?.textElement as? NSTextParagraph)?.attributedString
            if (0x0600...0x06FF).contains(text.character(at: paragraph.location + prefix.length)) {
                // Right to left: a caret here does not say where the letter is drawn. Core Text sets the line the
                // editor shows (one short line, no wrap) and gives the first letter's right edge, as a distance
                // from the line's right end, where the number stands.
                guard let shown else { continue }
                var contents = shown.length
                while contents > 0, (shown.string as NSString).character(at: contents - 1) == 0x0A { contents -= 1 }
                let line = CTLineCreateWithAttributedString(shown.attributedSubstring(from: NSRange(location: 0, length: contents)))
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let count = CTRunGetGlyphCount(run)
                    var positions = [CGPoint](repeating: .zero, count: count), indices = [CFIndex](repeating: 0, count: count)
                    var advances = [CGSize](repeating: .zero, count: count)
                    CTRunGetPositions(run, CFRange(), &positions)
                    CTRunGetStringIndices(run, CFRange(), &indices)
                    CTRunGetAdvances(run, CFRange(), &advances)
                    for glyph in 0..<count where indices[glyph] == prefix.length {
                        starts[value] = width - (positions[glyph].x + advances[glyph].width)
                    }
                }
                continue
            }
            // Left to right: the caret before the first letter. A caret sits halfway into the extra space
            // (`kern`) the display adds after the number's space, while the letter starts after all of it (Core
            // Text's glyph positions: "1. one" with 9.44 pt of kern puts the caret at 19.28 and the "o" at
            // 24.00). So half the kern is added back.
            let kern = (shown?.attribute(.kern, at: prefix.length - 1, effectiveRange: nil) as? NSNumber)?.doubleValue ?? 0
            manager.enumerateTextSegments(in: word, type: .standard, options: []) { _, frame, _, _ in
                starts[value] = frame.minX + kern / 2
                return false
            }
        }
        return starts
    }

    /// M9: lists and checkboxes, through the editor's own entry points. No window, so no real click is claimed.
    private static func checkLists() throws {
        let editor = EditorTextView(usingTextLayoutManager: true)
        editor.frame = CGRect(origin: .zero, size: CGSize(width: Theme.focusMetrics.minimumWidth, height: Theme.focusMetrics.minimumWidth))
        editor.configure(text: NSAttributedString(string: ""), dark: false)
        guard let undo = editor.undoManager else { throw CheckError.failed("list undo manager") }
        undo.groupsByEvent = false
        func edit(_ body: () throws -> Void) rethrows {
            undo.beginUndoGrouping()
            defer { undo.endUndoGrouping(); editor.breakUndoCoalescing() }
            try body()
        }
        // One undo step per key, as a slow typist makes them.
        func type(_ text: String) {
            for character in text {
                edit {
                    if character == "\n" { editor.insertNewline(nil) }
                    else { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
                }
            }
        }
        func indent(at location: Int) -> CGFloat? {
            (editor.textStorage?.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?.headIndent
        }
        func end() { editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0)) }

        type("[] milk\neggs")
        try check(editor.string == "☐ milk\n☐ eggs", "typing [] then Return makes two checkboxes: \(editor.string.debugDescription)")
        let boxIndent = ListStyle.indent(for: .unchecked)
        try check(boxIndent > 0 && indent(at: 0) == boxIndent && indent(at: 8) == boxIndent, "checkbox lines hang under their text")
        try check(editor.currentFormat.list == .checkbox, "the format bar knows the line is a checklist")
        edit { editor.tick(at: 0) }
        try check(editor.string == "☑ milk\n☐ eggs" && editor.selectedRange() == NSRange(location: 13, length: 0), "a tick changes one character and leaves the caret")
        undo.undo()
        try check(editor.string == "☐ milk\n☐ eggs", "undo unticks")
        undo.redo()
        try check(editor.string == "☑ milk\n☐ eggs", "redo ticks again")
        end()
        edit { editor.toggleNoteTick(nil) }
        try check(editor.string == "☑ milk\n☑ eggs", "the keyboard ticks the caret's line")
        edit { editor.toggleNoteTick(nil) }
        report("PASS checkboxes: typing shortcut, Return, hanging indent, tick by box and by keyboard, undo and redo")

        type("\n")
        try check(editor.string == "☑ milk\n☐ eggs\n☐ ", "Return continues the checklist")
        type("\n")
        try check(editor.string == "☑ milk\n☐ eggs\n", "Return on an empty item ends the list")
        type("- bread\n\n")
        try check(editor.string == "☑ milk\n☐ eggs\n• bread\n", "a dash becomes a bullet, and the list ends on an empty item")
        try check(indent(at: 15) == ListStyle.indent(for: .bullet), "bullet lines hang under their text")
        type("1. one\ntwo\nthree")
        let head = "☑ milk\n☐ eggs\n• bread\n"
        try check(editor.string == head + "1. one\n2. two\n3. three", "a numbered list counts up")
        // A new item in the middle pushes the later numbers on.
        editor.setSelectedRange(NSRange(location: ((head + "1. one") as NSString).length, length: 0))
        type("\nnew")
        try check(editor.string == head + "1. one\n2. new\n3. two\n4. three", "numbers stay in step after a new item: \(editor.string.debugDescription)")
        // Backspace right after the marker removes the marker as one piece; the run below keeps its own start.
        editor.setSelectedRange(NSRange(location: ((head + "1. one\n2. ") as NSString).length, length: 0))
        edit { editor.deleteBackward(nil) }
        try check(editor.string == head + "1. one\nnew\n3. two\n4. three", "backspace removes a marker whole: \(editor.string.debugDescription)")
        // Joining the lines again closes the gap in the numbers.
        edit { editor.toggleNoteNumbers(nil) }
        try check(editor.string == head + "1. one\n2. new\n3. two\n4. three", "the numbers button numbers a line after the line above")
        let built = editor.string
        var steps = 0
        while undo.canUndo, steps < 200 { undo.undo(); steps += 1 }
        try check(editor.string.isEmpty, "undo walks back to the empty sticky: \(editor.string.debugDescription)")
        while undo.canRedo, steps > 0 { undo.redo(); steps -= 1 }
        try check(editor.string == built, "redo rebuilds every list: \(editor.string.debugDescription)")
        report("PASS bullets and numbers: shortcuts, Return, end of list, renumbering, backspace, and undo and redo across all of it")

        editor.selectAll(nil)
        edit { editor.toggleNoteBullets(nil) }
        try check(editor.string == "• milk\n• eggs\n• bread\n• one\n• new\n• two\n• three", "the bullets button turns every line into a bullet")
        try check(editor.selectedRange() == NSRange(location: 0, length: (editor.string as NSString).length), "the selection still covers the same lines")
        edit { editor.toggleNoteBullets(nil) }
        try check(editor.string == "milk\neggs\nbread\none\nnew\ntwo\nthree" && indent(at: 0) == 0, "the same button takes the bullets off again")
        undo.undo()
        undo.undo()
        try check(editor.string == built, "two undos bring the lists back")
        report("PASS format bar list buttons turn lines into a list and back, in one undo step each")

        // Quit and reopen: the file holds the same characters, and a fresh editor sets them the same way.
        let reopened = EditorTextView(usingTextLayoutManager: true)
        reopened.frame = editor.frame
        reopened.configure(text: try RTFCodec.decode(RTFCodec.encode(editor.attributedString())), dark: false)
        try check(reopened.string == built, "lists and ticks survive the file")
        let reopenedIndent = (reopened.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.headIndent
        try check(reopenedIndent == ListStyle.indent(for: .checked) && reopenedIndent == indent(at: 0), "a reopened checklist hangs the same way")

        // Paste a numbered list from a web page, and one from a rich-text app.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        editor.selectAll(nil)
        edit { editor.insertText("", replacementRange: editor.selectedRange()) }
        pasteboard.setString("<p>Intro</p><ol><li>One</li><li>Two</li></ol><p>After</p>", forType: .html)
        try edit { try check(editor.paste(from: pasteboard, plain: false), "web list paste accepted") }
        try check(editor.string.hasPrefix("Intro\n1. One\n2. Two\nAfter"), "a pasted web list stays numbered, and only the list: \(editor.string.debugDescription)")
        try check(indent(at: 0) == 0 && indent(at: 6) == ListStyle.indent(for: .number(1)), "a pasted numbered list hangs under its text")
        let rich = NSMutableAttributedString(string: "\t1.\tAlpha\n\t2.\tBeta\n")
        let numbered = NSMutableParagraphStyle()
        numbered.textLists = [NSTextList(markerFormat: .decimal, options: 0)]
        rich.addAttribute(.paragraphStyle, value: numbered, range: NSRange(location: 0, length: rich.length))
        pasteboard.clearContents()
        pasteboard.setData(try RTFCodec.encode(rich), forType: .rtf)
        editor.selectAll(nil)
        try edit { try check(editor.paste(from: pasteboard, plain: false), "rich list paste accepted") }
        try check(editor.string.hasPrefix("1. Alpha\n2. Beta"), "a pasted rich-text list stays numbered: \(editor.string.debugDescription)")

        // Copy the checklist out: plain text reads sensibly in any app.
        editor.selectAll(nil)
        edit { editor.insertText("", replacementRange: editor.selectedRange()) }
        type("[] milk\neggs")
        edit { editor.tick(at: 0) }
        let copied = NSPasteboard.withUniqueName()
        defer { copied.releaseGlobally() }
        try check(editor.writeWholeNote(to: copied) && copied.string(forType: .string) == "☑ milk\n☐ eggs", "a copied checklist is readable plain text")
        let copiedRTF = try copied.data(forType: .rtf).map(RTFCodec.decode)
        try check(copiedRTF?.string == "☑ milk\n☐ eggs", "a copied checklist is the same in rich text")
        report("PASS lists survive save and reopen; pasted web and rich-text lists stay numbered; a copied checklist reads as text")
    }

    private static func checkCardInsertion() throws {
        let text = "Title\nSecond line\nThird line\nLast line"
        for side in Theme.spreadMetrics.sizes {
            let padding = Theme.cardPadding(side: side)
            // A card's lines sit one line height apart (StickyText).
            let lineHeight = Theme.cardPreviewFont * Theme.editorLineHeight
            let second = CGPoint(x: (padding + 1) / side, y: (padding + lineHeight * 1.5) / side)
            let third = CGPoint(x: second.x, y: second.y + lineHeight / side)
            try check(CardTextHitTesting.insertionIndex(text: text, side: side, fraction: second)
                      == (text as NSString).range(of: "Second").location, "card second-line insertion")
            try check(CardTextHitTesting.insertionIndex(text: text, side: side, fraction: third)
                      == (text as NSString).range(of: "Third").location, "card third-line insertion")
        }
        try check(CardTextHitTesting.insertionIndex(text: "", side: Theme.focusMetrics.minimumWidth,
                                                   fraction: .zero) == 0, "empty card insertion")
        report("PASS source-card insertion preserves clicked lines at every grid size")
    }

    private static func escape(_ panel: NSWindow, coordinator: OverlayCoordinator) {
        if mode == "direct" {
            coordinator.checkSpreadModel?.focus?.finishNow()
            coordinator.checkEscape()
        } else { key(panel, "\u{1b}", flags: [], code: 53) }
    }

    private static func checkHiddenEncodingFailure(_ coordinator: OverlayCoordinator, store: NoteStore) async throws {
        coordinator.checkFocus(0)
        guard let document = coordinator.checkSpreadModel?.focus?.document else { throw CheckError.failed("no retained document") }
        var errors = 0
        document.onError = { _ in errors += 1 }
        document.encode = { _ in throw CheckError.failed("injected encoding failure") }
        document.changed(NSAttributedString(string: "Hidden encoding retry sample"))
        coordinator.toggleSpread()
        guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("hidden failure collect") }
        try check(!coordinator.flushEditor(), "hidden encoding failure must cancel lifecycle flush")
        try check(document.text.string == "Hidden encoding retry sample" && errors > 0, "encoding-failed draft retained")
        document.encode = RTFCodec.encode
        try check(coordinator.flushEditor(), "hidden encoding failure retry")
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        try check(fresh.notes[document.id]?.plainText == "Hidden encoding retry sample", "hidden draft saved on retry")
        report("PASS hidden encode failure blocks lifecycle flush and retry saves retained text")
    }

    /// A new sticky whose words could not be saved is not "left empty": closing the stickies must keep it.
    private static func checkNewStickyKeptWhenSaveFails(_ coordinator: OverlayCoordinator, store: NoteStore) async throws {
        coordinator.toggleSpread()
        guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("reopen for the new sticky") }
        coordinator.checkNewCard()
        guard let focus = coordinator.checkSpreadModel?.focus, focus.isNew else { throw CheckError.failed("no new sticky in Focus") }
        let document = focus.document
        document.onError = { _ in }
        document.encode = { _ in throw CheckError.failed("injected encoding failure") }
        document.changed(NSAttributedString(string: "New sticky that failed to save"))
        coordinator.toggleSpread()
        guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("collect with an unsaved new sticky") }
        document.encode = RTFCodec.encode
        try check(coordinator.flushEditor(), "new sticky saves on retry")
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        try check(fresh.notes[document.id]?.plainText == "New sticky that failed to save", "unsaved new sticky kept on close")
        report("PASS a new sticky whose save failed is kept when the stickies close")
    }

    private static func checkDeferredAppearance() async throws {
        let editor = EditorTextView(usingTextLayoutManager: true)
        editor.frame = CGRect(origin: .zero, size: CGSize(width: Theme.focusMetrics.minimumWidth, height: Theme.focusMetrics.minimumWidth))
        editor.configure(text: NSAttributedString(string: "Arabic composition "), dark: false)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.setMarkedText("مؤقت", selectedRange: NSRange(location: 4, length: 0), replacementRange: editor.selectedRange())
        try check(editor.hasMarkedText(), "synthetic composition active")
        editor.setAppearance(dark: true)
        try check(!editor.dark, "appearance remains pending during composition")
        editor.insertText("العربية", replacementRange: editor.markedRange())
        try check(!editor.hasMarkedText() && editor.dark, "appearance retries after composition commit")
        let color = editor.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        try check(color == Theme.editorInk(dark: true), "deferred dark ink applied")
        try check(editor.string.contains("العربية"), "appearance preserves committed Arabic")
        report("PASS deferred appearance preserves marked Arabic and applies on commit")

        let undoEditor = EditorTextView(usingTextLayoutManager: true)
        undoEditor.frame = editor.frame
        undoEditor.configure(text: NSAttributedString(string: "Ink undo"), dark: false)
        undoEditor.setSelectedRange(NSRange(location: 0, length: 3))
        undoEditor.toggleNoteUnderline(nil)
        await boundary(undoEditor)
        undoEditor.setAppearance(dark: true)
        undoEditor.undoManager?.undo()
        let restoredInk = undoEditor.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        try check(restoredInk == Theme.editorInk(dark: true), "format undo keeps current appearance ink")
        try check(undoEditor.textStorage?.attribute(.underlineStyle, at: 0, effectiveRange: nil) == nil, "appearance does not break format undo")
        report("PASS formatting undo after appearance keeps current ink")
        undoEditor.setAppearance(dark: false)
        undoEditor.setSelectedRange(NSRange(location: (undoEditor.string as NSString).length, length: 0))
        undoEditor.insertText(" typed", replacementRange: undoEditor.selectedRange())
        await boundary(undoEditor)
        undoEditor.setAppearance(dark: true)
        undoEditor.undoManager?.undo()
        undoEditor.undoManager?.redo()
        var wrongInk = false
        undoEditor.attributedString().enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: undoEditor.attributedString().length)) { color, _, _ in
            if (color as? NSColor) != Theme.editorInk(dark: true) { wrongInk = true }
        }
        try check(!wrongInk && undoEditor.string.hasSuffix(" typed"), "native typing undo/redo keeps current appearance ink")
        report("PASS native typing undo/redo after appearance keeps current ink")
    }

    private static func verifyPasteSemantics(_ editor: EditorTextView, listText: String) throws {
        let text = editor.attributedString()
        let source = text.string as NSString
        for (word, key) in [("under", NSAttributedString.Key.underlineStyle), ("strike", .strikethroughStyle), ("mark", .backgroundColor), ("link", .link)] {
            let range = source.range(of: word)
            try check(range.location != NSNotFound && text.attribute(key, at: range.location, effectiveRange: nil) != nil, "pasted \(word) retained")
        }
        for (word, trait) in [("Bold", NSFontTraitMask.boldFontMask), ("italic", .italicFontMask)] {
            let range = source.range(of: word)
            guard range.location != NSNotFound, let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { throw CheckError.failed("pasted font") }
            try check(font.pointSize == Theme.editorFont && NSFontManager.shared.traits(of: font).contains(trait), "pasted \(word) normalized")
        }
        let mark = source.range(of: "mark")
        let color = text.attribute(.backgroundColor, at: mark.location, effectiveRange: nil) as? NSColor
        try check(color == Theme.editorInk(dark: editor.dark).withAlphaComponent(Theme.editorHighlightOpacity), "pasted highlight uses themed ink")
        let list = source.range(of: listText)
        let paragraph = list.location == NSNotFound ? nil : text.attribute(.paragraphStyle, at: list.location, effectiveRange: nil) as? NSParagraphStyle
        // A pasted list becomes a list of ours: a real bullet, a hanging indent, no foreign list structure left.
        let line = list.location == NSNotFound ? NSRange() : source.paragraphRange(for: list)
        try check(ListRules.prefix(in: source, paragraph: line)?.marker == .bullet, "pasted list keeps its bullets")
        try check(paragraph?.textLists.isEmpty == true && paragraph?.headIndent == ListStyle.indent(for: .bullet), "pasted list hangs under its text")
        try check(paragraph?.baseWritingDirection == .natural && paragraph?.alignment == .natural, "pasted paragraph natural direction")
    }

    private static func verifySaved(_ text: NSAttributedString) throws {
        let source = text.string as NSString
        try check(source.range(of: "العربية نص تجريبي").location != NSNotFound, "Arabic text preserved")
        for (word, key) in [("under", NSAttributedString.Key.underlineStyle), ("strike", .strikethroughStyle), ("mark", .backgroundColor), ("link", .link)] {
            let range = source.range(of: word)
            try check(range.location != NSNotFound && text.attribute(key, at: range.location, effectiveRange: nil) != nil, "\(word) format preserved")
        }
        for (word, trait) in [("Bold", NSFontTraitMask.boldFontMask), ("italic", .italicFontMask)] {
            let range = source.range(of: word)
            guard range.location != NSNotFound, let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { throw CheckError.failed("\(word) font") }
            try check(NSFontManager.shared.traits(of: font).contains(trait), "\(word) trait preserved")
        }
    }

    private static func key(_ panel: NSWindow, _ text: String, flags: NSEvent.ModifierFlags, code: UInt16) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                          context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
        NSApp.sendEvent(event)
    }
    private static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while !predicate(), ProcessInfo.processInfo.systemUptime < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return predicate()
    }
    private static func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws { if !condition() { throw CheckError.failed(reason) } }
    private enum CheckError: LocalizedError { case failed(String); var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } } }
    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesEditorCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
