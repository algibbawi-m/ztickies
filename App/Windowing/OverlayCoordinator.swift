import AppKit
import ZtickiesCore

@MainActor
final class OverlayCoordinator: NSObject {
    var onClose: (() -> Void)?
    /// The board or the peek opened on any screen (a kept dictation slip goes up).
    var onShow: (() -> Void)?
    /// A dirty floating editor must finish before a board editor can take the same note.
    var finishFloatingEditor: (() -> Bool)?
    var onNewFloatingSticky: ((CGPoint, NSScreen, Bool) -> Void)?
    var floatingRecognitionInFlight: (() -> Bool)?
    /// At quit, a running dictation ends as at sleep and saves its words so far. False: that save failed.
    var endDictationForTermination: (() -> Bool)?
    var canUseFloatingNote: ((UUID) -> Bool)? {
        didSet { spread.canUseFloatingNote = canUseFloatingNote }
    }
    func floatingEditCompleted() { spread.resumeWaitingFocus() }
    private var wasShowing = false
    /// The gear in the shoe, or Cmd-comma in the spread.
    var onSettings: (() -> Void)?
    /// "Export" on a sticky.
    var onExport: ((UUID, ExportFormat) -> Void)?
    var onKeepOnScreen: ((Note, KeepOnScreenAnchor, NSScreen) -> Void)?
    var onPutAwayFromScreen: ((UUID) -> Void)?
    var onTutorialEnded: (() -> Void)?
    private var wasOpen = false
    let tutorial = TutorialController()
    /// The phase the tutorial was last told about.
    private var tutorialPhase: PanelState.Phase = .idle
    /// A replayed tutorial's practice sticky, to be marked Done once nothing is open.
    private var practiceToRemove: UUID?
    private let hotZones: HotZoneController
    private let store: NoteStore?
    private let drafts: NoteDrafts?
    private let boardNavigation: BoardNavigation?
    private var boardsWindow: BoardsWindowController?
    private var boardNamePrompt: BoardNamePrompt?
    private var trackingBoardMenu = false
    private var prewarmTask: Task<Void, Never>?
    /// Draws the other screens' spreads, one at a time, after the main screen's.
    private var otherScreensTask: Task<Void, Never>?
    #if DEBUG
    var checkBoardSelection: UUID? { boardNavigation?.selection }
    @discardableResult func checkCreateBoard(_ name: String) -> NoteBoard? { createBoard(name) }
    /// Gives a board another colour, as the Edit Boards window does: the stills' tinted glass (visual pass block 1).
    func checkColourBoard(_ id: UUID, _ color: NoteColor) {
        do {
            try boardNavigation?.store.updateBoard(id) { $0.color = color }
            boardsChanged()
        } catch { NSApp.presentError(error) }
    }
    /// The board whose bubble the toolbar draws as the open pill; nil while the pill is All boards or not drawn yet.
    var checkOpenBoardBubble: UUID? {
        guard let pill = checkBoardBubbles().first(where: \.opensMenu), case .board(let index) = pill.item,
              pill.menus.state.boards.indices.contains(index) else { return nil }
        return pill.menus.state.boards[index].id
    }
    /// Clicks the toolbar's bubble of a board that is not open (nil: All boards), as a person would.
    func checkClickBoardBubble(_ id: UUID?) -> Bool {
        guard let bubble = checkBoardBubbles().first(where: { bubble in
            guard !bubble.opensMenu else { return false } // A click on the open pill opens a menu and waits.
            switch bubble.item {
            case .board(let index):
                return bubble.menus.state.boards.indices.contains(index) && bubble.menus.state.boards[index].id == id
            case .all: return id == nil
            case .more, .add: return false
            }
        }) else { return false }
        bubble.performClick(nil)
        return true
    }
    /// Chooses Make Default in the menu that a right-click on that board's toolbar bubble opens.
    func checkPickBoardDefault(_ id: UUID) -> Bool {
        guard let bubble = checkBoardBubbles().first(where: { bubble in
            guard case .board(let index) = bubble.item else { return false }
            return bubble.menus.state.boards.indices.contains(index) && bubble.menus.state.boards[index].id == id
        }) else { return false }
        let menu = bubble.checkContextMenu
        guard let row = menu.items.firstIndex(where: { $0.title == "Make Default" }), menu.items[row].isEnabled else {
            return false
        }
        menu.performActionForItem(at: row)
        return true
    }
    private func checkBoardBubbles() -> [BoardBubbleButton] {
        func find(in view: NSView) -> [BoardBubbleButton] {
            (view as? BoardBubbleButton).map { [$0] } ?? view.subviews.flatMap { find(in: $0) }
        }
        return spread.panel?.contentView.map { find(in: $0) } ?? []
    }
    func checkDeleteBoard(_ board: UUID) { boardEditor()?.checkDelete(board) }
    func checkUndoBoardDeletion() { boardEditor()?.checkUndoDelete() }
    func checkBoardCommand(_ command: BoardCommand) { boardCommand(command) }
    /// The New Board name bar (visual pass block 1: making and editing boards).
    var checkBoardNameShowing: Bool { spread.checkBoardNameShowing }
    var checkBoardNameHasKeyboard: Bool { spread.checkBoardNameHasKeyboard }
    var checkBoardNamePromptShowing: Bool { boardNamePrompt != nil }
    var checkSearchHasKeyboard: Bool { spread.checkSearchHasKeyboard }
    func checkTypeBoardName(_ text: String) { spread.checkTypeBoardName(text) }
    func checkAcceptBoardName() { spread.checkAcceptBoardName() }
    /// Takes a board away with no question and no Undo row: the stills put the store back as they found it.
    func checkRemoveBoard(_ id: UUID) {
        do {
            try boardNavigation?.store.deleteBoard(id)
            boardNavigation?.boardDeleted(id)
            boardsChanged()
        } catch { NSApp.presentError(error) }
    }
    var checkBoards: [NoteBoard] { boardNavigation?.store.orderedBoards ?? [] }
    /// The Edit Boards window, drawn but transparent, for the stills; nil when there are no boards.
    func checkBoardEditorStill() -> NSWindow? { boardEditor()?.checkStillPanel() }
    func checkEndBoardEditorStill() { boardsWindow?.checkEndStill() }
    var checkSpreadModel: SpreadModel? { spread.checkModel }
    var checkEditor: EditorTextView? { spread.checkEditor }
    /// A press through the same pointer monitor route used by the local and global mouse listeners.
    func checkMouseDown(at point: CGPoint, inOtherApp: Bool) { hotZones.checkMouseDown(at: point, inOtherApp: inOtherApp) }
    func checkFocus(_ index: Int) { spread.focusCard(index, clickFraction: CGPoint(x: 0.5, y: 0.5)) }
    func checkEscape() { spread.panel?.onEscape?() }
    /// The Escape key itself, through the application as the keyboard sends it.
    func checkEscapeKey() {
        guard let panel = spread.panel,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                           isARepeat: false, keyCode: 53) else { return }
        NSApp.sendEvent(event)
    }
    /// The Return key itself, through the application as the keyboard sends it.
    func checkReturnKey() {
        guard let panel = spread.panel,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36) else { return }
        NSApp.sendEvent(event)
    }
    /// The Delete now confirmation (visual pass block 4): its line while it shows, and a click on its two chips.
    var checkDeleteDoneLine: String? { spread.checkDeleteDoneLine }
    func checkClickDeleteDoneConfirm() { spread.checkClickDeleteDoneConfirm() }
    func checkClickDeleteDoneCancel() { spread.checkClickDeleteDoneCancel() }
    /// One small two-finger scroll, sent to the spread's window as the trackpad sends it.
    func checkScroll() {
        guard let panel = spread.panel,
              let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -2, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: made) else { return }
        panel.sendEvent(event)
    }
    func checkNewCard() { spread.newCard() }
    func checkPerform(_ action: CardAction, on cardID: String) { spread.perform(action, on: cardID) }
    var checkReminderForm: ReminderForm? { spread.checkReminderForm }
    func checkUseReminderWriter(_ writer: any ReminderWriting) { spread.checkUseReminderWriter(writer) }
    func checkAddReminder(to id: UUID) { spread.checkAddReminder(to: id) }
    func checkCloseReminder() { spread.checkCloseReminder() }
    func checkObserveReminderShare(_ handler: @escaping () -> Void) { spread.checkReminderShare = handler }
    /// The Undo in the toast, whatever its kind (a click on it).
    func checkUndoToast() -> Bool { spread.undoToast() }
    func checkUndo() -> Bool { spread.undo() }
    func checkFind(_ action: FindAction) { spread.find(action) }
    var checkSearchField: NSTextField? { spread.checkField }
    var checkSpreadPanel: NSWindow? { spread.panel }
    /// Ctrl-Tab, sent to the spread's window as the keyboard sends it.
    func checkStep() {
        guard let panel = spread.panel,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                                           isARepeat: false, keyCode: 48) else { return }
        panel.sendEvent(event)
    }

    /// The screen-switch check: the spread opens again in a window covering `frame` (nil: the whole main
    /// screen), through the call `applyState` makes when the spread moves to another screen.
    func checkMoveSpread(to frame: CGRect?) {
        guard let screen = NSScreen.main else { return }
        spread.checkFrame = frame
        spread.show(on: screen, cards: cardsForSpread(), source: .shortcut, transition: state.transition)
    }
    var checkVisibleSpreadWindows: [NSWindow] { spread.checkVisibleWindows }

    /// The main screen's peek, for the isolated peek check.
    var checkPeek: PeekWindowController? { NSScreen.main.flatMap { peeks[ScreenResolver.id(of: $0)] } }
    /// While a check drives the peek, the real pointer is ignored, as it is while filming.
    var checkHoldsPeek = false
    /// Opens the peek on the main screen, as a hover would. `hint`: show the first-run hint or not.
    func checkHover(hint: Bool) {
        guard let screen = NSScreen.main else { return }
        state.reset()
        applyState()
        state.hoverTriggered(on: ScreenResolver.id(of: screen))
        checkHintOverride = hint
        applyState()
        checkHintOverride = nil
    }
    private var checkHintOverride: Bool?

    private var motionDeck = false

    /// How many times a bead was asked to answer a dictation.
    private(set) var checkBeadAnswers = 0
    /// The sign the bead of that screen last showed for a carried out sticky; nil if that screen has no bead.
    func checkCarrySign(onScreen id: UInt32) -> OutStickies.BeadSign? { peeks[id]?.model.lastCarrySign }
    /// The top of that screen, for the dictation check to read its water.
    func checkPeekModel(onScreen id: UInt32) -> PeekModel? { peeks[id]?.model }
    /// A dictated save throws this, before anything is written: the check's made-up failure.
    var checkSaveError: (any Error)?
    /// Saves that failed under `checkSaveError`, each one where the app shows its error.
    private(set) var checkSaveErrorsShown = 0
    #endif
    private var peeks: [UInt32: PeekWindowController] = [:]
    /// The transition number each peek's current animation belongs to.
    private var peekTransitions: [UInt32: UInt64] = [:]
    private let spread = SpreadWindowController()
    private(set) var state = PanelState()
    private var displayedSpreadScreen: UInt32?
    private var spreadCollecting = false
    private var closeTimer: Timer?
    /// What a click in the peek asked the spread to open with. Used by the next `applyState` only.
    private var pendingOpening: SpreadOpening?

    init(hotZones: HotZoneController, store: NoteStore?, autosaver: Autosaver?) {
        self.hotZones = hotZones
        self.store = store
        boardNavigation = store.map { BoardNavigation(store: $0) }
        drafts = if let store, let autosaver { NoteDrafts(store: store, autosaver: autosaver) } else { nil }
        super.init()
        hotZones.onTrigger = { [weak self] id in
            guard let self, mayShow(on: id) else { return }
            #if DEBUG
            if filming || checkHoldsPeek { return }
            #endif
            state.hoverTriggered(on: id)
            applyState()
        }
        hotZones.onGathering = { [weak self] id in
            guard let self else { return }
            #if DEBUG
            if filming || checkHoldsPeek { return }
            #endif
            if let id, !mayShow(on: id) { return }
            let before = state.transition
            if let id { state.beginGathering(on: id) } else { state.cancelGathering() }
            if state.transition != before { applyState() }
        }
        hotZones.onPointer = { [weak self] in self?.trackPointer($0) }
        hotZones.onScreensChanged = { [weak self] in
            guard let self else { return }
            rebuildScreens()
            // A screen that came, or changed its size, gets its window and pictures ahead of its first opening.
            spread.forgetWindows(keeping: NSScreen.screens)
            notesDidChange()
        }
        spread.onFinished = { [weak self] id in self?.finished(id) }
        spread.onRequestCollect = { [weak self] in self?.requestCollect() }
        spread.drafts = drafts
        spread.boardNavigation = boardNavigation
        spread.onBoardCommand = { [weak self] in self?.boardCommand($0) }
        spread.onFocus = { [weak self] in
            self?.state.focusCard()
            self?.tellTutorial()
        }
        spread.onSettings = { [weak self] in self?.onSettings?() }
        spread.onExport = { [weak self] in self?.onExport?($0, $1) }
        spread.onKeepOnScreen = { [weak self] in
            self?.onKeepOnScreen?($0, $1, $2)
        }
        spread.onPinnedToScreen = { [weak self] in self?.tutorial.handle(.pinnedToScreen($0)) }
        spread.onPutAwayFromScreen = { [weak self] in self?.onPutAwayFromScreen?($0) }
        // The tutorial's "More to try" only listens: these change nothing the spread does.
        spread.onMarkedDone = { [weak self] in self?.tutorial.handle(.markedDone) }
        spread.onTagFiltered = { [weak self] in self?.tutorial.handle(.tagFiltered) }
        spread.onDictationCancel = { [weak self] in self?.onBoardDictationCancel?() }
        spread.onClosing = { [weak self] in self?.onBoardClosing?() }
        spread.onLeaveFocus = { [weak self] in
            guard let self, state.phase == .focus else { return }
            state.escape()
            tellTutorial()
        }
        spread.onEscape = { [weak self] in
            guard let self else { return }
            if state.phase == .focus {
                _ = spread.leaveFocus()
            } else {
                state.escape()
                applyState()
            }
        }
        tutorial.onEnd = { [weak self] practice in
            self?.practiceToRemove = practice
            self?.removePracticeIfIdle()
            self?.onTutorialEnded?()
        }
        tutorial.onBackdropPreview = { [weak self] appearance in self?.spread.previewTutorialBackdrop(appearance) }
        tutorial.onColourPickerClosed = { [weak self] in self?.spread.restoreKeyboardAfterTutorialPicker() }
        spread.tutorialColourPickerHasKeyboard = { [weak self] in self?.tutorial.colourPickerHasKeyboard == true }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(close),
                                                        name: NSWorkspace.willSleepNotification, object: nil)
        rebuildScreens()
    }

    /// Starts the tutorial on the pointer's screen. `replay`: from Settings, so its practice sticky does not stay.
    func startTutorial(replay: Bool) {
        practiceToRemove = nil
        tutorialPhase = state.phase
        tutorial.start(replay: replay, on: ScreenResolver.pointerScreen())
        tutorial.handle(.surface(Self.surface(state.phase)))
    }

    /// A dictation was saved and written to a sticky: the tutorial's dictation step is done when it is the
    /// step the owner is on. Its sticky is a real one and stays, on a replay too.
    func dictationSaved() { tutorial.handle(.dictated) }

    /// A dictation started or ended, or the Mac's microphone prompt was answered: the tutorial reads the
    /// microphone's state again.
    func dictationStateChanged() { tutorial.refreshMicrophone() }

    /// Tells the tutorial what the owner just did, read from the change of phase.
    private func tellTutorial() {
        let old = tutorialPhase, new = state.phase
        tutorialPhase = new
        if tutorial.isRunning, old != new {
            if old == .focus, let id = tutorial.focused {
                tutorial.focusEnded(wrote: drafts?.note(id) != nil && drafts?.isBlank(id) == false)
                // "More to try": a sticky left holding a hashtag, read by the app's own tag parser.
                if let text = drafts?.note(id)?.plainText, !TagParser.tags(in: text).isEmpty { tutorial.handle(.tagWritten) }
            }
            if new == .focus, let info = spread.focusInfo { tutorial.focusBegan(info.id, new: info.isNew) }
            if new != .idle, let id = state.screenID,
               let screen = NSScreen.screens.first(where: { ScreenResolver.id(of: $0) == id }) {
                tutorial.move(to: screen)
            }
            tutorial.handle(.surface(Self.surface(new)))
        }
        removePracticeIfIdle()
    }

    /// "Replay leaves your notes as they were": the sticky made for practice moves to Done, where it can
    /// be restored until its Done retention period ends. Only when nothing is open, so no card vanishes under the owner's eyes.
    private func removePracticeIfIdle() {
        guard state.phase == .idle, let id = practiceToRemove else { return }
        practiceToRemove = nil
        do { try spread.markDoneQuietly(id) } catch { NSApp.presentError(error) }
    }

    private static func surface(_ phase: PanelState.Phase) -> TutorialGuide.Surface {
        switch phase {
        case .idle, .gathering, .collecting: .none
        case .dripping, .peek, .retracting: .peek
        case .dealing, .spread, .focus: .spread
        }
    }

    /// - viaShortcut: false for the menu bar's "Show Stickies", which must not count as the tutorial's shortcut step.
    func toggleSpread(viaShortcut: Bool = true) {
        #if DEBUG
        motionDeck = false
        #endif
        guard let screen = ScreenResolver.pointerScreen() else { return }
        let id = ScreenResolver.id(of: screen)
        guard mayShow(on: id) else {
            // The pointer's screen may not show Ztickies (an app is full screen there, with "Open over
            // full-screen apps" off). The shortcut then only puts an open spread away. It used to move the
            // spread to that screen, where it could not be seen and still took the keyboard.
            requestCollect()
            return
        }
        state.toggleSpread(on: id)
        if viaShortcut { tutorial.handle(.shortcutUsed) }
        applyState()
    }

    /// A blank sticky ready to type in, on the open board or at the pointer.
    func newSticky(viaShortcut: Bool = false) {
        if isBoardOpen {
            open(.new)
            return
        }
        let pointer = NSEvent.mouseLocation
        guard drafts != nil, let screen = ScreenResolver.pointerScreen(at: pointer),
              mayShow(on: ScreenResolver.id(of: screen)) else { return }
        if phase != .idle { close() }
        onNewFloatingSticky?(pointer, screen, viaShortcut)
    }

    /// The paste shortcut: what the clipboard holds becomes a new sticky, shown open in the spread.
    /// Nothing to paste: the Mac's alert sound, and nothing else changes.
    func pasteSticky(from pasteboard: NSPasteboard = .general) {
        guard let drafts else { return }
        do {
            guard let incoming = try PasteNormalizer.read(pasteboard),
                  !incoming.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                NSSound.beep()
                return
            }
            guard spread.flushEditor() else { return }
            // Ink is the theme's, set again whenever the sticky is shown; light here is never what is seen.
            let text = PasteNormalizer.normalize(incoming, dark: false)
            let note = try drafts.newNote(color: Preferences.newColor, board: boardNavigation?.destination ?? NoteBoard.mainID)
            try drafts.update(id: note.id, rtfData: RTFCodec.encode(text))
            try drafts.flush()
            open(.card(note.id.uuidString), addingSticky: true)
        } catch { NSApp.presentError(error) }
    }

    /// Dictation: a new sticky with these words, at the front of the stickies, whatever is open (v2 plan,
    /// Claude's call 2). With the spread open it joins the grid behind whatever is being done: a sticky in
    /// Focus keeps the keyboard, and a search or a tag stays as it is.
    @discardableResult
    func saveDictated(_ text: String) -> UUID? {
        guard let drafts else { return nil }
        do {
            #if DEBUG
            if let checkSaveError { throw checkSaveError }
            #endif
            let note = try drafts.newNote(color: Preferences.newColor, board: boardNavigation?.destination ?? NoteBoard.mainID)
            try drafts.update(id: note.id, rtfData: RTFCodec.encode(NSAttributedString(string: text)))
            try drafts.flush()
            spread.showArrived()
            return note.id
        } catch {
            #if DEBUG
            // The check's own failure: counted in place of the app-modal alert, which would wait for a click.
            if checkSaveError != nil {
                checkSaveErrorsShown += 1
                return nil
            }
            #endif
            NSApp.presentError(error)
            return nil
        }
    }

    /// A dictated sticky's slip was drawn up: the bead on that screen answers it (orchestrator's ruling 10: at
    /// the draw-up, not at the save). No screen given: the pointer's. `after`: how long until the top takes it in;
    /// the kept slip's `dictationLeave` by default. `opening`: an out sticky that goes up by itself, so the top
    /// opens as its flight starts.
    /// `startLean`: how far an opening top leans toward the sticky as it opens (`OutStickyGeometry.topLean`).
    func answerDictation(on screen: NSScreen?, after wait: TimeInterval = Motion.dictationLeave, opening: Bool = false,
                         startLean: CGFloat = 0) {
        #if DEBUG
        checkBeadAnswers += 1
        #endif
        guard let screen = screen ?? ScreenResolver.pointerScreen() else { return }
        peeks[ScreenResolver.id(of: screen)]?.model.answerDictation(after: wait, opening: opening, startLean: startLean)
    }

    // MARK: Out stickies (docs/plans/2026-11-17-dictated-sticky-stays.md)

    /// Dictation distinguishes an idle board from a peek that it is about to close.
    var phase: PanelState.Phase { state.phase }

    /// The board is open: the board decides where a dictation goes (`boardDictationTarget(at:)`).
    var isBoardOpen: Bool { state.isSpreadOpen }

    func allowsFieldDictation(in field: NSTextField) -> Bool { spread.allowsFieldDictation(in: field) }

    // MARK: A dictation on the open board (docs/plans/2026-11-18-open-board-pointer-plan.md)

    /// A click, key or scroll in the board while its dictation listens: the dictation is to be cancelled (R8).
    var onBoardDictationCancel: (() -> Void)?
    /// The board is closing while its dictation runs: every word shown is to be saved now (R15).
    var onBoardClosing: (() -> Void)?

    /// Where a dictation that starts now goes, with the pointer at `screenPoint` (screen points): decided once.
    func boardDictationTarget(at screenPoint: CGPoint) -> SpreadWindowController.DictationHold {
        spread.dictationTarget(at: screenPoint)
    }
    /// The board's session starts: its picture shows, with the live words of `session`, and the board's input goes
    /// to it. The toolbar kind's new, unsaved sticky comes back (plan R17); nil for every other kind.
    @discardableResult
    func beginBoardDictation(_ hold: SpreadWindowController.DictationHold, session: ListeningModel? = nil) -> UUID? {
        spread.beginDictation(hold, session: session)
    }
    /// Dictated words onto the end of this sticky, as a normal edit (plan R10, R11): one write, through the drafts.
    /// The stored bytes from before and after come back, for the toast's Undo. A sticky gone by the save (a sync or
    /// another Mac marked it Done, R14) cannot take new words: they become a new sticky at the front, so no
    /// word is lost. Nil: the save failed, and the error was shown. The board shows the change when its session's
    /// display ends.
    func addDictated(_ text: String, to id: UUID) -> SpreadWindowController.BoardSave? {
        guard let drafts, spread.prepareForAddition(to: id) else { return nil }
        do {
            #if DEBUG
            if let checkSaveError { throw checkSaveError }
            #endif
            guard let note = drafts.note(id), note.details.doneAt == nil else {
                let made = try drafts.newNote(color: Preferences.newColor, board: boardNavigation?.destination ?? NoteBoard.mainID)
                try drafts.update(id: made.id, rtfData: RTFCodec.encode(NSAttributedString(string: text)))
                try drafts.flush()
                return .created(made.id)
            }
            // Ink is the theme's, set again whenever the sticky is shown; the encoder leaves the default ink out.
            guard let change = try NoteAddition.apply(words: text, to: note.rtfData,
                                                      typing: Theme.editorAttributes(dark: false)) else { return nil }
            // Focus must not open on a kept document with the old text, even when the write below fails.
            spread.forgetDocument(id)
            try drafts.update(id: id, rtfData: change.after)
            try drafts.flush()
            return .added(id, before: change.before, after: change.after)
        } catch {
            #if DEBUG
            if checkSaveError != nil {
                checkSaveErrorsShown += 1
                return nil
            }
            #endif
            NSApp.presentError(error)
            return nil
        }
    }
    /// Dictated words spoken onto the glass of the open board: a new sticky with its place in My order (plan R12),
    /// in one write, through the drafts. `placement` is the hold's (nil: the front, as in a date view, R13). A search
    /// or a tag is put away first. The grid is not refreshed here: the new card joins it at the session's slide, so
    /// it never shows in the grid while the paper still hangs. Nil: the save failed (the error was shown), or the
    /// board is not editable (R23); the paper then keeps its words for the keep time.
    func saveDictated(_ text: String, placement: MoveTarget?) -> SpreadWindowController.BoardSave? {
        guard let drafts, spread.isEditable else { return nil }
        do {
            #if DEBUG
            if let checkSaveError { throw checkSaveError }
            #endif
            spread.putAwayFindingForNewSticky()
            let note = try drafts.newNote(color: Preferences.newColor, placement: placement,
                                          board: boardNavigation?.destination ?? NoteBoard.mainID)
            try drafts.update(id: note.id, rtfData: RTFCodec.encode(NSAttributedString(string: text)))
            try drafts.flush()
            return .created(note.id)
        } catch {
            #if DEBUG
            if checkSaveError != nil {
                checkSaveErrorsShown += 1
                return nil
            }
            #endif
            NSApp.presentError(error)
            return nil
        }
    }
    /// Dictated words from the toolbar of the open board: they go into the new sticky the board made at the hold,
    /// already in its place at the front (plan R17). Its first write, through the drafts; nothing was written before.
    /// A draft gone by the save gives a new sticky at the front, so no word is lost. Nil: the save failed (the error
    /// was shown); the board's card keeps its words for the keep time.
    func saveDictated(_ text: String, into draft: UUID) -> SpreadWindowController.BoardSave? {
        guard let drafts else { return nil }
        guard drafts.note(draft) != nil else { return saveDictated(text, placement: nil) }
        do {
            #if DEBUG
            if let checkSaveError { throw checkSaveError }
            #endif
            try drafts.update(id: draft, rtfData: RTFCodec.encode(NSAttributedString(string: text)))
            try drafts.flush()
            return .created(draft)
        } catch {
            #if DEBUG
            if checkSaveError != nil {
                checkSaveErrorsShown += 1
                return nil
            }
            #endif
            NSApp.presentError(error)
            return nil
        }
    }
    /// Dictated words at the caret of the sticky in Focus (plan R18): the editor puts them in as one edit, saved as
    /// typing is. A Focus that has gone or never showed the words gives a new sticky at the front, so no word is lost.
    /// Nil: that save failed (the error was shown).
    func addDictatedAtCaret(_ text: String, of id: UUID) -> SpreadWindowController.BoardSave? {
        spread.commitDictationAtCaret(text, note: id) { self.saveDictated(text, placement: nil) }
    }
    /// The words heard so far, for a session at the caret: the editor shows them, unsaved.
    func boardDictationWords(confirmed: String, provisional: String) {
        spread.dictationWords(confirmed: confirmed, provisional: provisional)
    }
    /// The hold was let go: input in the board is now only used up, not a cancel.
    func boardDictationReleased() { spread.dictationReleased() }
    /// The words were saved: the tick and the toast, whose Undo puts back `save`.
    func boardDictationSaved(_ save: SpreadWindowController.BoardSave) { spread.dictationSaved(save) }
    /// The save failed: the words stay for the keep time, with no tick and no toast.
    func boardDictationFailed() { spread.dictationFailed() }
    /// Let go with no words.
    func boardDictationNothingHeard() { spread.dictationNothingHeard() }
    /// The flow cancelled while listening.
    func boardDictationCancelled() { spread.dictationCancelled() }
    /// A dictation runs on the board.
    var isBoardDictating: Bool { spread.isDictating }
    /// A sticky's text was written outside its editor (words onto a card): Focus must not open on the old text.
    func boardNoteChanged(_ id: UUID) { spread.forgetDocument(id) }

    func markDictatedDone(_ id: UUID) -> Bool {
        guard let drafts else { return false }
        do {
            try drafts.markDone(id)
            spread.showArrived()
            tutorial.handle(.markedDone)
            return true
        } catch {
            NSApp.presentError(error)
            return false
        }
    }

    func undoDictatedDone(_ id: UUID) -> Bool {
        guard let drafts, var details = drafts.note(id)?.details, details.doneAt != nil else { return false }
        do {
            details.doneAt = nil
            try drafts.undoDoneChange(id, to: details)
            spread.showArrived()
            return true
        } catch {
            NSApp.presentError(error)
            return false
        }
    }

    /// Done and deleted stickies cannot appear in floating windows or in the launch offer.
    func dictatedNote(_ id: UUID) -> Note? {
        guard let note = drafts?.note(id), note.details.doneAt == nil else { return nil }
        return note
    }

    func newFloatingDraft() -> Note? {
        do {
            return try drafts?.newNote(color: Preferences.newColor, board: boardNavigation?.destination ?? NoteBoard.mainID)
        } catch { NSApp.presentError(error); return nil }
    }

    /// An unwritten floating draft has no saved record to keep.
    func discardBlankFloatingDraft(_ id: UUID) {
        guard let drafts, drafts.isUnsaved(id), drafts.isBlank(id) else { return }
        do {
            try drafts.discard(id)
            spread.forgetDocument(id)
        } catch { NSApp.presentError(error) }
    }

    func floatingDocument(_ id: UUID) -> EditorDocument? {
        guard !isBoardOpen, let drafts, let note = dictatedNote(id) else { return nil }
        do { return try spread.document(for: note, drafts: drafts) }
        catch { NSApp.presentError(error); return nil }
    }

    func changeFloatingNote(_ document: EditorDocument, action: CardAction) {
        guard let drafts, dictatedNote(document.id) != nil else { return }
        do {
            switch action {
            case .color(let color):
                try drafts.updateDetails(document.id) { $0.color = color }
                Preferences.lastColor = color
            case .togglePin:
                try drafts.updateDetails(document.id) { $0.pinned.toggle() }
            case .duplicate:
                try drafts.duplicate(document.id)
            default:
                return
            }
            if let note = drafts.note(document.id) {
                document.colorIndex = Preferences.shownIndex(of: note)
                document.pinned = note.details.pinned
            }
            spread.showArrived()
        } catch { NSApp.presentError(error) }
    }

    func shareFloatingNote(_ id: UUID, at anchor: CGRect, in view: NSView) {
        spread.share(id, at: anchor, in: view)
    }

    /// The same reminder bar and permission flow serve both editors.
    func remindFloatingNote(_ id: UUID) { open(.reminder(id)) }

    /// The board may have opened after the hold. It has no board dictation display to refresh the card.
    func addDictated(_ text: String, toFloatingNote id: UUID) -> SpreadWindowController.BoardSave? {
        guard let saved = addDictated(text, to: id) else { return nil }
        spread.showArrived()
        return saved
    }

    func undoDictatedAddition(to id: UUID, before: Data, after: Data) {
        do {
            try spread.undoAddition(to: id, before: before, after: after)
            spread.showArrived()
        } catch { NSApp.presentError(error) }
    }

    /// "Open in Stickies" on an out sticky: the board opens with that sticky in Focus.
    func openSticky(_ id: UUID) { open(.card(id.uuidString)) }

    /// The bead of that screen shows the sign of a carried out sticky.
    func showCarrySign(_ sign: OutStickies.BeadSign, onScreen id: UInt32) { peeks[id]?.model.carrySign(sign) }
    /// The top of that screen leans toward a carried out sticky (round 4).
    func showCarryLean(_ lean: CGFloat, onScreen id: UInt32) { peeks[id]?.model.carryLean(lean) }
    /// The model's lean on that screen's top, for the dictation check.
    func checkTopLean(onScreen id: UInt32) -> CGFloat? { peeks[id]?.model.lean }
    /// A dictation's drop leaves the top of `screen`: the top buds and springs back.
    func showDictationStart(on screen: NSScreen) { peeks[ScreenResolver.id(of: screen)]?.model.dictationStarts() }

    /// Dictation starts listening: a peek that is gathering, dropping or open is put away, so the drop at the
    /// top of the screen is the listening one. An open spread stays.
    func makeRoomForListening() {
        if [.gathering, .dripping, .peek, .retracting].contains(state.phase) { close() }
    }

    /// Opens the spread on the pointer's screen with one sticky in Focus; if it is open already, the sticky
    /// comes out of the shoe there.
    private func open(_ opening: SpreadOpening, addingSticky: Bool = false) {
        #if DEBUG
        motionDeck = false
        #endif
        if !state.isSpreadOpen, state.phase != .collecting {
            guard let screen = ScreenResolver.pointerScreen() else { return }
            let id = ScreenResolver.id(of: screen)
            guard mayShow(on: id) else { return }
            pendingOpening = opening
            state.openSpread(on: id)
            applyState()
            pendingOpening = nil
            return
        }
        if state.phase == .collecting, let id = state.screenID {
            state.openSpread(on: id)
            applyState()
        }
        switch opening {
        case .new: spread.newCard()
        case .card(let id): if let id = UUID(uuidString: id) { spread.reveal(id, addingSticky: addingSticky) }
        case .reminder(let id): spread.reveal(id, remind: true)
        }
    }

    /// With "Open over full-screen apps" off, the overlay is not in another app's full-screen Space:
    /// nothing may open there unseen.
    private func mayShow(on screenID: UInt32) -> Bool {
        Preferences.overFullScreen || peeks[screenID]?.panel.isOnActiveSpace != false
    }

    /// A setting changed: the bead, the full-screen rule and the cards follow at once.
    func settingsChanged(redrawCards: Bool) {
        if !Preferences.hoverActive, state.tracksPeekPointer || state.phase == .gathering { close() }
        peeks.values.forEach { $0.followSettings() }
        spread.followSettings()
        if redrawCards { spread.followColours(); prewarmSpread() }
    }

    /// Settings, or a file panel, opens: the spread is collected first (DESIGN.md 10), and the peek goes away.
    /// The overlay sits above ordinary windows, so anything shown while it is up would be hidden under it.
    func makeWay() {
        if state.isSpreadOpen { requestCollect() } else if state.phase != .collecting { close() }
    }

    /// Draws the spread once, invisibly, on the main screen (see SpreadWindowController.prewarm). Every other
    /// screen follows, one at a time and only while nothing is open, so neither the launch nor an opening on
    /// the main screen waits for them. Before, only the main screen was drawn ahead: the first opening on
    /// another screen built its window and drew it for the first time while the cards were dealt.
    func prewarmSpread() {
        otherScreensTask?.cancel()
        guard !state.isSpreadOpen, state.phase != .collecting, let main = NSScreen.main else { return }
        let cards = cardsForSpread()
        CardSnapshot.prewarm(cards)
        spread.prewarm(on: main, cards: cards)
        let others = NSScreen.screens.filter { $0 != main }
        guard !others.isEmpty else { return }
        otherScreensTask = Task { @MainActor [weak self] in
            for screen in others {
                try? await Task.sleep(for: .seconds(Motion.spreadPrewarm))
                guard !Task.isCancelled, let self, state.phase == .idle, NSScreen.screens.contains(screen) else { return }
                spread.prewarm(on: screen, cards: cards)
            }
        }
    }

    var focusedNoteID: UUID? { spread.focusInfo?.id }

    func doneNotesExpired(_ ids: [UUID]) { spread.doneNotesExpired(ids) }

    /// Coalesce a batch of store announcements without delaying or changing any write.
    func notesDidChange() {
        prewarmTask?.cancel()
        prewarmTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            self?.prewarmSpread()
        }
    }

    func outNotesChanged(_ notes: Set<UUID>) {
        spread.notesOut = Set(notes.map(\.uuidString))
    }

    /// A staying sticky's paper is placed (visual pass block 5): the open board's picture of it follows.
    func keptPaperPlaced(_ note: UUID, frame: CGRect, tilt: Double, text: String) {
        spread.keptPaperPlaced(note, frame: frame, tilt: tilt, text: text)
    }

    private func cardsForSpread() -> [SpreadCard] {
        #if DEBUG
        if motionDeck { return FakeCard.deck(MotionTuning.shared.cardCount).map { SpreadCard(sample: $0) } }
        #endif
        guard let boardNavigation, let drafts else {
            return (store?.orderedNotes ?? []).map { SpreadCard(note: $0) }
        }
        let notes = boardNavigation.ordered(drafts, searching: false)
        return boardNavigation.cards(notes, searching: false)
    }

    private var boardMenu: BoardMenuState? {
        #if DEBUG
        if motionDeck { return nil }
        #endif
        return boardNavigation?.menu
    }

    private func boardCommand(_ command: BoardCommand) {
        guard let boardNavigation else { return }
        switch command {
        case .select(let id):
            guard id != boardNavigation.selection, spread.prepareBoardSwitch() else { return }
            boardNavigation.select(id)
            boardsChanged()
            tutorial.handle(.boardOpened)
        case .makeDefault(let id):
            do {
                try boardNavigation.makeDefault(id)
                boardsChanged()
            } catch { NSApp.presentError(error) }
        case .new:
            guard spread.prepareBoardSwitch() else { return }
            if let boardNamePrompt { boardNamePrompt.show(); return }
            // The name is asked for inside the board, under the shoe, so the board stays open (visual pass block 1:
            // making and editing boards). From the peek, the board opens first. Nothing is made until it is accepted.
            if !state.isSpreadOpen { toggleSpread(viaShortcut: false) }
            let asked = state.isSpreadOpen && spread.askBoardName({ [weak self] name in
                guard let self, let name else { return }
                createBoard(name)
            })
            if !asked { askBoardNameInAlert() }
        case .edit:
            guard spread.prepareBoardSwitch(), let window = boardEditor() else { return }
            window.show()
        }
    }

    /// The board could not open: the name is asked for in the standard alert, and the board opens on the new board.
    private func askBoardNameInAlert() {
        let prompt = BoardNamePrompt { [weak self] name in
            guard let self else { return }
            boardNamePrompt = nil
            if let name, createBoard(name) != nil, !state.isSpreadOpen { toggleSpread(viaShortcut: false) }
        }
        boardNamePrompt = prompt
        prompt.show()
    }

    @discardableResult
    private func createBoard(_ name: String) -> NoteBoard? {
        guard let boardNavigation else { return nil }
        do {
            let board = try boardNavigation.store.createBoard(name: name)
            boardNavigation.select(board.id)
            boardsChanged()
            // The new board opens with it: that is not yet "another board opened" for the tutorial.
            tutorial.handle(.boardMade)
            return board
        } catch {
            NSApp.presentError(error)
            return nil
        }
    }

    private func boardEditor() -> BoardsWindowController? {
        guard let boardNavigation else { return nil }
        if let boardsWindow { return boardsWindow }
        let window = BoardsWindowController(navigation: boardNavigation) { [weak self] in self?.boardsChanged() }
        boardsWindow = window
        return window
    }

    private func boardsChanged() {
        spread.boardsChanged()
        for peek in peeks.values where peek.showsShelf {
            peek.model.boardMenu = boardMenu
            peek.model.replaceCards(cardsForSpread())
        }
        notesDidChange()
    }

    @objc func close() {
        state.reset()
        applyState()
    }

    @discardableResult
    func flushEditor() -> Bool { spread.flushEditor() }

    /// A released recording can still have a final word in the engine. Keep the app alive
    /// until the bound floating editor has finished its save. Any other running dictation ends first, as at
    /// sleep, so its words are saved before the flush.
    func flushForTermination() -> Bool {
        floatingRecognitionInFlight?() != true && endDictationForTermination?() != false && flushEditor()
    }

    func stop() {
        prewarmTask?.cancel()
        otherScreensTask?.cancel()
        tutorial.dismiss()
        boardsWindow?.close()
        boardNamePrompt?.cancelPrompt()
        closeTimer?.invalidate()
        spread.close()
        peeks.values.forEach { $0.panel.close() }
        peeks.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    #if DEBUG
    /// Motion Lab: play the drop on the pointer's screen, as a hover would.
    func replayDrop() {
        guard let screen = ScreenResolver.pointerScreen() else { return }
        state.reset()
        applyState()
        state.hoverTriggered(on: ScreenResolver.id(of: screen))
        applyState()
    }

    /// Motion Lab: deal again on the pointer's screen, starting from the shortcut path.
    func replayDeal() {
        motionDeck = true
        guard let screen = ScreenResolver.pointerScreen() else { return }
        state.reset()
        applyState()
        state.openSpread(on: ScreenResolver.id(of: screen))
        applyState()
    }

    func collectNow() { requestCollect() }

    // MARK: Motion film (Debug): drives each step by hand on the main screen, with every window invisible.

    /// While filming, the pointer and hover are ignored, so the user's mouse cannot change the scene.
    private(set) var filming = false
    private var filmScreenID: UInt32? { NSScreen.main.map(ScreenResolver.id(of:)) }

    func filmBegin() { motionDeck = !SpreadCheck.isRequested; filming = true; spread.isFilming = true; filmStep { $0.reset() } }
    func filmEnd() { motionDeck = false; filming = false; filmStep { $0.reset() }; spread.isFilming = false }
    func filmGather() { filmStep { if let id = filmScreenID { $0.beginGathering(on: id) } } }
    func filmLeave() { filmStep { $0.cancelGathering() } }
    func filmTrigger() { filmStep { if let id = filmScreenID { $0.hoverTriggered(on: id) } } }
    func filmClickPeek() { filmStep { $0.clickPeek() } }
    func filmShortcut() { filmStep { if let id = filmScreenID { $0.openSpread(on: id) } } }
    func filmEscape() { filmStep { $0.escape() } }
    func filmFinishNow() {
        peeks.values.forEach { $0.model.finishNow() }
        spread.finishNow()
    }

    /// The main screen's peek window and the spread window, bottom to top.
    var filmWindows: [NSWindow] {
        var windows: [NSWindow] = []
        if let id = filmScreenID, let peek = peeks[id] { windows.append(peek.panel) }
        if let panel = spread.panel { windows.append(panel) }
        return windows
    }

    private func filmStep(_ change: (inout PanelState) -> Void) {
        change(&state)
        applyState()
        hideForFilm()
    }

    /// Windows stay drawn but transparent on screen; the film photographs their views directly.
    func hideForFilm() {
        guard filming else { return }
        for window in filmWindows {
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
    }
    #endif

    private func finished(_ id: UInt64) {
        if state.finishTransition(ifCurrent: id) { applyState() }
    }

    private func requestCollect() {
        guard state.isSpreadOpen, let id = state.screenID else { return }
        state.toggleSpread(on: id)
        applyState()
    }

    private func rebuildScreens() {
        close()
        tutorial.screensChanged()
        peeks.values.forEach { $0.panel.close() }
        peeks.removeAll()
        peekTransitions.removeAll()
        for screen in NSScreen.screens {
            let id = ScreenResolver.id(of: screen)
            guard let hotZone = hotZones.zones.first(where: { $0.screenID == id }) else { continue }
            let peek = PeekWindowController(screen: screen, hotZone: hotZone.rect)
            peek.onOpenSpread = { [weak self] opening in
                guard let self, state.screenID == id else { return }
                pendingOpening = opening
                state.clickPeek()
                applyState()
                pendingOpening = nil
            }
            peek.onBoardCommand = { [weak self] command in
                guard let self, state.screenID == id else { return }
                boardCommand(command)
            }
            peek.onBoardMenuTracking = { [weak self] tracking in
                guard let self else { return }
                trackingBoardMenu = tracking
                if tracking {
                    closeTimer?.invalidate()
                    closeTimer = nil
                } else {
                    trackPointer(NSEvent.mouseLocation)
                    scheduleClose()
                }
            }
            peek.onFinished = { [weak self] in
                guard let self, let transition = peekTransitions[id] else { return }
                finished(transition)
            }
            peeks[id] = peek
        }
    }

    private func trackPointer(_ point: CGPoint) {
        #if DEBUG
        if filming || checkHoldsPeek { return }
        #endif
        guard !trackingBoardMenu, state.tracksPeekPointer, let id = state.screenID, let peek = peeks[id],
              let hotZone = hotZones.zones.first(where: { $0.screenID == id }) else { return }
        peek.trackPointer(point)
        let oldDeadline = state.closeDeadline
        let oldTransition = state.transition
        state.updateKeepAlive(peek.geometry.keepsPeekAlive(at: point, hotZone: hotZone.rect),
                              at: ProcessInfo.processInfo.systemUptime, grace: Motion.peekLeaveGrace)
        if oldDeadline != state.closeDeadline { scheduleClose() }
        // Re-entering during the retract turns the drop round (DESIGN.md 3.3).
        if oldTransition != state.transition { applyState() }
    }

    private func scheduleClose() {
        closeTimer?.invalidate()
        closeTimer = nil
        guard !trackingBoardMenu, let deadline = state.closeDeadline else { return }
        let timer = Timer(timeInterval: max(0, deadline - ProcessInfo.processInfo.systemUptime),
                          target: self, selector: #selector(checkClose), userInfo: nil, repeats: false)
        closeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func checkClose() {
        closeTimer = nil
        // Recheck the real pointer before closing, even if the last movement event was missed.
        trackPointer(NSEvent.mouseLocation)
        state.checkDeadline(at: ProcessInfo.processInfo.systemUptime)
        applyState()
    }

    /// Moves every window to the current phase. Animations report back through `finished`;
    /// nothing here completes a transition by itself.
    private func applyState() {
        if !wasShowing, [.dripping, .peek, .dealing, .spread, .focus].contains(state.phase),
           finishFloatingEditor?() == false {
            state.reset()
        }
        let open = state.phase != .idle
        if !wasOpen && open { boardNavigation?.open() }
        if wasOpen && !open {
            boardNavigation?.close()
            onClose?()
            CardSnapshot.trim(to: cardsForSpread())
        }
        wasOpen = open
        let showing = [.dripping, .peek, .dealing, .spread, .focus].contains(state.phase)
        if showing, !wasShowing { onShow?() }
        wasShowing = showing
        let spreadUp = state.isSpreadOpen || state.phase == .collecting
        hotZones.tracksOverlayPointer = state.tracksPeekPointer
        hotZones.suppressedScreenID = spreadUp ? state.screenID : nil
        let pointer = NSEvent.mouseLocation

        if spreadUp, let id = state.screenID {
            if displayedSpreadScreen != id,
               let screen = NSScreen.screens.first(where: { ScreenResolver.id(of: $0) == id }) {
                if let old = displayedSpreadScreen { peeks[old]?.setHidden(false) }
                let peek = peeks[id]
                let source: SpreadModel.Source = peek?.showsShelf == true
                    ? .peek(peek!.shelfInScreen, scroll: peek!.model.scroll) : .shortcut
                displayedSpreadScreen = id
                spreadCollecting = state.phase == .collecting
                #if DEBUG
                spread.isEditable = !motionDeck
                #endif
                spread.show(on: screen, cards: cardsForSpread(), source: source, transition: state.transition,
                            opening: pendingOpening)
                // Hand-over: the spread now draws the shelf at the same place; hide ours after its first frame.
                DispatchQueue.main.async { [weak peek] in
                    peek?.setStage(.handedOver, pointer: pointer)
                    peek?.setHidden(true)
                }
            } else if state.phase == .collecting, !spreadCollecting {
                spreadCollecting = true
                spread.collect(transition: state.transition)
            } else if state.phase == .dealing, spreadCollecting {
                spreadCollecting = false
                spread.reopen(transition: state.transition)
            }
        } else if let old = displayedSpreadScreen {
            displayedSpreadScreen = nil
            spreadCollecting = false
            // The bead returns first, at the spot where the collect ended, then the spread goes.
            peeks[old]?.setStage(.rest, pointer: pointer)
            // After a collect the edge water holds the drop it took in; the peek window lets it spring back.
            if let water = spread.waterAtEdge { peeks[old]?.model.settle(from: water) }
            peeks[old]?.setHidden(false)
            spread.hide()
        }

        for (id, peek) in peeks where !(spreadUp && id == state.screenID) {
            let stage = state.screenID == id ? Self.peekStage(state.phase) : .rest
            if stage != peek.model.stage { peekTransitions[id] = state.transition }
            if peek.model.stage == .rest, stage != .rest {
                // The shelf is filled, and sized, just before it shows: always the stickies as they are now.
                peek.configure(cards: cardsForSpread(), hint: showsPeekHint, board: boardMenu)
            }
            if stage == .dripping, peek.model.stage != .dripping, countsPeekOpens { Preferences.peekOpens += 1 }
            peek.setStage(stage, pointer: pointer)
        }
        scheduleClose()
        tellTutorial()
    }

    /// "Click to spread" shows for the first three opens, then never again (DESIGN.md 6).
    private var showsPeekHint: Bool {
        #if DEBUG
        if let checkHintOverride { return checkHintOverride }
        #endif
        return countsPeekOpens && Preferences.peekOpens < Theme.peekHintOpens
    }

    /// Debug films and checks open the peek by themselves; those opens are not the owner's.
    private var countsPeekOpens: Bool {
        #if DEBUG
        return !filming && !checkHoldsPeek
        #else
        return true
        #endif
    }

    private static func peekStage(_ phase: PanelState.Phase) -> PeekModel.Stage {
        switch phase {
        case .gathering: .gathering
        case .dripping: .dripping
        case .peek: .open
        case .retracting: .retracting
        case .idle, .dealing, .spread, .focus, .collecting: .rest
        }
    }
}
