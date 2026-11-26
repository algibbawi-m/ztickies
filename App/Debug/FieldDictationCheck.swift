#if DEBUG
import AppKit
import ZtickiesCore

/// Uses the real editors and dictation pipeline with disposable storage and audio from a file.
@MainActor
enum FieldDictationCheck {
    private enum Mode: String {
        case search, link, find, replace, reminder
        case newBoard = "new-board"
        case renameBoard = "rename-board"
        case boardNote = "board-note"
        case floatingNote = "floating-note"
    }

    private static let flag = "ZtickiesFieldDictationCheck"
    private static let spoken = "Buy milk and eggs on the way home."
    private static let draft = "Replace this"
    private static var requestedMode: String? { UserDefaults.standard.string(forKey: flag) }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard requestedMode != nil else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FieldDictation-\(UUID())")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        try store.load()
        _ = try store.create(text: "Unrelated sample", color: .sky)
        _ = try store.create(text: "Before \(spoken)", color: .mint)
        return store
    }

    static func runIfRequested(_ board: OverlayCoordinator, store: NoteStore?, controlTap: ControlTapListener,
                               dictation: DictationController?) {
        guard let requestedMode else { return }
        Task { @MainActor in
            do {
                guard let mode = Mode(rawValue: requestedMode) else { throw Failure("unknown check mode") }
                guard let store, let dictation else { throw Failure("fixture store or dictation controller missing") }
                try await run(mode, board: board, store: store, controlTap: controlTap, dictation: dictation)
                print("\(flag) PASS \(mode.rawValue) showed listening and processing and received the words")
                NSApp.terminate(nil)
            } catch {
                print("\(flag) FAIL \(requestedMode): \(error.localizedDescription)")
                exit(EXIT_FAILURE)
            }
        }
    }

    private static func run(_ mode: Mode, board: OverlayCoordinator, store: NoteStore, controlTap: ControlTapListener,
                            dictation: DictationController) async throws {
        guard let fixture = Bundle.main.url(forResource: "dictation-check", withExtension: "m4a"),
              let sample = store.orderedNotes.first(where: { $0.plainText.hasPrefix("Before") }) else {
            throw Failure("speech or note fixture missing")
        }
        dictation.checkMicrophone = .granted
        dictation.checkWarmsUp = true
        dictation.out.checkHoldsPointer = true
        dictation.out.checkInputCount = 0
        controlTap.checkVoiceOver = false
        controlTap.checkSecureInput = false
        Preferences.dictation = true
        Preferences.speechEngine = .parakeetV2
        Preferences.dictateWith = mode == .renameBoard ? .keys : .hold
        dictation.followSettings()
        try await wait("the built-in engine to be ready", seconds: 90) { dictation.checkReadiness == .ready }

        board.toggleSpread(viaShortcut: false)
        try await wait("the board to open") {
            board.phase == .spread && board.checkSpreadModel?.isAnimating == false && board.checkSpreadPanel?.isKeyWindow == true
        }
        if let frame = board.checkSpreadPanel?.frame { dictation.checkPointer = CGPoint(x: frame.midX, y: frame.midY) }

        let editor: NSTextView
        let expectedTarget: DictationController.Target
        switch mode {
        case .boardNote:
            editor = try await focus(sample.id, board: board)
            expectedTarget = .onBoard(.caret, note: sample.id)
        case .floatingNote:
            board.checkPerform(.keepOnScreen, on: sample.id.uuidString)
            board.checkEscape()
            try await wait("the board to close") { board.phase == .idle }
            let out = dictation.out
            guard let sticky = out.checkStickies.first(where: { $0.note == sample.id }),
                  let actions = out.checkActions(sticky.id) else { throw Failure("the floating sticky did not open") }
            actions.edit()
            try await wait("the floating note to receive keyboard focus") {
                guard let editor = out.checkEditor, let window = editor.window else { return false }
                return window.isKeyWindow && window.firstResponder === editor
            }
            guard let active = out.checkEditor else { throw Failure("the floating editor closed") }
            editor = active
            expectedTarget = .outCaret(note: sample.id)
        default:
            let field = try await openField(mode, sample: sample.id, board: board)
            try await wait("the text field to receive keyboard focus") {
                FieldDictationTarget.focusedControl()?.field === field
            }
            guard let active = FieldDictationTarget.focusedControl()?.editor else { throw Failure("the field editor closed") }
            editor = active
            expectedTarget = .field
        }

        if expectedTarget == .field {
            editor.insertText(draft, replacementRange: wholeText(in: editor))
            try expect(editor.string == draft, "the field should contain the words selected for replacement")
        }
        let original = editor.string
        editor.setSelectedRange(wholeText(in: editor))
        let audio = AudioFileSource(url: fixture, silenceAfter: 2)
        dictation.checkMakeSource = { audio }
        var processing: [Bool] = []
        dictation.listening.checkProcessingChanged = { processing.append($0) }
        defer { dictation.listening.checkProcessingChanged = nil }
        var clock = ProcessInfo.processInfo.systemUptime
        if mode == .renameBoard {
            // The registered shortcut calls these same down and up callbacks.
            dictation.checkRecordedKeysInputCount = 0
            dictation.keysDown()
        } else {
            controlTap.checkModifiers(control: true, other: false, at: clock, otherInput: 0)
            controlTap.checkModifiers(other: false, at: clock + 0.1, otherInput: 0)
            clock += 0.2
            controlTap.checkModifiers(control: true, other: false, at: clock, otherInput: 0)
            clock += max(Motion.dictationHoldDelay, Motion.controlTapMaximumPress)
            controlTap.checkTick(at: clock, otherInput: 0)
        }
        try expect(dictation.isDictating && dictation.target == expectedTarget, "dictation routed somewhere other than the selected text")
        if mode == .boardNote {
            try expect(board.checkSpreadModel?.dictation?.dropShown == true
                       && board.checkSpreadModel?.dictation?.session === dictation.listening,
                       "the board editor did not show the shared listening indicator")
        } else {
            try expect(dictation.listening.showsDropInWindow && dictation.window?.panel.ignoresMouseEvents == true
                       && dictation.window?.panel.isKeyWindow == false,
                       "the shared listening indicator did not appear without taking input")
        }
        try expect(dictation.listening.visibleChip == nil && !dictation.listening.processing,
                   "the listening indicator started in the wrong state")
        try await wait("the audio fixture to finish", seconds: 15) { audio.isDone }
        if expectedTarget == .field {
            try expect(editor.string == original, "the field changed before releasing the shortcut")
        }
        if mode == .renameBoard {
            dictation.keysUp()
        } else {
            controlTap.checkModifiers(other: false, at: clock + 1, otherInput: 0)
        }
        try await wait("dictation to finish", seconds: 15) { !dictation.isDictating }
        try expect(processing == [true, false] && !dictation.listening.showsDropInWindow,
                   "the shared indicator did not enter processing once and clear after dictation")
        try expect(words(editor.string) == words(spoken), "the inserted text was ‘\(editor.string)’")
        try expect(store.notes.count == 2 && MicrophoneCapture.inputNodeUses == 0, "the check touched the microphone or created a sticky")
        if expectedTarget == .field {
            try expect(store.notes[sample.id]?.plainText == sample.plainText, "speech changed the sample sticky")
        } else {
            try await wait("the sticky edit to save") { words(store.notes[sample.id]?.plainText ?? "") == words(spoken) }
        }
        try await verifyFieldAction(mode, dictation: editor.string, note: sample.id, board: board, store: store, editor: editor)
    }

    private static func openField(_ mode: Mode, sample: UUID, board: OverlayCoordinator) async throws -> NSTextField {
        switch mode {
        case .search:
            guard let window = board.checkSpreadPanel, let field = board.checkSearchField else { throw Failure("board search missing") }
            try expect(!board.allowsFieldDictation(in: field), "automatic search focus should leave dictation available for the pointer")
            let commandF = try key("f", code: 3, modifiers: .command, in: window)
            try expect(window.performKeyEquivalent(with: commandF), "Command-F did not choose board search")
            return field
        case .newBoard:
            board.checkBoardCommand(.new)
            try await wait("the New Board name field") {
                FieldDictationTarget.focusedControl()?.field.accessibilityLabel() == "Board name"
            }
            guard let field = FieldDictationTarget.focusedControl()?.field else { throw Failure("name prompt closed") }
            return field
        case .renameBoard:
            board.checkBoardCommand(.edit)
            try await wait("the Edit Boards name field") { renameField() != nil }
            guard let field = renameField() else { throw Failure("rename field missing") }
            field.selectText(nil)
            return field
        case .link:
            let note = try await focus(sample, board: board)
            note.editNoteLink(nil)
            try await wait("the Link address field") {
                FieldDictationTarget.focusedControl()?.field.accessibilityLabel() == "Link address"
            }
            guard let field = FieldDictationTarget.focusedControl()?.field else { throw Failure("link address missing") }
            return field
        case .reminder:
            board.checkPerform(.remind(nil), on: sample.uuidString)
            try await wait("the Reminder title field") {
                guard let form = board.checkReminderForm, let control = FieldDictationTarget.focusedControl() else { return false }
                return control.field !== board.checkSearchField && control.editor.string == form.title
            }
            guard let field = FieldDictationTarget.focusedControl()?.field else { throw Failure("reminder title missing") }
            return field
        case .find, .replace:
            let note = try await focus(sample, board: board)
            if mode == .find {
                note.findInNote(nil)
            } else {
                let item = NSMenuItem()
                item.tag = NSTextFinder.Action.showReplaceInterface.rawValue
                note.performFindPanelAction(item)
            }
            try await wait("the Find or Replace field") { finderField(in: note, replacing: mode == .replace) != nil }
            guard let field = finderField(in: note, replacing: mode == .replace) else { throw Failure("Find bar closed") }
            field.selectText(nil)
            return field
        case .boardNote, .floatingNote:
            throw Failure("the sticky editor was requested as a single-line field")
        }
    }

    private static func verifyFieldAction(_ mode: Mode, dictation: String, note: UUID, board: OverlayCoordinator,
                                          store: NoteStore, editor: NSTextView) async throws {
        switch mode {
        case .search:
            try await wait("the dictated search to filter the board") {
                board.checkSpreadModel?.cards.map(\.id) == [note.uuidString]
            }
            guard let window = board.checkSpreadPanel else { throw Failure("board closed") }
            let commandZ = try key("z", code: 6, modifiers: .command, in: window)
            try expect(window.performKeyEquivalent(with: commandZ) && editor.string == draft, "Command-Z should restore the selected search text")
        case .newBoard:
            // The name bar has no Create button: Return makes the board.
            guard let window = board.checkSpreadPanel else { throw Failure("the board closed under the name bar") }
            window.sendEvent(try key("\r", code: 36, in: window))
            try await wait("Return to save the dictated workspace name") { store.orderedBoards.contains { $0.name == dictation } }
        case .renameBoard:
            guard let window = NSApp.keyWindow else { throw Failure("Edit Boards closed") }
            window.sendEvent(try key("\r", code: 36, in: window))
            try await wait("Return to save the new workspace name") {
                store.orderedBoards.first(where: { $0.id == NoteBoard.mainID })?.name == dictation
            }
        case .link:
            guard let sheet = board.checkSpreadPanel?.attachedSheet,
                  let cancel = controls(NSButton.self, in: sheet.contentView).first(where: { $0.title == "Cancel" }) else {
                throw Failure("the Link sheet's Cancel button was missing")
            }
            cancel.performClick(nil)
            try await wait("the Link sheet to close") { board.checkSpreadPanel?.attachedSheet == nil }
        case .reminder:
            try expect(board.checkReminderForm?.title == dictation, "the Reminder title did not retain the dictated text")
            board.checkCloseReminder()
            try await wait("the Remind Me bar to close") { board.checkReminderForm == nil }
        default: break
        }
    }

    private static func focus(_ id: UUID, board: OverlayCoordinator) async throws -> EditorTextView {
        guard let index = board.checkSpreadModel?.cards.firstIndex(where: { $0.id == id.uuidString }) else {
            throw Failure("note to focus is missing")
        }
        board.checkFocus(index)
        try await wait("the sticky editor to receive keyboard focus") {
            guard let editor = board.checkEditor, let window = editor.window else { return false }
            return window.isKeyWindow && window.firstResponder === editor && board.checkSpreadModel?.focus?.isAnimating == false
        }
        guard let editor = board.checkEditor else { throw Failure("the sticky editor closed") }
        return editor
    }

    private static func renameField() -> NSTextField? {
        guard let window = NSApp.keyWindow, window.title == "Edit Boards" else { return nil }
        return controls(NSTextField.self, in: window.contentView).first { $0.isEditable && $0.stringValue == "Main" }
    }

    private static func finderField(in editor: EditorTextView, replacing: Bool) -> NSTextField? {
        let inputs = controls(NSTextField.self, in: editor.enclosingScrollView?.findBarView).filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }
        let find = inputs.first { $0 is NSSearchField } ?? inputs.first
        return replacing ? inputs.first { $0 !== find } : find
    }

    private static func controls<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { controls(type, in: $0) }
    }

    private static func key(_ character: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [],
                            in window: NSWindow) throws -> NSEvent {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: character, charactersIgnoringModifiers: character,
                                         isARepeat: false, keyCode: code) else { throw Failure("test keystroke unavailable") }
        return event
    }

    private static func wholeText(in editor: NSTextView) -> NSRange { NSRange(location: 0, length: editor.string.utf16.count) }

    private static func words(_ text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }

    private static func wait(_ reason: String, seconds: Int = 5, until: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !until() {
            guard ContinuousClock.now < deadline else { throw Failure("timed out waiting for \(reason)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
#endif
