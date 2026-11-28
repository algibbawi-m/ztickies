import AppKit
import SwiftUI
import ZtickiesCore

@MainActor
final class SpreadWindowController: NSObject, NSWindowDelegate {
    private(set) var panel: OverlayPanel?
    private var host: NSHostingView<SpreadView>?
    private weak var field: NSTextField?
    private var model: SpreadModel?
    private var blur: NSVisualEffectView?
    private var tutorialBackdrop: BoardBackdropAppearance?
    var tutorialColourPickerHasKeyboard: (() -> Bool)?
    private var transition: UInt64 = 0
    private var isClosing = false
    /// The opening or collect for this transition number has finished.
    var onFinished: ((UInt64) -> Void)?
    /// Backdrop click or losing the keyboard: the spread should collect.
    var onRequestCollect: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFocus: (() -> Void)?
    var onLeaveFocus: (() -> Void)?
    /// The gear in the shoe, or Cmd-comma.
    var onSettings: (() -> Void)?
    /// A sticky is to be exported: the app asks where to, once the spread is out of the way.
    var onExport: ((UUID, ExportFormat) -> Void)?
    var onKeepOnScreen: ((Note, KeepOnScreenAnchor, NSScreen) -> Void)?
    var onPinnedToScreen: ((UUID) -> Void)?
    var onPutAwayFromScreen: ((UUID) -> Void)?
    /// The tutorial listens (visual pass block 7): a sticky was marked Done here, and a tag filter was chosen.
    var onMarkedDone: (() -> Void)?
    var onTagFiltered: (() -> Void)?
    var onBoardCommand: ((BoardCommand) -> Void)?
    var boardNavigation: BoardNavigation?
    private var newNoteBoard: UUID { boardNavigation?.destination ?? NoteBoard.mainID }
    var notesOut: Set<String> = [] {
        didSet { model?.notesOut = notesOut }
    }
    /// A click, key or scroll in the board while a dictation is still listening: the dictation is to be cancelled
    /// (plan R8). The dictation controller answers with `dictationCancelled()` once the flow has cancelled.
    var onDictationCancel: (() -> Void)?
    /// The board is closing while a dictation runs (plan R15): every word shown is to be saved to its target now.
    /// Called before the editor is flushed and Focus ends; the session's display and toast are already skipped.
    var onClosing: (() -> Void)?
    private var sharePicker: NSSharingServicePicker?
    /// The Remind Me bar's title field (visual pass block 2: Reminders), while the bar shows.
    private weak var reminderField: NSTextField?
    private var addingReminder = false
    private var reminderUndoHasDate = false
    private var reminderTimer: Task<Void, Never>?
    private lazy var reminderWriter: any ReminderWriting = EventKitReminderWriter()
    var drafts: NoteDrafts?
    private var documents: [UUID: EditorDocument] = [:]
    /// False while the Debug motion deck shows fake cards: there is nothing to edit or act on.
    var isEditable = true
    #if DEBUG
    /// The motion film draws the spread invisibly. It must not take the owner's typing while it films,
    /// and must not collect when he clicks in another app.
    var isFilming = false
    #endif
    private var toastSerial = 0
    /// What Cmd-Z in the spread puts back, newest last. Emptied when the spread closes.
    private enum UndoStep {
        case boardMove(UUID, board: UUID?, rank: String)
        case doneChange(UUID, NoteDetails)
        /// A drag: each sticky it changed, with the rank and lean to give back (one for a move or a
        /// new lean, two for a trade of places).
        case place([(id: UUID, rank: String, lean: NoteLean)])
        case exactPosition(id: UUID, board: UUID, previous: BoardPosition?)
        /// A dictation's words onto the end of a sticky: its stored bytes from before and after (plan R11).
        case added(UUID, before: Data, after: Data)
        /// A dictation made this sticky: Undo moves it to Done.
        case created(UUID)
        /// The editor's own Undo applies only while this dictation is still its latest edit (plan R16).
        case caret(UUID, edit: UUID)

        /// The step for this toast's sticky, while its toast shows.
        func isDictation(of id: UUID) -> Bool {
            switch self {
            case .added(let note, _, _), .created(let note), .caret(let note, _): note == id
            case .place, .exactPosition, .boardMove, .doneChange: false
            }
        }
    }
    private var undoSteps: [UndoStep] = []

    /// What a dictation saved on the board, for its toast and for Cmd-Z (plan R11).
    enum BoardSave: Equatable {
        /// Words onto the end of this sticky, with its stored bytes from before and after (`NoteAddition.apply`).
        case added(UUID, before: Data, after: Data)
        /// A new sticky.
        case created(UUID)
        /// Words in at the caret of this sticky in Focus, and the edit the editor can undo (plan R16, R18).
        case caret(UUID, edit: UUID)
    }
    /// What the shoe is asked to find. Both start empty each time the spread opens.
    private var search = SearchIndex()
    private var query = ""
    private var tag: String?
    /// The automatic keyboard focus on opening still leaves dictation following the pointer.
    private var searchChosenForDictation = false

    private(set) var isShowing = false
    /// The New Board name bar (visual pass block 1: making and editing boards): its answer, from the ask until the
    /// bar is accepted or cancelled. While it is set the bar owns the keyboard.
    private var boardNameAnswer: ((String?) -> Void)?
    /// The bar was asked for while the cards were dealt: it opens when they have landed, as the search field
    /// takes the keyboard then (see `keyboardWaits`).
    private var boardNameWaits = false
    private weak var boardNameField: NSTextField?

    #if DEBUG
    /// The isolated spread check compares this model with its own window's native viewport.
    var checkModel: SpreadModel? { model }
    var checkEditor: EditorTextView? { model?.focus?.document.textView }
    var checkField: NSTextField? { field }
    /// The Remind Me bar's form, with the title as its field holds it now.
    var checkReminderForm: ReminderForm? {
        guard let form = model?.reminder else { return nil }
        if let reminderField { form.title = reminderField.stringValue }
        return form
    }
    var checkReminderShare: (() -> Void)?
    private var hasCheckReminderWriter = false

    func checkUseReminderWriter(_ writer: any ReminderWriting) {
        reminderWriter = writer
        hasCheckReminderWriter = true
    }

    func checkAddReminder(to id: UUID) {
        guard let note = drafts?.note(id) else { return }
        addReminder(to: id, notes: note.plainText)
    }
    func checkCloseReminder() { cancelReminder() }
    #endif

    /// `opening`: what the peek asked for. A mini's sticky, or a new one, goes straight into Focus
    /// while the others are dealt (DESIGN.md 6, Clicks).
    func show(on screen: NSScreen, cards: [SpreadCard], source: SpreadModel.Source, transition: UInt64,
              opening: SpreadOpening? = nil) {
        let window = window(for: screen)
        // Opening on another screen fast-closes the first (DESIGN.md 3.3): its window fades while this one
        // opens. The fade never holds this opening back; what was typed is saved by `hide` as on any close.
        let leaving = isShowing && panel !== window.panel ? windows.values.first { $0.panel === panel } : nil
        hide(orderingOut: leaving == nil)
        if let leaving { fadeAway(leaving) }
        stopFade(window)
        self.transition = transition
        query = ""
        tag = nil
        searchChosenForDictation = false
        let reduced = Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // The peek's +: the new sticky is made first, so it is dealt with the others and not pushed in after.
        var dealt = cards
        var focusID: String?
        var newID: UUID?
        reminderWhenFocused = nil
        switch opening {
        case .card(let id): focusID = id
        case .reminder(let id):
            focusID = id.uuidString
            reminderWhenFocused = id
        case .new:
            if isEditable, let drafts, let note = try? drafts.newNote(color: Preferences.newColor, board: newNoteBoard) {
                dealt = currentCards()
                focusID = note.id.uuidString
                newID = note.id
            }
        case nil: break
        }
        let model = SpreadModel(screenSize: frame(of: screen).size, topInset: ScreenResolver.topInset(of: screen),
                                hasNotch: screen.safeAreaInsets.top > 0, cards: dealt, shelfCards: cards,
                                source: source, reduced: reduced,
                                beadShown: Preferences.showsBead(hasNotch: screen.safeAreaInsets.top > 0))
        self.model = model
        model.notesOut = notesOut
        model.backdropPreview = tutorialBackdrop
        use(window)
        let (panel, host, blur) = (window.panel, window.host, window.blur)
        blur.alphaValue = 0
        blur.isHidden = Theme.backdropBlurOpacity(model.backdropAppearance) == 0
            || !Surface.usesGlass(reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        host.rootView = SpreadView(model: model, scale: screen.backingScaleFactor,
                                   fieldCreated: { [weak self] in self?.adopt($0) },
                                   close: { [weak self] in self?.onRequestCollect?() },
                                   focusCard: { [weak self] in self?.focusCard($0, clickFraction: $1) },
                                   leaveFocus: { [weak self] in _ = self?.leaveFocus() },
                                   editorReady: { [weak self] text in
                                       guard let self, let focus = self.model?.focus, !focus.returning,
                                             focus.document.textView === text else { return }
                                       self.panel?.makeFirstResponder(text)
                                       focus.editorDidPrepare()
                                   },
                                   act: { [weak self] in self?.perform($0, on: $1) },
                                   newCard: { [weak self] in self?.newCard() },
                                   undoToast: { [weak self] in _ = self?.undoToast() },
                                   searchChanged: { [weak self] text in
                                       self?.searchChosenForDictation = true
                                       self?.find(.query(text))
                                   },
                                   clearSearch: { [weak self] in self?.clearSearch() },
                                   find: { [weak self] in self?.find($0) },
                                   openSettings: { [weak self] in self?.onSettings?() },
                                   boardCommand: { [weak self] in self?.onBoardCommand?($0) },
                                   boardNameCreated: { [weak self] in self?.adoptBoardName($0) },
                                   acceptBoardName: { [weak self] in self?.acceptBoardName() },
                                   cancelBoardName: { [weak self] in self?.cancelBoardName() },
                                   reminderTitleCreated: { [weak self] in self?.adoptReminderTitle($0) },
                                   addReminder: { [weak self] in self?.acceptReminder() },
                                   cancelReminder: { [weak self] in self?.cancelReminder() },
                                   cancelDeleteDone: { [weak self] in self?.cancelDeleteDone() },
                                   confirmDeleteDone: { [weak self] in self?.confirmDeleteDone() })
        model.onRefusedDrag = { [weak self, weak model] in
            guard let self, let model else { return }
            if model.showsDone || model.cards.contains(where: \.isDone) { return }
            if model.arrangement.isDateView {
                showMessage("Sorted by date. Choose My Order to rearrange.")
            } else {
                showMessage("Choose one board to rearrange its stickies.")
            }
        }
        syncFinding(model)
        model.onDrop = { [weak self] in self?.dropped($0, $1, lean: $2) }
        model.onTearOff = { [weak self] in self?.perform(.keepOnScreen, on: $0, releasedAt: $1) }
        model.onBackdrop = { [weak self] shown, seconds in self?.fadeBlur(shown, seconds) }
        model.onFinished = { [weak self] in
            guard let self else { return }
            // The cards have landed: the tooltip tracker may now hear that the pointer is here, and the search
            // field takes the keyboard.
            if self.model?.collecting == true {
                self.panel?.dropPointerHints()
            } else {
                self.panel?.releasePointerHints()
                self.endKeyboardWait()
            }
            onFinished?(self.transition)
        }
        isShowing = true
        scheduleReminderRefresh(for: dealt)
        // Nothing holds the keyboard while the cards are dealt (see `keyboardWaits`); the last opening's
        // search field must not take it back the moment the window becomes key.
        keyboardWaits = true
        panel.makeFirstResponder(nil)
        panel.holdPointerHints()
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false // The spread owns clicks across its whole screen.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        #if DEBUG
        if !isFilming { panel.makeKey() }
        #else
        panel.makeKey()
        #endif
        // Start the motion on the next turn of the run loop, after the first frame shows the starting state.
        // The window is reused, so the view's own appearance cannot be the trigger.
        DispatchQueue.main.async { [weak self, weak model] in
            guard let self, let model, self.model === model else { return }
            model.open()
            guard let focusID else { return }
            if isEditable { focusRequested(focusID, isNew: newID != nil, duringDeal: true) }
            // A new sticky that could not be opened must not stay behind, empty.
            if let newID, model.focus == nil { try? drafts?.discard(newID) }
        }
        if let field { adopt(field) }
    }

    /// True while the cards are dealt: the search field waits for the keyboard. Taking the keyboard starts the
    /// system's text services (the input method and the suggestion list), and those wait on other processes:
    /// measured at the final review at 13 to 75 ms in the middle of a deal. The field takes the keyboard when
    /// the cards have landed, or at the first key or click, whichever comes first, so typing still filters
    /// at once (DESIGN.md 7.2).
    private var keyboardWaits = false

    private func endKeyboardWait() {
        guard keyboardWaits else { return }
        keyboardWaits = false
        if boardNameWaits { showBoardName() }
        if let field { adopt(field) }
    }

    /// The shoe's search field, as SwiftUI reports it. It holds the keyboard whenever no sticky is open,
    /// so that typing filters without a click (DESIGN.md 7.2).
    private func adopt(_ field: NSTextField) {
        let isNew = self.field !== field
        self.field = field
        guard isShowing, let panel, field.window === panel else { return }
        // A reused field still shows the last opening's search.
        if isNew, field.stringValue != query { field.stringValue = query }
        // While the New Board name bar is asked for, the keyboard is the bar's.
        guard model?.focus == nil, field.currentEditor() == nil, !keyboardWaits, boardNameAnswer == nil,
              model?.reminder == nil else { return }
        #if DEBUG
        if isFilming { return }
        #endif
        panel.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.allowsUndo = true
            editor.writingToolsBehavior = .none
        }
    }

    func allowsFieldDictation(in control: NSTextField) -> Bool {
        field !== control || searchChosenForDictation
    }

    /// Draws the open spread once, invisibly, so the first real opening does not pay the first-draw cost
    /// of the cards, glass and blur (M3 measured a 184 ms pause on the first deal without this).
    /// Each screen has its own window, so each screen is drawn once ahead of time.
    func prewarm(on screen: NSScreen, cards: [SpreadCard]) {
        guard !isShowing else { return }
        let model = SpreadModel(screenSize: frame(of: screen).size, topInset: ScreenResolver.topInset(of: screen),
                                hasNotch: screen.safeAreaInsets.top > 0, cards: cards,
                                source: .shortcut, reduced: true)
        model.showSettled()
        let window = window(for: screen)
        // A window still fading from the screen the spread left was drawn already; the fade finishes as it is.
        guard !window.isFading else { return }
        // The window the checks and the film look at is the last one shown; at launch, the main screen's.
        if panel == nil { use(window) }
        let panel = window.panel
        window.host.rootView = SpreadView(model: model, scale: screen.backingScaleFactor, fieldCreated: { _ in }, close: {})
        window.blur.alphaValue = Theme.backdropBlurOpacity()
        panel.alphaValue = 0 // Invisible: nothing may flash on screen.
        panel.ignoresMouseEvents = true // The invisible window must never take a click.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .seconds(Motion.spreadPrewarm))
            // The spread may have opened in this very window meanwhile; then it stays.
            guard let self, let panel, !(isShowing && panel === self.panel) else { return }
            panel.orderOut(nil)
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false // The spread owns clicks across its whole screen.
        }
    }

    /// One spread window and what it draws with.
    private final class ScreenWindow {
        let panel: OverlayPanel
        let host: NSHostingView<SpreadView>
        let blur: NSVisualEffectView
        /// Counts this window's fades; a fade that ends after a newer one began, or after the window was
        /// shown again, leaves the window alone.
        var fade = 0
        var isFading = false
        init(panel: OverlayPanel, host: NSHostingView<SpreadView>, blur: NSVisualEffectView) {
            self.panel = panel
            self.host = host
            self.blur = blur
        }
    }

    /// A screen's frame, as a dictionary key.
    private struct FrameKey: Hashable {
        let x, y, width, height: CGFloat
        init(_ frame: CGRect) { (x, y, width, height) = (frame.minX, frame.minY, frame.width, frame.height) }
    }

    /// One spread window per screen frame, kept between openings so an opening does not rebuild it (measured
    /// in M3), and so moving to another screen and back does not rebuild either. At most one per connected
    /// screen: a window whose frame no screen has any more is released when the next one is built.
    private var windows: [FrameKey: ScreenWindow] = [:]

    /// Makes this the window that `panel`, `host` and `blur` name: the one the spread shows in.
    private func use(_ window: ScreenWindow) {
        panel = window.panel
        host = window.host
        blur = window.blur
    }

    /// The frame a screen's spread window covers.
    private func frame(of screen: NSScreen) -> CGRect {
        #if DEBUG
        if let checkFrame { return checkFrame }
        #endif
        return screen.frame
    }

    #if DEBUG
    /// The screen-switch check stands two parts of the one screen in for two screens: each frame gets its own
    /// window, as a second monitor would. Nil in normal use.
    var checkFrame: CGRect?
    #endif

    private func window(for screen: NSScreen) -> ScreenWindow {
        let frame = frame(of: screen)
        let key = FrameKey(frame)
        if let window = windows[key] { return window }
        #if DEBUG
        if checkFrame == nil { forgetWindows(keeping: NSScreen.screens) }
        #else
        forgetWindows(keeping: NSScreen.screens)
        #endif
        let panel = OverlayPanel(frame: frame, acceptsKeyboard: true)
        panel.title = "Ztickies Spread"
        panel.ignoresMouseEvents = false // The spread owns clicks across its whole screen.
        panel.delegate = self
        panel.onEscape = { [weak self] in
            guard let self else { return }
            // Escape first belongs to the New Board name bar: it cancels the bar, and the spread stays open.
            if boardNameAnswer != nil {
                if let editor = boardNameField?.currentEditor() as? NSTextView, editor.hasMarkedText() {
                    editor.cancelOperation(nil)
                } else { cancelBoardName() }
                return
            }
            // Then to the Remind Me bar: it cancels the bar only. While the add is in flight it waits.
            if model?.reminder != nil {
                if let editor = reminderField?.currentEditor() as? NSTextView, editor.hasMarkedText() {
                    editor.cancelOperation(nil)
                } else { cancelReminder() }
                return
            }
            // Then to the Delete now confirmation: it cancels the question only, and the pile stays open.
            if model?.deleteDone != nil { cancelDeleteDone(); return }
            // Escape while carrying a card puts everything back (SPATIAL.md 4.1).
            if model?.drag != nil { model?.cancelDrag(); return }
            // Escape with a search typed clears the search first; the next Escape closes the spread.
            if model?.focus == nil, !query.isEmpty { clearSearch(); return }
            if model?.focus == nil, model?.showsDone == true { find(.showActive); return }
            // Escape first belongs to marked text or the native find bar, then to Focus.
            if let editor = model?.focus?.document.textView,
               editor.hasMarkedText() || editor.enclosingScrollView?.isFindBarVisible == true {
                editor.cancelOperation(nil)
            } else { onEscape?() }
        }
        // Any click or key first finishes the running animation; the event then continues as normal.
        panel.onInput = { [weak self] event in
            guard let self else { return }
            model?.tearOffModifier = event.modifierFlags.contains(.option)
            model?.finishNow()
            // Escape while a sticky opens turns it back from where it is (`FocusModel.returnToSlot`).
            if let focus = model?.focus,
               !(focus.isOpening && event.type == .keyDown && event.keyCode == 53) {
                focus.finishNow()
            }
            // A key pressed while the cards were still in the air must reach the search field.
            endKeyboardWait()
            if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
                searchChosenForDictation = event.type == .leftMouseDown && model?.focus == nil
                    && field.map { $0.convert($0.bounds, to: nil).contains(event.locationInWindow) } == true
            }
        }
        panel.onNew = { [weak self] in
            // Cmd-N while the New Board name bar is asked for: the bar keeps the keyboard, and no sticky opens.
            // The Remind Me bar keeps it too.
            guard let self, boardNameAnswer == nil, model?.reminder == nil, model?.deleteDone == nil else { return }
            newCard()
        }
        // A press outside the New Board name bar cancels the bar and goes no further: it does not also close the
        // spread or open a card.
        // The Remind Me bar does the same (visual pass block 2). While its add is in flight a press does nothing.
        panel.onPressAway = { [weak self] event in
            guard let self, let model, let panel = event.window else { return false }
            let point = CGPoint(x: event.locationInWindow.x, y: panel.frame.height - event.locationInWindow.y)
            if let form = model.reminder {
                if model.reminderFrame.contains(point) { return false }
                if !form.adding { cancelReminder() }
                return true
            }
            // The Delete now confirmation too (visual pass block 4): a press away is a Cancel, and goes no further.
            if model.deleteDone != nil {
                if model.deleteDoneFrame.contains(point) { return false }
                cancelDeleteDone()
                return true
            }
            guard boardNameAnswer != nil, model.boardName != nil else { return false }
            if model.boardNameFrame.contains(point) { return false }
            cancelBoardName()
            return true
        }
        // Command alone held: the board bubbles show the numbers Command-1…9 and Command-0 pick them with.
        panel.onFlags = { [weak self] event in
            self?.model?.tearOffModifier = event.modifierFlags.contains(.option)
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            if self?.model?.commandHeld != held { self?.model?.commandHeld = held }
        }
        panel.onSettings = { [weak self] in self?.onSettings?() }
        panel.onUndo = { [weak self] in
            // The name bar's field, and the Remind Me bar's, undo their own typing; nothing on the board is undone
            // behind them.
            guard let self, boardNameAnswer == nil, model?.reminder == nil, model?.deleteDone == nil else { return false }
            if searchChosenForDictation, let undo = field?.currentEditor()?.undoManager, undo.canUndo {
                undo.undo()
                return true
            }
            return undo()
        }
        panel.onKey = { [weak self] in self?.handleKey($0) ?? false }
        panel.onSessionInput = { [weak self] in self?.sessionInput($0) ?? false }

        let container = NSView(frame: CGRect(origin: .zero, size: frame.size))
        // The blur frosts what is behind the window. No public API animates a blur radius, so its alpha fades.
        let blur = NSVisualEffectView(frame: container.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = Theme.backdropMaterial
        blur.blendingMode = .behindWindow
        blur.state = .active
        container.addSubview(blur)
        let placeholder = SpreadModel(screenSize: frame.size, topInset: 0, hasNotch: false, cards: [],
                                      source: .shortcut, reduced: true)
        let host = NSHostingView(rootView: SpreadView(model: placeholder, scale: screen.backingScaleFactor,
                                                      fieldCreated: { _ in }, close: {}))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        let window = ScreenWindow(panel: panel, host: host, blur: blur)
        windows[key] = window
        return window
    }

    /// Releases the windows of screens that are gone or have a new frame. The window the spread shows in stays.
    func forgetWindows(keeping screens: [NSScreen]) {
        let kept = Set(screens.map { FrameKey($0.frame) })
        for (key, window) in windows where !kept.contains(key) && !(isShowing && window.panel === panel) {
            window.panel.close()
            windows[key] = nil
            if window.panel === panel { panel = nil; host = nil; blur = nil }
        }
    }

    /// The window of the screen the spread left fades out, then is ordered out and kept for its next opening.
    /// It takes no click while it fades; the keyboard is already in the new screen's window.
    private func fadeAway(_ window: ScreenWindow) {
        window.fade += 1
        window.isFading = true
        let fade = window.fade
        window.panel.ignoresMouseEvents = true // A window on its way out must not catch a click meant for what is behind it.
        // Stepped by hand: the window's own animator ended this fade after about 40 ms with no opacity in
        // between (measured by the screen-switch check), and a stepped fade can be stopped at once.
        let seconds = Motion.seconds(Motion.values.screenSwitchFade)
        let start = ProcessInfo.processInfo.systemUptime
        Task { @MainActor [weak self, weak window] in
            while true {
                try? await Task.sleep(for: .seconds(Motion.windowFadeTick))
                guard let self, let window, window.fade == fade else { return }
                let progress = seconds > 0 ? min(1, (ProcessInfo.processInfo.systemUptime - start) / seconds) : 1
                guard progress < 1 else { endFade(window); return }
                window.panel.alphaValue = 1 - progress * progress // ease-in, as the collect's fades
            }
        }
    }

    /// A fade that is running stops: the window is about to show again.
    private func stopFade(_ window: ScreenWindow) {
        guard window.isFading else { return }
        window.fade += 1
        window.isFading = false
        window.panel.alphaValue = 1
    }

    private func endFade(_ window: ScreenWindow) {
        window.isFading = false
        window.panel.orderOut(nil)
        window.panel.alphaValue = 1
        window.panel.ignoresMouseEvents = false // The spread owns clicks across its whole screen.
    }

    #if DEBUG
    /// Every spread window that is on screen and not fully transparent, for the screen-switch check.
    var checkVisibleWindows: [NSWindow] {
        windows.values.map(\.panel).filter { $0.isVisible && $0.alphaValue > 0 }
    }
    #endif

    /// Every spread window follows "Open over full-screen apps".
    func followSettings() { windows.values.forEach { $0.panel.followSettings() } }

    func previewTutorialBackdrop(_ appearance: BoardBackdropAppearance?) {
        guard tutorialBackdrop != appearance else { return }
        tutorialBackdrop = appearance
        guard isShowing, let model, let blur else { return }
        model.backdropPreview = appearance
        let opacity = Theme.backdropBlurOpacity(model.backdropAppearance)
        blur.isHidden = opacity == 0
            || !Surface.usesGlass(reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        if model.backdropShown { blur.alphaValue = opacity }
    }

    func restoreKeyboardAfterTutorialPicker() {
        guard isShowing, model?.collecting == false, NSApp.keyWindow == nil else { return }
        panel?.makeKey()
    }

    /// The Sticky colours setting changed: an open spread shows the new papers at once, each card
    /// cross-dissolving as it does for a colour change. Nothing is written to any note.
    func followColours() {
        guard let drafts else { return }
        for (id, document) in documents {
            if let note = drafts.note(id) { document.colorIndex = Preferences.shownIndex(of: note) }
        }
        if isShowing { refreshCards() }
    }

    /// Deal again from wherever the cards are (the shortcut was pressed during a collect).
    func reopen(transition: UInt64) {
        self.transition = transition
        model?.open()
    }

    /// The water at the edge when a collect has played to its end (see `SpreadModel.waterAtEdge`).
    var waterAtEdge: Liquid? { model?.waterAtEdge }

    func collect(transition: UInt64) {
        self.transition = transition
        finishBoardName(nil, restoringKeyboard: false)
        endReminderBar(bell: nil, animated: false, restoringKeyboard: false)
        cancelDeleteDone()
        closeDictation()
        _ = flushEditor()
        endFocusForClose()
        if model?.toast?.kind == .reminder { forgetToastUndo(model?.toast) }
        model?.toast = nil
        model?.collect()
    }

    // MARK: Card actions (M7)

    /// The stickies the spread shows now: in My order or the date view, less what a search or a tag hides.
    private func currentCards() -> [SpreadCard] {
        guard let drafts else { return [] }
        if model?.showsDone == true, let boardNavigation {
            return boardNavigation.cards(boardNavigation.store.doneNotes(on: boardNavigation.selection), searching: false)
        }
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        var notes = boardNavigation?.ordered(drafts, searching: searching) ?? Preferences.arranged(drafts)
        if searching {
            search.sync(notes.map { ($0.id, $0.plainText) })
            if let found = search.matches(query) { notes = notes.filter { found.contains($0.id) } }
        }
        if let tag { notes = notes.filter { TagParser.has(tag, in: $0.plainText) } }
        return boardNavigation?.cards(notes, searching: searching, showPositions: tag == nil) ?? notes.map { SpreadCard(note: $0) }
    }

    /// Tells the shoe's menus what is in use, and switches dragging off in a date view (SPATIAL.md 4.2).
    private func syncFinding(_ model: SpreadModel) {
        let arrangement = isEditable ? boardNavigation?.arrangement ?? Preferences.arrangement : .myOrder
        let board = isEditable ? boardNavigation?.menu : nil
        let tags = isEditable && !model.showsDone ? drafts?.tags(on: board?.selected) ?? [] : []
        model.boardMenu = board
        model.doneCount = isEditable ? boardNavigation?.store.doneNotes(on: board?.selected).count ?? 0 : 0
        // A tag that no sticky carries any more cannot stay chosen.
        if let tag, !tags.contains(where: { $0.key == tag }) { self.tag = nil }
        model.arrangement = arrangement
        model.tags = tags
        model.tag = tag
        model.filtered = tag != nil || !query.trimmingCharacters(in: .whitespaces).isEmpty
        model.searchTyped = !query.isEmpty
        model.colourPicking = Preferences.colourPicking
        syncRearranging(model, cards: model.cards)
    }

    private func syncRearranging(_ model: SpreadModel, cards: [SpreadCard]) {
        let oneBoard = if let choice = model.boardMenu {
            choice.selected != nil && cards.allSatisfy { $0.boardID == choice.selected }
        } else { true }
        model.canRearrange = isEditable && !model.showsDone && !model.arrangement.isDateView && oneBoard
            && !cards.contains(where: \.isDone)
        model.freePlacementBoard = model.canRearrange && !model.filtered ? model.boardMenu?.selected : nil
        #if DEBUG
        if DragCheck.usesLegacyGrid || isFilming { model.freePlacementBoard = nil }
        #endif
    }

    /// Shows the notes as they are now. A new sticky takes an empty slot on the open board.
    /// `doneHold`: a card was just marked Done, and the others' move waits this long (design seconds) for it to lift
    /// off (`SpreadModel.replaceCardsAfterDone`). The list itself changes now either way.
    private func refreshCards(_ spring: KeyPath<MotionValues, SpringToken> = \.settle, doneHold: Double? = nil,
                              addingSticky: Bool = false) {
        guard isEditable, let model else { return }
        syncFinding(model)
        let cards = currentCards()
        syncRearranging(model, cards: cards)
        if let doneHold {
            model.replaceCardsAfterDone(cards, hold: doneHold)
        } else {
            withAnimation(model.reduced ? nil : Motion.spring(Motion.values[keyPath: spring])) {
                model.replaceCards(cards, addingSticky: addingSticky)
            }
        }
        scheduleReminderRefresh(for: cards)
        if let focus = model.focus, let index = model.cards.firstIndex(where: { $0.id == focus.card.id }) {
            focus.card = model.cards[index]
            focus.sourceFrame = slotFrame(index, in: model)
        }
    }

    func doneNotesExpired(_ ids: [UUID]) {
        for id in ids { forgetDocument(id) }
        if isShowing { refreshCards() }
    }

    // MARK: New Board's name bar (visual pass block 1: making and editing boards)

    /// New Board with the spread showing: the name bar opens under the shoe, and the spread stays open. False: the
    /// spread is not showing, and the caller asks another way. Asked again while the bar is open, the keyboard goes
    /// back to the bar. `answer` gets the name, or nil for a cancel (Escape, a click outside, the spread closing).
    func askBoardName(_ answer: @escaping (String?) -> Void) -> Bool {
        guard isShowing, let model, !model.collecting else { return false }
        if boardNameAnswer != nil {
            if let boardNameField { focusBoardName(boardNameField) }
            return true
        }
        boardNameAnswer = answer
        if keyboardWaits { boardNameWaits = true } else { showBoardName() }
        return true
    }

    private func showBoardName() {
        boardNameWaits = false
        guard boardNameAnswer != nil, let model else { return }
        model.boardName = BoardNameDraft()
    }

    /// The bar's field, as SwiftUI reports it. It takes the keyboard, its whole text chosen, once it is in the window.
    private func adoptBoardName(_ field: NSTextField) {
        guard boardNameAnswer != nil, model?.boardName != nil else { return }
        boardNameField = field
        guard let panel else { return }
        guard field.window === panel else {
            // SwiftUI reports the field before it joins the window.
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, boardNameField === field else { return }
                adoptBoardName(field)
            }
            return
        }
        focusBoardName(field)
    }

    private func focusBoardName(_ field: NSTextField) {
        guard let panel, field.window === panel, field.currentEditor() == nil else { return }
        #if DEBUG
        if isFilming { return }
        #endif
        panel.makeFirstResponder(field)
        field.selectText(nil)
        if let editor = field.currentEditor() as? NSTextView {
            editor.allowsUndo = true
            editor.writingToolsBehavior = .none
        }
    }

    /// Return, or the bar's round button. A blank name is "Untitled board", as before.
    private func acceptBoardName() {
        guard boardNameAnswer != nil, let draft = model?.boardName else { return }
        let name = (boardNameField?.stringValue ?? draft.text).trimmingCharacters(in: .whitespacesAndNewlines)
        finishBoardName(name.isEmpty ? BoardNameDraft.untitled : name)
    }

    private func cancelBoardName() { finishBoardName(nil) }

    /// The bar goes, and the search field takes the keyboard back as after any other interruption; then the
    /// answer is given. `restoringKeyboard`: false when the spread itself is closing.
    private func finishBoardName(_ name: String?, restoringKeyboard: Bool = true) {
        guard let answer = boardNameAnswer else { return }
        boardNameAnswer = nil
        boardNameWaits = false
        boardNameField = nil
        model?.boardName = nil
        if restoringKeyboard, let field { adopt(field) }
        answer(name)
    }

    #if DEBUG
    var checkBoardNameShowing: Bool { model?.boardName != nil && boardNameAnswer != nil }
    var checkBoardNameHasKeyboard: Bool {
        guard let boardNameField, let editor = boardNameField.currentEditor() else { return false }
        return panel?.firstResponder === editor
    }
    var checkSearchHasKeyboard: Bool {
        guard let field, let editor = field.currentEditor() else { return false }
        return panel?.firstResponder === editor
    }
    /// Types into the bar's field as a person would: the field's text, then its change.
    func checkTypeBoardName(_ text: String) {
        guard let boardNameField else { return }
        if let editor = boardNameField.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
        } else {
            boardNameField.stringValue = text
            model?.boardName?.text = text
        }
    }
    func checkAcceptBoardName() { acceptBoardName() }
    #endif

    func prepareBoardSwitch() -> Bool {
        guard isShowing, let model else { return true }
        guard !model.collecting else { return false }
        waitingFocus = nil
        model.cancelDrag()
        cancelDeleteDone()
        endReminderBar(bell: nil, animated: false, restoringKeyboard: false)
        finishNow()
        return closeFocusNow()
    }

    func boardsChanged() {
        guard isShowing, let model, !model.collecting else { return }
        let switched = model.boardMenu?.selected != boardNavigation?.selection
        if switched {
            cancelDeleteDone()
            tag = nil
            query = ""
            searchChosenForDictation = false
            field?.stringValue = ""
            if let field { adopt(field) }
            model.selectedID = nil
            model.scrollPosition.scrollTo(y: 0)
        }
        // Another board, opened while the spread is at rest: its cards are gathered and dealt (visual pass
        // block 1). Any other change, or one that comes mid-motion, moves the cards as before.
        if switched, isEditable, !model.isAnimating, model.dealt, model.focus == nil, model.drag == nil {
            syncFinding(model)
            let cards = currentCards()
            syncRearranging(model, cards: cards)
            model.switchBoard(to: cards)
            scheduleReminderRefresh(for: cards)
        } else {
            refreshCards()
        }
    }

    /// A card's place on screen, in the spread window's top-left coordinates.
    private func slotFrame(_ index: Int, in model: SpreadModel) -> CGRect {
        let slot = model.layout.slots[index]
        let center = model.cards[index].lean.center(in: slot)
        return CGRect(x: center.x - slot.width / 2, y: center.y - slot.height / 2 - model.scrollOffset,
                      width: slot.width, height: slot.height)
    }

    /// The sticky open in Focus, and whether it was made just now.
    var focusInfo: (id: UUID, isNew: Bool)? { model?.focus.map { ($0.document.id, $0.isNew) } }

    /// Marks a sticky Done while the spread is away: no toast, no motion. The tutorial's practice sticky.
    func markDoneQuietly(_ id: UUID) throws {
        guard !isShowing, let drafts, drafts.note(id) != nil else { return }
        try drafts.markDone(id)
        documents[id] = nil
    }

    /// + or Cmd-N: a new card comes out of the shoe straight into Focus (DESIGN.md 7.5, 9).
    func newCard() {
        guard isShowing, isEditable, let model, let drafts else { return }
        model.finishNow()
        // Finishing a collect closes the spread: there is nothing left to act on.
        guard self.model === model, closeFocusNow() else { return }
        do {
            // A new sticky is empty, so a search or a tag would hide it at once: both are put away first.
            model.showsDone = false
            tag = nil
            if !query.isEmpty { query = ""; field?.stringValue = "" }
            let note = try drafts.newNote(color: Preferences.newColor, board: newNoteBoard)
            refreshCards(\.shift, addingSticky: true)
            guard let index = model.cards.firstIndex(where: { $0.id == note.id.uuidString }) else { return }
            focusCard(index, clickFraction: .zero, fromShoe: true)
        } catch { NSApp.presentError(error) }
    }

    /// A dictated sticky was saved while the spread is showing: it joins the grid as a new card does, but
    /// nothing else changes. Focus stays open with the keyboard, and a search or a tag stays chosen.
    func showArrived() {
        guard isShowing else { return }
        refreshCards(\.shift, addingSticky: true)
    }

    /// The paste shortcut while the spread is open: the sticky it made comes out of the shoe into Focus.
    func reveal(_ id: UUID, remind: Bool = false, addingSticky: Bool = false) {
        guard isShowing, isEditable, let model else { return }
        model.finishNow()
        guard self.model === model, closeFocusNow(addingSticky: addingSticky) else { return }
        // A search or a tag could hide the new sticky: both are put away first, as for a new one.
        model.showsDone = false
        tag = nil
        if !query.isEmpty { query = ""; field?.stringValue = "" }
        refreshCards(\.shift, addingSticky: addingSticky)
        reminderWhenFocused = remind ? id : nil
        focusRequested(id.uuidString)
    }

    /// An explicitly requested sticky can come out of the shoe even if its workspace is closed.
    private func focusRequested(_ id: String, isNew: Bool = false, duringDeal: Bool = false) {
        guard let model else { return }
        if let index = model.cards.firstIndex(where: { $0.id == id }) {
            focusCard(index, clickFraction: .zero, fromShoe: true, isNew: isNew, duringDeal: duringDeal, caretAtEnd: true)
        } else if !isNew, let id = UUID(uuidString: id), let note = drafts?.note(id) {
            focusCard(nil, clickFraction: .zero, fromShoe: true, isNew: false, duringDeal: duringDeal,
                      caretAtEnd: true, requested: SpreadCard(note: note))
        }
    }

    /// A floating panel may still own this one document until its released words finish saving.
    var canUseFloatingNote: ((UUID) -> Bool)?
    private var waitingFocus: (() -> Void)?
    private var reminderWhenFocused: UUID?
    func resumeWaitingFocus() {
        let resume = waitingFocus
        waitingFocus = nil
        resume?()
    }

    /// A floating sticky kept from this board has its paper at `frame` (global points): the board's picture of it goes
    /// there (visual pass block 5). The paper's tilt and words, as the floating sticky shows them.
    func keptPaperPlaced(_ note: UUID, frame: CGRect, tilt: Double, text: String) {
        guard let model, let panel else { return }
        let local = CGRect(x: frame.minX - panel.frame.minX, y: panel.frame.maxY - frame.maxY,
                           width: frame.width, height: frame.height)
        model.keptPaperPlaced(note.uuidString, frame: local, tilt: tilt, text: text,
                              visible: panel.frame.intersects(frame))
    }

    func perform(_ action: CardAction, on cardID: String, releasedAt: CGPoint? = nil) {
        guard isShowing, isEditable, let model, let drafts, let id = UUID(uuidString: cardID),
              drafts.note(id) != nil, canUseFloatingNote?(id) != false else { return }
        model.finishNow()
        guard self.model === model else { return }
        // A different card action cancels the pending confirmation.
        cancelDeleteDone()
        var movedCard: (card: SpreadCard, from: CGPoint, board: UUID)?
        // Marked Done or restored (visual pass block 4): the card's picture flies into the Done control, or into the
        // bubble of the board it goes back to. The foot's tick, when that is where Mark Done was clicked.
        var doneCard: (card: SpreadCard, from: CGPoint, marking: Bool, footer: FlyingFooter?)?
        do {
            switch action {
            case .togglePin:
                try drafts.updateDetails(id) { $0.pinned.toggle() }
                // Its old place was on the other side of the pinned line.
                undoSteps.removeAll { if case .place(let was) = $0 { was.contains { $0.id == id } } else { false } }
            case .pinToScreen, .keepOnScreen:
                let fromButton = if case .pinToScreen = action { true } else { false }
                guard !drafts.isUnsaved(id), let index = model.cards.firstIndex(where: { $0.id == cardID }),
                      let panel, let screen = panel.screen, let note = drafts.note(id),
                      note.details.doneAt == nil else { return }
                if fromButton, model.notesOut.contains(cardID) { return }
                let anchor: KeepOnScreenAnchor
                if let releasedAt {
                    anchor = .release(panel.convertPoint(toScreen: CGPoint(x: releasedAt.x,
                                                                           y: panel.frame.height - releasedAt.y)))
                } else {
                    let slot = slotFrame(index, in: model)
                    anchor = .card(panel.convertToScreen(CGRect(x: slot.minX, y: panel.frame.height - slot.maxY,
                                                               width: slot.width, height: slot.height)))
                }
                // The card's picture starts as the card is drawn now; the floating paper's place, reported while
                // it is placed (`keptPaperPlaced`), is where it goes (visual pass block 5).
                model.requestKeptPaper(index: index, showsPutAway: fromButton)
                onKeepOnScreen?(note, anchor, screen)
                model.keepRequest = nil
                if fromButton, model.placedKeep == cardID { onPinnedToScreen?(id) }
                return
            case .putAwayFromScreen:
                onPutAwayFromScreen?(id)
                return
            case .color(let color):
                try drafts.updateDetails(id) { $0.color = color }
                Preferences.lastColor = color
            case .moveToBoard(let board):
                guard !drafts.isUnsaved(id), let snapshot = drafts.note(id),
                      boardNavigation?.store.boardID(of: snapshot) != board else { return }
                if model.focus?.document.id == id, !closeFocusNow() { return }
                try drafts.moveToBoard(id, board: board)
                undoSteps.append(.boardMove(id, board: snapshot.details.board, rank: snapshot.details.rank))
                // Where the card is now, for its flight to the board's bubble once it has left (visual pass block 1).
                if let index = model.cards.firstIndex(where: { $0.id == cardID }) {
                    let slot = slotFrame(index, in: model)
                    movedCard = (model.cards[index], CGPoint(x: slot.midX, y: slot.midY), board)
                }
            case .duplicate:
                // A new sticky with no text yet has nothing to copy.
                guard !drafts.isUnsaved(id) else { return }
                try drafts.duplicate(id)
            case .export(let format):
                // An empty new sticky has nothing to export. What is being typed is written first.
                guard !drafts.isBlank(id), flushEditor() else { return }
                onExport?(id, format)
                return
            case .share:
                guard !drafts.isBlank(id), flushEditor() else { return }
                share(id)
                return
            case .remind(let anchor):
                guard !drafts.isBlank(id), flushEditor(), let note = drafts.note(id), note.details.doneAt == nil else { return }
                showReminder(for: note, at: anchor)
                return
            case .move(let later):
                guard model.focus == nil, let index = model.cards.firstIndex(where: { $0.id == cardID }) else { return }
                moveCard(index, later ? .right : .left, mirrored: false)
                return
            case .copy:
                guard let note = drafts.note(id) else { return }
                // The saved RTF carries the theme's ink; another app gets the text without it.
                let rtf = try OutgoingText.rtf(fromSaved: note.rtfData)
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setData(rtf, forType: .rtf)
                pasteboard.setString(note.plainText, forType: .string)
                return
            case .markDone, .restoreDone:
                if model.focus?.document.id == id, !closeFocusNow() { return }
                guard !drafts.isUnsaved(id), let details = drafts.note(id)?.details else { return }
                let marking: Bool
                if case .markDone = action { marking = true } else { marking = false }
                guard marking == (details.doneAt == nil) else { return }
                let tick = model.footerTick?.id == cardID ? model.footerTick?.footer : nil
                model.footerTick = nil
                if let index = model.cards.firstIndex(where: { $0.id == cardID }) {
                    let slot = slotFrame(index, in: model)
                    doneCard = (model.cards[index], CGPoint(x: slot.midX, y: slot.midY), marking, marking ? tick : nil)
                }
                if marking { try drafts.markDone(id) } else { try drafts.restoreDone(id) }
                if marking { onMarkedDone?() }
                forgetToastUndo(model.toast)
                undoSteps.append(.doneChange(id, details))
                showToast(marking ? .markedDone : .restoredDone, note: id)
            case .deleteDone:
                guard model.showsDone, drafts.note(id)?.details.doneAt != nil else { return }
                if model.focus?.document.id == id, !closeFocusNow() { return }
                askDeleteDone(id)
                return
            }
            if let document = documents[id], let note = drafts.note(id) {
                document.colorIndex = Preferences.shownIndex(of: note)
                document.pinned = note.details.pinned
            }
            // A card marked Done: the others close its gap as it lifts off to fly (visual pass, design review).
            if let doneCard, doneCard.marking {
                refreshCards(doneHold: model.doneHold(footer: doneCard.footer))
            } else if case .duplicate = action {
                refreshCards(addingSticky: true)
            } else {
                refreshCards()
            }
            // Only a card that left the board flies: under All boards it stays, with its new board's name.
            if let movedCard, !model.cards.contains(where: { $0.id == cardID }) {
                model.flyToBubble(movedCard.card, from: movedCard.from, board: movedCard.board)
            }
            // A done match in a search stays where it is, with its tick; only a card that left the board flies.
            if let doneCard, !model.cards.contains(where: { $0.id == cardID }) {
                if doneCard.marking {
                    model.flyToDone(doneCard.card, from: doneCard.from, footer: doneCard.footer)
                } else {
                    model.flyHome(doneCard.card, from: doneCard.from)
                }
            }
        } catch { NSApp.presentError(error) }
    }

    /// The Mac's share menu, opening from the sticky. Choosing a service takes the keyboard to its window,
    /// and the spread collects as it does for any other app.
    private func share(_ id: UUID) {
        guard let view = panel?.contentView, let anchor = actionAnchor(for: id, in: view) else { return }
        share(id, at: anchor, in: view)
    }

    func share(_ id: UUID, at anchor: CGRect, in view: NSView) {
        guard let note = drafts?.note(id), let text = try? NoteExporter.text(of: note) else { return }
        let picker = NSSharingServicePicker(items: [text])
        sharePicker = picker
        picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
    }

    private func actionAnchor(for id: UUID, in view: NSView, preferred: CGRect? = nil) -> CGRect? {
        guard let model else { return nil }
        // The sticky's place in the spread window, top-left origin: the open sticky, or its card.
        var frame = CGRect(x: model.screenSize.width / 2, y: model.screenSize.height / 2, width: 1, height: 1)
        if let preferred, !preferred.isEmpty {
            frame = preferred
        } else if let focus = model.focus, focus.document.id == id {
            frame = focus.frame
        } else if let index = model.cards.firstIndex(where: { $0.id == id.uuidString }) {
            frame = slotFrame(index, in: model)
        }
        return CGRect(x: frame.minX, y: view.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    // MARK: Remind Me… (visual pass block 2: Reminders)

    /// The Remind Me bar opens under the sticky: the card's own, or in Focus the format bar's place. Nothing is
    /// written, and no access is asked for, until Add. The format bar's anchor is not needed: the bar centres on
    /// the sticky.
    private func showReminder(for note: Note, at _: CGRect?) {
        guard !addingReminder, let model, !model.collecting else { return }
        model.finishNow()
        endReminderBar(bell: nil, animated: false, restoringKeyboard: false)
        let form = ReminderForm(note: note.id, cardID: note.id.uuidString, suggestion: ReminderSuggestion(text: note.plainText),
                                sticky: reminderSticky(note.id, in: model), showsPrivacy: !reminderWriter.hasAccess)
        model.showReminder(form)
    }

    /// The sticky the bar belongs to, in the window's top-left coordinates: the editor in Focus, else its card.
    private func reminderSticky(_ id: UUID, in model: SpreadModel) -> CGRect {
        if let focus = model.focus, focus.document.id == id { return focus.finalFrame }
        if let index = model.cards.firstIndex(where: { $0.id == id.uuidString }) { return slotFrame(index, in: model) }
        return CGRect(x: model.screenSize.width / 2, y: model.screenSize.height / 2, width: 1, height: 1)
    }

    /// Where the card's bell is drawn, beside the pin: the bar shrinks into it after Add.
    private func reminderBell(for form: ReminderForm) -> CGPoint {
        let pinned = model?.cards.first { $0.id == form.cardID }?.pinned == true && model?.focus == nil
        let half = Theme.pinGlyph / 2
        return CGPoint(x: form.sticky.maxX - Theme.pinInset - half - (pinned ? Theme.pinClearance : 0),
                       y: form.sticky.minY + Theme.pinInset + half)
    }

    /// The bar's title field, as SwiftUI reports it. It takes the keyboard, its whole text chosen, once it is in the
    /// window.
    private func adoptReminderTitle(_ field: NSTextField) {
        guard model?.reminder != nil, reminderField !== field else { return }
        guard let panel else { return }
        guard field.window === panel else {
            // SwiftUI reports the field before it joins the window.
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field else { return }
                adoptReminderTitle(field)
            }
            return
        }
        reminderField = field
        #if DEBUG
        if isFilming { return }
        #endif
        panel.makeFirstResponder(field)
        field.selectText(nil)
        if let editor = field.currentEditor() as? NSTextView {
            editor.allowsUndo = true
            editor.writingToolsBehavior = .none
        }
    }

    /// Return, or the bar's round button.
    private func acceptReminder() {
        guard let form = model?.reminder, let note = drafts?.note(form.noteID) else { return }
        addReminder(to: form.noteID, notes: note.plainText)
    }

    /// Escape, a click outside the bar, or the spread closing. Not while the add is in flight.
    private func cancelReminder() {
        guard model?.reminder?.adding == false else { return }
        endReminderBar(bell: nil, animated: true)
    }

    /// The bar goes: into the card's bell (`bell`), or with a plain fade. The keyboard goes back to the editor in
    /// Focus, else to the search field.
    private func endReminderBar(bell: CGPoint?, animated: Bool, restoringKeyboard: Bool = true) {
        guard let model, model.reminder != nil else { return }
        reminderField = nil
        model.endReminder(bell: bell, animated: animated)
        guard restoringKeyboard else { return }
        if let editor = model.focus?.document.textView {
            panel?.makeFirstResponder(editor)
        } else if let field {
            adopt(field)
        }
    }

    private func addReminder(to id: UUID, notes: String) {
        guard let form = model?.reminder, form.noteID == id, !addingReminder, form.date > Date() else { return }
        #if DEBUG
        guard !Preferences.isolated || hasCheckReminderWriter || RemindersCheck.manualRequested else { return }
        #endif
        if let reminderField { form.title = reminderField.stringValue }
        let title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = Date(timeIntervalSinceReferenceDate: floor(form.date.timeIntervalSinceReferenceDate))
        guard date > Date() else { return }
        addingReminder = true
        form.adding = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                addingReminder = false
                // Whatever happened, this bar is done.
                if model?.reminder === form { form.adding = false; endReminderBar(bell: nil, animated: true) }
            }
            do {
                guard let identifier = try await reminderWriter.add(title: title.isEmpty ? "Reminder" : title,
                                                                     notes: notes, due: date) else {
                    form.adding = false
                    if model?.reminder === form { endReminderBar(bell: nil, animated: true) }
                    shareReminder(id)
                    return
                }
                // The bar heads for the bell before the card shows it, so the bell waits for the bar to arrive.
                form.adding = false
                if model?.reminder === form { endReminderBar(bell: reminderBell(for: form), animated: true) }
                var recordedDate = false
                do {
                    if let drafts, drafts.note(id) != nil {
                        try drafts.updateDetails(id) { $0.reminders.append(date) }
                        recordedDate = true
                    }
                } catch {
                    // The reminder already exists. Keep its Undo rather than offering another Add.
                    offerReminderUndo(identifier, note: id, date: date, recordedDate: false)
                    NSApp.presentError(error)
                    return
                }
                refreshCards()
                offerReminderUndo(identifier, note: id, date: date, recordedDate: recordedDate)
                #if DEBUG
                RemindersCheck.recordManual("added")
                #endif
            } catch { NSApp.presentError(error) }
        }
    }

    private func shareReminder(_ id: UUID) {
        forgetToastUndo(model?.toast)
        model?.toast = nil
        showMessage("Reminders access is unavailable. You can share the sticky instead.")
        #if DEBUG
        if let checkReminderShare { checkReminderShare(); return }
        RemindersCheck.recordManual("permission unavailable")
        #endif
        share(id)
    }

    private func offerReminderUndo(_ identifier: String, note: UUID, date: Date, recordedDate: Bool) {
        guard isShowing, model?.collecting == false else { reminderWriter.forget(identifier); return }
        forgetToastUndo(model?.toast)
        reminderUndoHasDate = recordedDate
        Preferences.reminderUndo = ReminderUndoRecord(identifier: identifier, note: note, date: date,
                                                      expiresAt: Date().addingTimeInterval(Motion.undoToast))
        showToast(.reminder, note: note, message: "Added to Reminders · \(SpreadCard.reminderTime(date))")
    }

    private func undoReminder(_ id: UUID) -> Bool {
        guard let record = Preferences.reminderUndo, record.note == id, record.isAvailable(at: Date()) else { return false }
        do {
            let removesDate = reminderUndoHasDate && drafts?.note(id)?.details.reminders.contains(record.date) == true
            if removesDate, let drafts {
                try drafts.updateDetails(id) { details in
                    if let index = details.reminders.lastIndex(of: record.date) { details.reminders.remove(at: index) }
                }
            }
            do {
                try reminderWriter.remove(record.identifier)
            } catch {
                if removesDate { try drafts?.updateDetails(id) { $0.reminders.append(record.date) } }
                throw error
            }
            Preferences.reminderUndo = nil
            reminderUndoHasDate = false
            model?.toast = nil
            refreshCards()
            #if DEBUG
            RemindersCheck.recordManual("undone")
            #endif
        } catch {
            refreshCards()
            NSApp.presentError(error)
        }
        return true
    }

    private func scheduleReminderRefresh(for cards: [SpreadCard]) {
        reminderTimer?.cancel()
        reminderTimer = nil
        guard let next = cards.compactMap(\.reminderDate).min() else { return }
        reminderTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            guard let self, !Task.isCancelled, isShowing else { return }
            refreshCards()
        }
    }

    /// A dictation offer owns only its
    /// own step: even moves made while its toast was visible remain undoable when the offer goes away.
    private func forgetToastUndo(_ toast: SpreadToast?) {
        guard let toast, let id = toast.noteID else { return }
        switch toast.kind {
        case .markedDone, .restoredDone:
            undoSteps.removeAll { if case .doneChange(id, _) = $0 { true } else { false } }
        case .reminder:
            if let record = Preferences.reminderUndo, record.note == id {
                reminderWriter.forget(record.identifier)
                Preferences.reminderUndo = nil
                reminderUndoHasDate = false
            }
        case .added, .created:
            undoSteps.removeAll { $0.isDictation(of: id) }
            stopWatchingEditorUndo()
        case .message: break
        }
    }

    /// A toast whose Undo acts on this sticky. It replaces any toast that shows; its steps go when it goes.
    private func showToast(_ kind: SpreadToast.Kind, note id: UUID, message: String? = nil) {
        guard let model else { return }
        toastSerial += 1
        let serial = toastSerial
        withAnimation(Motion.easeOut(Motion.values.fadeIn)) {
            model.toast = SpreadToast(id: serial, kind: kind, noteID: id, message: message)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Motion.undoToast))
            guard let self, let model = self.model, model.toast?.id == serial else { return }
            forgetToastUndo(model.toast)
            withAnimation(Motion.easeIn(Motion.values.fadeOut)) { model.toast = nil }
        }
    }

    /// A short message in the toast's place. It does not touch what Cmd-Z can still undo.
    private func showMessage(_ text: String) {
        guard let model, model.toast?.noteID == nil else { return }
        toastSerial += 1
        let serial = toastSerial
        withAnimation(Motion.easeOut(Motion.values.fadeIn)) {
            model.toast = SpreadToast(id: serial, kind: .message, message: text)
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Motion.undoToast))
            guard let model = self?.model, model.toast?.id == serial else { return }
            withAnimation(Motion.easeIn(Motion.values.fadeOut)) { model.toast = nil }
        }
    }

    // MARK: Finding things (M10)

    func find(_ action: FindAction) {
        guard isShowing, isEditable, let model, let drafts else { return }
        // A search is typed while cards may still be landing; finish that first, as any other input does.
        model.finishNow()
        guard self.model === model, model.focus == nil else { return }
        model.deletedID = nil
        // Anything else asked of the toolbar answers the Delete now confirmation with Cancel.
        cancelDeleteDone()
        do {
            switch action {
            case .showDone, .showActive:
                if case .showDone = action {
                    guard model.doneCount > 0 else { return }
                    model.showsDone = true
                } else {
                    model.showsDone = false
                }
                query = ""
                tag = nil
                searchChosenForDictation = false
                field?.stringValue = ""
                model.selectedID = nil
                model.scrollPosition.scrollTo(y: 0)
            case .query(let text):
                guard !model.showsDone else { return }
                guard text != query else { return }
                query = text
            case .tag(let key):
                tag = key
                if key != nil { onTagFiltered?() }
            case .arrange(let arrangement):
                setArrangement(arrangement)
            case .arrangeByDate:
                // The date view on screen becomes My order; from My order, the newest text comes first.
                let view = model.arrangement.isDateView ? model.arrangement : .editedNewest
                guard boardNavigation == nil || model.boardMenu?.selected != nil else { return }
                let board = model.boardMenu?.selected ?? NoteBoard.mainID
                let notes = drafts.orderedNotes(on: board)
                let order = view.arranged(notes, textEdited: drafts.textEdited)
                let was = notes.map { (id: $0.id, rank: $0.details.rank, lean: $0.details.lean) }
                try drafts.arrange(order.map(\.id), board: board)
                undoSteps.append(.place(was))
                setArrangement(.myOrder)
            case .straighten:
                guard boardNavigation == nil || model.boardMenu?.selected != nil else { return }
                let leaning = drafts.orderedNotes(on: model.boardMenu?.selected ?? NoteBoard.mainID).filter {
                    $0.details.lean.offsetX != 0 || $0.details.lean.offsetY != 0 || $0.details.lean.tiltDegrees != 0
                }
                guard !leaning.isEmpty else { return }
                for note in leaning {
                    try drafts.updateDetails(note.id) { $0.lean.offsetX = 0; $0.lean.offsetY = 0; $0.lean.tiltDegrees = 0 }
                }
                undoSteps.append(.place(leaning.map { (id: $0.id, rank: $0.details.rank, lean: $0.details.lean) }))
                ripple(model)
            }
            refreshCards()
        } catch {
            refreshCards()
            NSApp.presentError(error)
        }
    }

    private func setArrangement(_ arrangement: NoteArrangement) {
        if let boardNavigation { boardNavigation.arrangement = arrangement }
        else { Preferences.arrangement = arrangement }
    }

    private func askDeleteDone(_ id: UUID) {
        guard let model, model.showsDone, model.cards.contains(where: { $0.id == id.uuidString }) else { return }
        model.selectedID = id.uuidString
        model.deleteDone = DeleteDoneQuestion(id: id)
        // The bar takes no keyboard focus, so announce it when it is shown.
        announce("\(DeleteDoneQuestion.line) Choose Cancel or Delete now.")
    }

    private func cancelDeleteDone() {
        model?.deleteDone = nil
    }

    private func confirmDeleteDone() {
        guard let model, model.showsDone, let id = model.deleteDone?.id, let drafts else { return }
        cancelDeleteDone()
        guard model.cards.contains(where: { $0.id == id.uuidString }),
              documents[id]?.flush() != false else { return }
        model.deletedID = id.uuidString
        do {
            try drafts.deleteDone(id)
            if let toast = model.toast, toast.noteID == id {
                forgetToastUndo(toast)
                model.toast = nil
            }
            doneNotesExpired([id])
        } catch {
            model.deletedID = nil
            NSApp.presentError(error)
        }
    }

    #if DEBUG
    var checkDeleteDoneLine: String? { model?.deleteDone.map { _ in DeleteDoneQuestion.line } }
    func checkClickDeleteDoneConfirm() { confirmDeleteDone() }
    func checkClickDeleteDoneCancel() { cancelDeleteDone() }
    #endif

    private func clearSearch() {
        searchChosenForDictation = false
        field?.stringValue = ""
        find(.query(""))
    }

    /// The cards square up one after another for as long as the ripple takes to cross the screen.
    private func ripple(_ model: SpreadModel) {
        model.rippling = true
        let v = Motion.values
        let seconds = Motion.seconds(v.ripple) * Double(model.flightIndices.count) + Motion.seconds(v.settle.response * 2)
        Task { @MainActor [weak model] in
            try? await Task.sleep(for: .seconds(seconds))
            model?.rippling = false
        }
    }

    /// What a dictation saved on the board: its toast shows, and Cmd-Z undoes it while the toast shows (plan R11).
    /// It replaces any toast that shows, as a deletion does.
    func offerUndo(_ save: BoardSave) {
        guard isShowing, let model else { return }
        // An earlier step whose toast this one replaces can no longer be undone here.
        forgetToastUndo(model.toast)
        switch save {
        case let .added(id, before, after):
            undoSteps.append(.added(id, before: before, after: after))
            showToast(.added, note: id)
        case .created(let id):
            undoSteps.append(.created(id))
            showToast(.created, note: id)
        case let .caret(id, edit):
            undoSteps.append(.caret(id, edit: edit))
            showToast(.added, note: id)
            watchEditorUndo()
        }
    }

    /// Cmd-Z in the editor takes the dictated words out as one step, and the toast closes with it (plan R16). The
    /// editor's undo does not pass the board's `undo()`, so its undo list is watched while a caret toast shows.
    private func watchEditorUndo() {
        stopWatchingEditorUndo()
        guard let undo = model?.focus?.document.textView?.undoManager else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(editorUndid(_:)),
                                               name: .NSUndoManagerDidUndoChange, object: undo)
    }

    private func stopWatchingEditorUndo() {
        NotificationCenter.default.removeObserver(self, name: .NSUndoManagerDidUndoChange, object: nil)
    }

    /// The editor undid a step while a caret toast may show: the toast and its step go. Its Undo was the editor's.
    @objc private func editorUndid(_ notification: Notification) {
        stopWatchingEditorUndo()
        guard let model, model.toast?.kind == .added, let id = model.toast?.noteID,
              undoSteps.contains(where: { if case .caret(id, _) = $0 { true } else { false } }) else { return }
        undoSteps.removeAll { $0.isDictation(of: id) }
        withAnimation(Motion.easeIn(Motion.values.fadeOut)) { model.toast = nil }
    }

    /// The Undo in the toast, whatever its kind.
    @discardableResult
    func undoToast() -> Bool {
        guard let toast = model?.toast, let id = toast.noteID else { return false }
        switch toast.kind {
        case .reminder: return undoReminder(id)
        case .message: return false
        case .markedDone, .restoredDone:
            guard let step = undoSteps.last(where: { if case .doneChange(id, _) = $0 { true } else { false } }),
                  case .doneChange(_, let details) = step else { return false }
            return undoDone(id, details: details)
        case .added, .created:
            // At the caret too: the toast says "Added to sticky", and its step is the editor's undo (R16).
            guard let step = undoSteps.last(where: { $0.isDictation(of: id) }) else { return false }
            return undoDictation(step)
        }
    }

    private func undoDone(_ id: UUID, details: NoteDetails) -> Bool {
        guard let model, let drafts else { return false }
        do {
            try drafts.undoDoneChange(id, to: details)
            forgetToastUndo(model.toast)
            model.toast = nil
            refreshCards()
            return true
        } catch {
            NSApp.presentError(error)
            return false
        }
    }

    /// A dictation's Undo, while its toast shows (plan R11). Added words: the bytes from before go back, only if
    /// the sticky still holds the bytes the addition wrote; after any other change the toast just closes. A new
    /// sticky: it moves to Done, with no additional Undo offer. Words at the caret: the editor's own undo,
    /// only while the sticky is still open in Focus with the text the words left (R16); otherwise the toast just
    /// closes.
    private func undoDictation(_ step: UndoStep) -> Bool {
        guard isShowing, let model, let drafts, let id = model.toast?.noteID, step.isDictation(of: id) else { return false }
        model.finishNow()
        guard self.model === model else { return false }
        undoSteps.removeAll { $0.isDictation(of: id) }
        withAnimation(Motion.easeIn(Motion.values.fadeOut)) { model.toast = nil }
        do {
            switch step {
            case let .added(_, before, after):
                try undoAddition(to: id, before: before, after: after)
            case .created:
                // The editor must finish saving before the note goes to Done. A cached
                // document can still hold unsaved text after Focus ended on a screen change.
                guard documents[id]?.flush() != false, drafts.note(id) != nil else { return true }
                if model.focus?.document.id == id { guard closeFocusNow() else { return true } }
                // It drops and fades as it leaves, as a deleted card does.
                model.deletedID = id.uuidString
                try drafts.markDone(id)
                documents[id] = nil
            case .caret(_, let edit):
                guard let focus = model.focus, !focus.returning, focus.document.id == id,
                      let editor = focus.document.textView, !editor.showsLiveWords, editor.latestDictationEdit == edit else { return true }
                stopWatchingEditorUndo()
                editor.undo(nil)
                // Saved at once, as the words were: the sticky on disk is as it was before them.
                _ = focus.document.flush()
                return true
            case .place, .exactPosition, .boardMove, .doneChange:
                return false
            }
            refreshCards()
        } catch { NSApp.presentError(error) }
        return true
    }

    /// The board and the floating paper share the document and the quit-time retry for a failed save.
    func document(for note: Note, drafts: NoteDrafts) throws -> EditorDocument {
        let document = try documents[note.id] ?? EditorDocument(note: note, drafts: drafts)
        documents[note.id] = document
        document.colorIndex = Preferences.shownIndex(of: note)
        document.onError = { error in NSApp.presentError(error) }
        return document
    }

    /// A sticky's text was written from outside its editor: a kept document would open Focus on the old text.
    /// One that holds writing its last save could not store is kept, so nothing typed is lost.
    func forgetDocument(_ id: UUID) {
        guard documents[id]?.holdsUnsavedText != true else { return }
        documents[id] = nil
    }

    /// An external edit must start with all the words of this note, including marked text or a previously failed save.
    func prepareForAddition(to id: UUID) -> Bool {
        guard canUseFloatingNote?(id) != false, documents[id]?.flush() != false else { return false }
        if model?.focus?.document.id == id { return closeFocusNow() }
        return true
    }

    /// Both the floating foot and the board toast compare against the same committed rich text.
    func undoAddition(to id: UUID, before: Data, after: Data) throws {
        guard canUseFloatingNote?(id) != false, documents[id]?.flush() != false, let drafts, let note = drafts.note(id),
              let bytes = NoteAddition.undo(before: before, after: after, current: note.rtfData) else { return }
        if model?.focus?.document.id == id { guard closeFocusNow() else { return } }
        forgetDocument(id)
        try drafts.update(id: id, rtfData: bytes)
        try drafts.flush()
    }

    // MARK: A dictation on the board (docs/plans/2026-11-18-open-board-pointer-plan.md)

    /// What the board decided at a dictation's hold (plan R1, R2).
    struct DictationHold: Equatable {
        let kind: BoardTarget.Kind
        /// The card's sticky (the card kind), or the sticky open in Focus (the caret kind).
        let noteID: UUID?
        /// The pointer in board coordinates (top-left, y down); nil when it is not on this board.
        let point: CGPoint?
        /// On the glass, the place a new sticky takes in My order (plan R12), worked out against the cards shown at
        /// the hold; nothing in the grid moves while the person speaks, so it is the place at the release too. Nil
        /// in a date view (R13), on an empty board, and for every other kind: the sticky then goes to the front.
        var placement: MoveTarget? = nil

        static let elsewhere = DictationHold(kind: .elsewhere, noteID: nil, point: nil)
    }

    /// The session's timing after the hold (plan R24); nil when no session runs.
    private var session: BoardDictation?
    /// The toolbar case's new sticky, made at the hold and unsaved until its words are written (plan R17).
    private var sessionDraft: UUID?
    /// What the session saved, for its toast's Undo.
    private var sessionSave: BoardSave?
    /// True until the hold is released: until then any input cancels; after it, input is only used up (R8).
    private var sessionListening = false
    /// The caret case: the Focus editor that shows the live words (plan R18). Nil for every other kind.
    private weak var sessionEditor: EditorTextView?
    /// Counts sessions: a timer from a session that has ended does nothing.
    private var sessionSerial = 0
    private var sessionTimer: Task<Void, Never>?

    /// A dictation runs on the board: its picture shows, and the board's input goes to it first.
    var isDictating: Bool { session != nil }

    /// The target for a dictation that starts now, with the pointer at `screenPoint` (screen points, y up). Decided
    /// once, from AppKit's pointer place, never from SwiftUI hover (plan R1). A carry under way is cancelled as Esc
    /// does, and a running deal, reflow or Focus motion finishes first. A Focus that is closing counts as none.
    /// `.elsewhere` when the board is not showing or the pointer is on another screen.
    func dictationTarget(at screenPoint: CGPoint) -> DictationHold {
        guard isShowing, let model, !model.collecting, !model.showsDone, let panel else { return .elsewhere }
        if model.drag != nil { model.cancelDrag() }
        finishNow()
        // The last session's display ends first, as any input ends it, so the decision sees the settled board.
        if var state = session, state.phase != .listening {
            let effects = state.input()
            session = state
            carry(effects)
        }
        // Finishing a collect closes the board: there is nothing left to aim at.
        guard self.model === model, isShowing, !model.collecting else { return .elsewhere }
        let frame = panel.frame
        let pointer = frame.contains(screenPoint)
            ? CGPoint(x: screenPoint.x - frame.minX, y: frame.maxY - screenPoint.y) : nil
        let focus = model.focus.flatMap { $0.returning ? nil : $0 }
        let slots = model.layout.slots
        let drawOrder = model.inDrawingOrder(Array(model.cards.indices))
        let cards = drawOrder.map { index in
            BoardTarget.Card(slot: slots[index], center: model.cards[index].lean.center(in: slots[index]),
                             tilt: model.cards[index].tilt)
        }
        let toolbar = model.shoeFinal.frame
        var kind = BoardTarget.decide(pointer: pointer, board: CGRect(origin: .zero, size: model.screenSize),
                                      cards: cards, scroll: model.scrollOffset, toolbar: toolbar,
                                      toast: model.toast == nil ? nil : model.toastFrame, focusOpen: focus != nil)
        if case .card(let drawingIndex) = kind { kind = .card(drawOrder[drawingIndex]) }
        // A board that is not editable makes no draft at the toolbar: it takes the glass path, whose save fails and
        // keeps the words for the keep time (plan R23).
        if case .toolbar = kind, !isEditable, let pointer { kind = .glass(pointer) }
        let noteID: UUID? = switch kind {
        case .card(let index): UUID(uuidString: model.cards[index].id)
        case .caret: focus?.document.id
        case .toolbar, .glass, .elsewhere: nil
        }
        if let noteID, drafts?.note(noteID)?.details.doneAt != nil { return .elsewhere }
        var placement: MoveTarget?
        if case .glass(let point) = kind, model.canRearrange {
            // The place a carried card would take with its centre at the pointer, among the cards shown, never in
            // front of the pinned ones (plan R12, R13). The grid is drawn moved up by the scroll.
            let order = model.layout.readingOrder(rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft)
            placement = GlassPlace.target(at: GlassPlace.content(of: point, scroll: model.scrollOffset),
                                          slots: model.layout.gridSlots, readingOrder: order,
                                          ids: model.cards.compactMap { UUID(uuidString: $0.id) },
                                          pinned: model.cards.filter(\.pinned).count, middle: Motion.values.swapMiddle)
        }
        return DictationHold(kind: kind, noteID: noteID, point: pointer, placement: placement)
    }

    /// The session starts at the hold: its picture shows, and the board's input goes to it (plan R8, R24). Nothing
    /// for `.elsewhere`, which takes the closed path. A session still showing its display ends first.
    /// `session`: the listening model whose words the picture shows (plan R7). Returns the toolbar kind's new,
    /// unsaved sticky (R17), nil for every other kind or when it could not be made.
    @discardableResult
    func beginDictation(_ hold: DictationHold, session listening: ListeningModel? = nil) -> UUID? {
        guard isShowing, let model else { return nil }
        let kind: BoardDictation.Kind
        switch hold.kind {
        case .card: kind = .card
        case .glass: kind = .glass
        case .toolbar: kind = .toolbar
        case .caret: kind = .caret
        case .elsewhere: return nil
        }
        endDictation(refresh: false)
        session = BoardDictation(kind: kind, times: Self.dictationTimes)
        sessionListening = true
        model.dictation = BoardDictationModel(kind: kind, noteID: hold.noteID, tip: hold.point ?? .zero)
        model.dictation?.session = listening
        if kind == .toolbar { dealDictationDraft() }
        if kind == .caret { beginCaretWords(for: hold.noteID) }
        placeDictationDrop()
        return sessionDraft
    }

    /// The caret case at the hold (plan R18): the editor in Focus takes the selection out and shows the live words
    /// from now on; nothing is saved and nothing goes on its undo list until the release.
    private func beginCaretWords(for id: UUID?) {
        guard let focus = model?.focus, !focus.returning, focus.document.id == id,
              let editor = focus.document.textView, editor.beginLiveWords() else { return }
        sessionEditor = editor
    }

    /// The words heard so far, at the caret (the caret case only): shown in the editor, never saved.
    func dictationWords(confirmed: String, provisional: String) {
        guard session?.kind == .caret, session?.phase == .listening else { return }
        sessionEditor?.showLiveWords(confirmed: confirmed, provisional: provisional)
    }

    /// The release at the caret (plan R18): the editor puts its text back and takes the saved words as one edit, one
    /// undo step, saved as typing is and written at once. Only a missing editor needs a different destination.
    /// If writing fails, its document keeps the edit for retry.
    func commitDictationAtCaret(_ text: String, note id: UUID, editorUnavailable: () -> BoardSave?) -> BoardSave? {
        guard let focus = model?.focus, focus.document.id == id, let editor = focus.document.textView,
              editor.showsLiveWords else { return editorUnavailable() }
        guard editor.commitLiveWords(text), let edit = editor.latestDictationEdit, focus.document.flush() else { return nil }
        return .caret(id, edit: edit)
    }

    /// A cancel, a failure or nothing heard at the caret: the editor's text and selection are as at the hold.
    private func cancelCaretWords() {
        sessionEditor?.cancelLiveWords()
        sessionEditor = nil
    }

    /// The toolbar case at the hold (plan R17): a new sticky is dealt to the first place after the pinned ones, as +
    /// makes it, and the others move over. It is an unsaved draft: nothing is written until it has words. It is not
    /// opened in Focus. A search or a tag would hide it at once, so both are put away first, as + does (R13).
    private func dealDictationDraft() {
        guard isEditable, let model, let drafts else { return }
        clearFinding()
        do {
            let note = try drafts.newNote(color: Preferences.newColor, board: newNoteBoard)
            sessionDraft = note.id
            refreshCards(\.shift, addingSticky: true)
            model.dictation?.noteID = note.id
        } catch { NSApp.presentError(error) }
    }

    /// The toolbar's draft got no words: a cancel, nothing heard, a failed first write, or the board closing (R17).
    /// It goes, and the others close up (`refresh`). Only a draft that was never written and holds no words goes, so
    /// no word is ever dropped here: a draft whose words could not be written stays, for its next save.
    private func dropDictationDraft(refresh: Bool) {
        guard let id = sessionDraft else { return }
        sessionDraft = nil
        guard let drafts, drafts.isUnsaved(id), drafts.isBlank(id) else { return }
        do { try drafts.discard(id) } catch { NSApp.presentError(error) }
        if refresh, isShowing, model?.collecting == false { refreshCards(\.shift) }
    }

    /// Where the session's picture sits, worked out once (plan R6: nothing in the grid moves and the scroll cannot
    /// change during a session). On a card: the drop on the centre of its top edge, with its tilt and the session's
    /// lift (none under Reduce Motion, R9). On the glass: the hanging paper under or over the pointer (R21).
    /// The toolbar case: on its new card, once the draft is dealt and `noteID` is set, at its resting slot.
    func placeDictationDrop() {
        guard let model, let picture = model.dictation else { return }
        switch picture.kind {
        case .card, .toolbar:
            let slots = model.layout.slots
            guard let id = picture.noteID?.uuidString,
                  let index = model.cards.firstIndex(where: { $0.id == id }), slots.indices.contains(index) else {
                picture.edgeCentre = nil
                return
            }
            let card = model.cards[index]
            let resting = card.lean.center(in: slots[index])
            picture.edgeCentre = CardEdge.topCentre(
                of: CGPoint(x: resting.x, y: resting.y - model.scrollOffset), side: model.layout.side, tilt: card.tilt,
                scale: model.reduced ? 1 : Theme.hoverScale, rise: model.reduced ? 0 : Theme.hoverRise)
        case .glass:
            let shoe = model.shoeFinal
            let toolbar = CGRect(x: shoe.center.x - shoe.size.width / 2, y: shoe.center.y - shoe.size.height / 2,
                                 width: shoe.size.width, height: shoe.size.height)
            picture.paper = BoardPaperGeometry(tip: picture.tip, board: model.screenSize, toolbar: toolbar,
                                               side: model.layout.side, metrics: Theme.boardPaperMetrics)
        case .caret:
            // On the centre of the Focus editor's top edge; it follows the editor as the words make it taller.
            picture.focus = model.focus.flatMap { $0.returning ? nil : $0 }
        }
    }

    /// The hold was let go (or the menu stopped it): words may still come, but input now is only used up (R8). On
    /// the glass a search and a tag are put away now, as + does (R13).
    func dictationReleased() {
        sessionListening = false
        putAwayFindingForNewSticky()
    }

    /// A new sticky from the glass is about to be saved, or its hold was let go: a search or a tag would hide it as
    /// it slides in, so both are put away, as `newCard()` does, and the grid reflows (plan R13). The new sticky is not
    /// in the grid yet: it joins at the slide. Nothing while the board closes, or when no filter is on.
    func putAwayFindingForNewSticky() {
        guard session?.kind == .glass, isShowing, let model, !model.collecting, clearFinding() else { return }
        refreshCards(\.shift)
    }

    /// Puts away a search and a tag, as `newCard()` does, with no refresh. True when one of them was on.
    @discardableResult
    private func clearFinding() -> Bool {
        guard tag != nil || !query.isEmpty else { return false }
        tag = nil
        if !query.isEmpty { query = ""; field?.stringValue = "" }
        return true
    }

    /// The words were saved. `save` is what the toast's Undo and Cmd-Z put back (plan R11).
    func dictationSaved(_ save: BoardSave) {
        guard session != nil else { return }
        sessionSave = save
        drive { $0.saved(at: Self.uptime) }
    }

    /// A failed save keeps its words. At the caret the document retains a committed edit for retry.
    func dictationFailed() {
        cancelCaretWords()
        drive { $0.failed(at: Self.uptime) }
    }
    /// Let go with no words: nothing saved, no toast.
    func dictationNothingHeard() {
        cancelCaretWords()
        drive { $0.nothingHeard(at: Self.uptime) }
    }
    /// The flow cancelled while listening (a click, key or scroll in the board, R8): nothing saved, no toast. At the
    /// caret the text and the selection come back exactly.
    func dictationCancelled() {
        cancelCaretWords()
        drive { $0.cancel(at: Self.uptime) }
    }

    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private static var dictationTimes: BoardDictation.Times {
        // Never multiplied by the motion setting; only the Debug film slows them, as it slows the animations, or
        // the session's end would cut its slowed fades short on the film's sheets. Always 1 otherwise.
        let film = MotionTuning.shared.filmSlowdown
        return BoardDictation.Times(hold: Motion.boardDictationHold * film, tickHold: Motion.boardDictationTickHold * film,
                                    dropAway: Motion.dictationRetract * film,
                                    backToTop: Motion.boardDictationBackToTop * film,
                                    cancelFade: Motion.boardDictationCancelFade * film,
                                    flyBack: Motion.boardDictationFlyBack * film, keep: Motion.dictationKeep * film)
    }

    /// Tells the session what happened, carries out the effects it returns, and sets the timer for its next step.
    private func drive(_ event: (inout BoardDictation) -> [BoardDictation.Effect]) {
        guard var state = session else { return }
        let effects = event(&state)
        session = state
        carry(effects)
        scheduleDictationTick()
    }

    private func scheduleDictationTick() {
        sessionTimer?.cancel()
        sessionTimer = nil
        guard let at = session?.nextTick else { return }
        let serial = sessionSerial
        sessionTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, at - Self.uptime)))
            guard let self, !Task.isCancelled, sessionSerial == serial else { return }
            drive { $0.tick(at: Self.uptime) }
        }
    }

    /// The session's effects, in order, onto its picture.
    /// - refresh: false while the board closes: the cards are not dealt again under a collect.
    private func carry(_ effects: [BoardDictation.Effect], refresh: Bool = true) {
        for effect in effects {
            let picture = model?.dictation
            switch effect {
            case .tick: picture?.ticked = true
            case .dropAway: picture?.dropGone = true
            case .backToTop: picture?.backAtTop = true
            case .slide:
                picture?.slid = true
                // This is the first refresh since the save. The new card takes an open slot as the paper leaves.
                if refresh { refreshCards(\.shift, addingSticky: true) }
            case .fadeWords: picture?.wordsFaded = true
            case .flyBack:
                picture?.flownBack = true
                // The toolbar's unsaved card goes back, and the others close up (R17). Its fade is the card's own
                // leave, on `boardDictationFlyBack` while `flownBack` is set; the flight is the look pass's.
                dropDictationDraft(refresh: refresh)
            case .keepThenLeave: picture?.kept = true
            // The toast follows what was saved, not the target's kind: a card whose sticky went to Done
            // during the hold gets a new sticky, and so "New sticky · Undo" (plan R14).
            case .showToast: if let sessionSave { offerUndo(sessionSave) }
            case .end: endDictation(refresh: refresh)
            }
        }
    }

    /// The session's picture is gone, and the board's input goes on as normal.
    private func endDictation(refresh: Bool) {
        guard session != nil || model?.dictation != nil else { return }
        session = nil
        sessionSave = nil
        sessionListening = false
        sessionSerial += 1
        sessionTimer?.cancel()
        sessionTimer = nil
        model?.dictation = nil
        // Live words at the caret never outlive their session: the editor is as at the hold (a commit has already
        // ended them).
        cancelCaretWords()
        // A toolbar draft that never got words does not outlive its session (R17); one with words is a sticky now.
        dropDictationDraft(refresh: false)
        if refresh { refreshCards() }
    }

    /// The panel's hook (plan R8): while a session runs, every click, key and scroll in the board comes here
    /// first. True: used up. While listening, any of them cancels, whatever started the session; in the tail and
    /// while the last words come, they are only used up. During the display after the save, the first one ends
    /// the display at once and then goes on as normal (no motion blocks input).
    private func sessionInput(_ event: NSEvent) -> Bool {
        guard var state = session else { return false }
        switch state.phase {
        case .listening:
            if sessionListening {
                sessionListening = false
                onDictationCancel?()
            }
            return true
        case .saved, .failed, .cancelled:
            let effects = state.input()
            session = state
            carry(effects)
            return false
        case .done:
            endDictation(refresh: true)
            return false
        }
    }

    /// The board is closing during a session (plan R15), or Focus is ending during a caret session: the display is
    /// skipped and no toast shows, then every word shown is saved to its target, before the editor is flushed and
    /// Focus ends. At the caret the save puts the words in through the editor, as the release does.
    private func closeDictation() {
        guard var state = session else { return }
        // The toolbar's draft is kept through the session's end: the save that follows may still put words in it.
        let draft = sessionDraft
        sessionDraft = nil
        // So are the live words at the caret: the session's end must not take them back before the save.
        let editor = sessionEditor
        sessionEditor = nil
        let effects = state.boardClosing()
        session = state
        carry(effects, refresh: false)
        onClosing?()
        // No save came (nothing was shown): the editor is as at the hold before it is flushed.
        editor?.cancelLiveWords()
        // No words came: the draft goes. The collect has not begun yet, so the cards are refreshed once without it:
        // a board dealt again from a collect must not show a card for a sticky that is gone.
        sessionDraft = draft
        dropDictationDraft(refresh: true)
    }

    // MARK: Drag to rearrange (M7b)

    /// A card was dropped: store its new place and lean, then let it settle there.
    private func dropped(_ cardID: String, _ drop: CardDrop, lean: NoteLean) {
        guard let model else { return }
        var cards: [SpreadCard]?
        if isShowing, isEditable, let drafts, let id = UUID(uuidString: cardID), let note = drafts.note(id) {
            do {
                var was = [(id: id, rank: note.details.rank, lean: note.details.lean)]
                switch drop {
                case .exact(let center):
                    guard let board = model.freePlacementBoard, center.x.isFinite, center.y.isFinite else {
                        model.finishDrag(cards: nil)
                        return
                    }
                    var positions = Preferences.boardPositions
                    let previous = positions[board]?[id]
                    let lastLayer = positions[board]?.values.map(\.layer).max() ?? 0
                    positions[board, default: [:]][id] = BoardPosition(center: center, canvasWidth: model.screenSize.width,
                                                                     layer: min(lastLayer, Int.max - 1) + 1)
                    Preferences.boardPositions = positions
                    undoSteps.append(.exactPosition(id: id, board: board, previous: previous))
                    model.finishDrag(cards: currentCards())
                    return
                case .stay: try drafts.move([id], to: nil, leans: [id: lean])
                case .move(let target): try drafts.move([id], to: target, leans: [id: lean])
                case .swap(let other):
                    guard let partner = drafts.note(other) else { throw NoteStoreError.missingNote }
                    was.append((id: other, rank: partner.details.rank, lean: partner.details.lean))
                    try drafts.swap(id, other, leans: [id: lean])
                }
                undoSteps.append(.place(was))
                cards = currentCards()
            } catch { NSApp.presentError(error) }
        }
        model.finishDrag(cards: cards)
    }

    /// Cmd-Z in the spread, outside the editor: undo the last applicable change (SPATIAL.md 4.2).
    @discardableResult
    func undo() -> Bool {
        guard isShowing, let model, model.focus == nil, let drafts else { return false }
        // Nothing is undone under a card in the hand.
        if model.drag != nil { return true }
        if model.toast?.kind == .reminder, let id = model.toast?.noteID, undoReminder(id) { return true }
        while let step = undoSteps.popLast() {
            switch step {
            case .added(let id, _, _), .created(let id), .caret(let id, _):
                // Only while its toast shows (plan R11). At the caret Focus has ended, so this only closes it (R16).
                if model.toast?.noteID == id { return undoDictation(step) }
            case .boardMove(let id, let board, let rank):
                guard drafts.note(id) != nil else { continue }
                do {
                    try drafts.restoreBoardMove(id, board: board, rank: rank)
                    refreshCards()
                } catch { NSApp.presentError(error) }
                return true
            case .doneChange(let id, let details):
                guard let toast = model.toast, toast.noteID == id,
                      toast.kind == .markedDone || toast.kind == .restoredDone else { continue }
                if !undoDone(id, details: details) { undoSteps.append(step) }
                return true
            case .exactPosition(let id, let board, let previous):
                guard drafts.note(id) != nil else { continue }
                var positions = Preferences.boardPositions
                positions[board]?[id] = previous
                if positions[board]?.isEmpty == true { positions.removeValue(forKey: board) }
                Preferences.boardPositions = positions
                refreshCards()
                return true
            case .place(let was):
                // A sticky deleted since then cannot take its place back.
                guard was.allSatisfy({ drafts.note($0.id) != nil }) else { continue }
                model.finishNow()
                guard self.model === model else { return false }
                do {
                    for entry in was {
                        try drafts.updateDetails(entry.id) { $0.rank = entry.rank; $0.lean = entry.lean }
                    }
                    refreshCards()
                } catch { NSApp.presentError(error) }
                return true
            }
        }
        return false
    }

    /// An empty new sticky leaves nothing behind (PLAN.md 3.4).
    private func discardIfBlankNew(_ focus: FocusModel) {
        // "Blank" is read from what was saved. If the save failed, the words exist only in the document:
        // the sticky is kept, and the next save tries again.
        guard focus.isNew, !focus.document.holdsUnsavedText, let drafts, drafts.isBlank(focus.document.id) else { return }
        do {
            try drafts.discard(focus.document.id)
            documents[focus.document.id] = nil
        } catch { NSApp.presentError(error) }
    }

    /// Ends Focus at once, with no return motion: before another card takes Focus, or a deletion.
    @discardableResult
    private func closeFocusNow(addingSticky: Bool = false) -> Bool {
        guard let model, let focus = model.focus else { return true }
        endCaretSessionBeforeFocusEnds()
        guard focus.document.flush() else { return false }
        // The Remind Me bar in the format bar's place goes with the sticky.
        endReminderBar(bell: nil, animated: false, restoringKeyboard: false)
        model.focus = nil
        onLeaveFocus?()
        discardIfBlankNew(focus)
        refreshCards(addingSticky: addingSticky)
        panel?.makeFirstResponder(field)
        return true
    }

    // MARK: Without a mouse (M14)

    /// A key pressed in the spread's window, before the search field or the editor sees it.
    /// True: the spread used it. Everything else goes on to where the keyboard is.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isShowing, isEditable, let model, !model.collecting, model.drag == nil else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // The New Board name bar owns the keyboard: Command's numbers pick no board, and every other key,
        // Return included, goes to its field.
        if boardNameAnswer != nil {
            return modifiers == .command && event.charactersIgnoringModifiers.flatMap(Int.init).map { (0...9).contains($0) } == true
        }
        // The Remind Me bar owns it too (visual pass block 2): Return adds wherever its keyboard is, the date picker
        // included, and Command's numbers wait. Return while an input method composes belongs to the input method.
        if model.reminder != nil {
            if modifiers.isEmpty, event.keyCode == 36 || event.keyCode == 76 {
                if (reminderField?.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
                acceptReminder()
                return true
            }
            return modifiers == .command && event.charactersIgnoringModifiers.flatMap(Int.init).map { (0...9).contains($0) } == true
        }
        // The Delete now confirmation owns it too (visual pass block 4). Return does nothing: a destructive default is too
        // easy to hit. Tab and Space go on, so Full Keyboard Access reaches the chips; Escape cancels (`onEscape`).
        // Plain keys and Command's board, new, undo, find and delete keys wait; other Command keys go on.
        if model.deleteDone != nil {
            if [48, 49, 53].contains(event.keyCode) && modifiers.subtracting(.shift).isEmpty { return false }
            if modifiers.isEmpty || modifiers == .shift { return true }
            let letter = event.charactersIgnoringModifiers?.lowercased() ?? ""
            return modifiers == .command && (Int(letter) != nil || ["n", "z", "f"].contains(letter)
                                             || event.keyCode == 51 || event.keyCode == 117)
        }
        // Ctrl-Tab and Ctrl-Shift-Tab: the next or the previous sticky (DESIGN.md 8.5).
        if event.keyCode == 48, modifiers == .control || modifiers == [.control, .shift] {
            guard model.focus != nil else { return false }
            stepFocus(by: modifiers.contains(.shift) ? -1 : 1)
            return true
        }
        let letter = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == .command, let letter, let number = Int(letter), (0...9).contains(number),
           let boardNavigation, let onBoardCommand {
            if number == 0 {
                onBoardCommand(.select(nil))
                return true
            }
            let boards = boardNavigation.store.orderedBoards
            if boards.indices.contains(number - 1) {
                onBoardCommand(.select(boards[number - 1].id))
                return true
            }
        }
        // Cmd-Shift-P pins or unpins the open sticky, or the chosen card.
        if modifiers == [.command, .shift], letter == "p" {
            guard let id = model.focus?.card.id ?? model.selectedID else { return false }
            perform(.togglePin, on: id)
            if model.focus == nil, let index = model.selectedIndex {
                model.reveal(index)
                announce(model.cards[index].pinned ? "Pinned" : "Unpinned")
            }
            return true
        }
        guard model.focus == nil else { return false }
        // Text still being composed by an input method owns the arrow keys and Return.
        if (field?.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        if modifiers == .command, letter == "f" {
            searchChosenForDictation = true
            panel?.makeFirstResponder(field)
            field?.selectText(nil)
            return true
        }
        let arrow: GridKeys.Arrow? = switch event.keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: nil
        }
        if let arrow {
            if modifiers.isEmpty {
                // Left and Right belong to a typed search until a card is chosen.
                if arrow == .left || arrow == .right, !query.isEmpty, model.selectedID == nil { return false }
                select(arrow)
                return true
            }
            guard modifiers == .command, let index = model.selectedIndex else { return false }
            moveCard(index, arrow, mirrored: NSApp.userInterfaceLayoutDirection == .rightToLeft)
            return true
        }
        if modifiers.isEmpty, event.keyCode == 36 || event.keyCode == 76 { return openSelected() }
        return false
    }

    private func select(_ arrow: GridKeys.Arrow) {
        guard let model else { return }
        let rightToLeft = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let index = if model.hasInsertedSlots {
            GridKeys.select(from: model.selectedIndex, arrow, layout: model.layout, rightToLeft: rightToLeft)
        } else {
            GridKeys.select(from: model.selectedIndex, arrow, count: model.cards.count,
                            columns: model.layout.columns, rightToLeft: rightToLeft)
        }
        guard let index else { return }
        model.selectedID = model.cards[index].id
        model.reveal(index)
    }

    /// Return: the chosen card opens. With none chosen and a search typed, the first match opens.
    private func openSelected() -> Bool {
        guard let model else { return false }
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        guard let index = model.selectedIndex ?? (searching && !model.cards.isEmpty ? 0 : nil) else { return false }
        model.selectedID = model.cards[index].id
        model.reveal(index)
        focusCard(index, clickFraction: .zero, caretAtEnd: true)
        return true
    }

    /// Cmd with an arrow key, and VoiceOver's "Move earlier" and "Move later": the card goes one place or
    /// one row along, on its own side of the pinned line, and keeps its lean (SPATIAL.md 4.3).
    private func moveCard(_ index: Int, _ arrow: GridKeys.Arrow, mirrored: Bool) {
        guard let model, let drafts, model.cards.indices.contains(index) else { return }
        guard model.canRearrange else {
            showMessage("Sorted by date. Choose My Order to rearrange.")
            return
        }
        guard let place = GridKeys.move(from: index, arrow, pinned: model.cards.map(\.pinned),
                                        columns: model.layout.columns, rightToLeft: mirrored),
              let id = UUID(uuidString: model.cards[index].id), let anchor = UUID(uuidString: model.cards[place].id),
              let note = drafts.note(id) else {
            NSSound.beep()
            return
        }
        model.finishNow()
        guard self.model === model else { return }
        do {
            let was = [(id: id, rank: note.details.rank, lean: note.details.lean)]
            // Among the cards a search or a tag shows, it goes directly after or before its new neighbour.
            try drafts.move([id], to: place > index ? .after(anchor) : .before(anchor))
            undoSteps.append(.place(was))
            refreshCards()
            if let now = model.cards.firstIndex(where: { $0.id == id.uuidString }) {
                model.reveal(now)
                announce("Moved to position \(now + 1) of \(model.cards.count)")
            }
        } catch { NSApp.presentError(error) }
    }

    /// Ctrl-Tab: the open sticky slides aside and fades while the next one in the spread's order arrives
    /// from the other side. After the last comes the first. The keyboard is in the next sticky at once;
    /// what slides away is the last one's picture.
    private func stepFocus(by direction: Int) {
        guard let model, let focus = model.focus, !focus.returning, model.cards.count > 1,
              let at = model.cards.firstIndex(where: { $0.id == focus.card.id }) else { return }
        endCaretSessionBeforeFocusEnds()
        guard focus.document.flush() else { return }
        let count = model.cards.count
        let nextID = model.cards[(at + direction + count) % count].id
        let offset = focus.reduced ? 0 : CGFloat(direction) * Theme.stepSlide
        // The picture shows the writing as it is now.
        refreshCards()
        model.focus = nil
        focus.becomePicture(leavingTo: -offset)
        model.leavingFocus = focus
        let seconds = Motion.seconds(focus.reduced ? Motion.values.reducedStep : Motion.values.stepDuration)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak model, weak focus] in
            if let model, let focus, model.leavingFocus === focus { model.leavingFocus = nil }
        }
        // As when Focus ends, but the spread stays in Focus.
        discardIfBlankNew(focus)
        refreshCards()
        guard let index = model.cards.firstIndex(where: { $0.id == nextID }) else {
            onLeaveFocus?()
            panel?.makeFirstResponder(field)
            return
        }
        if model.selectedID != nil { model.selectedID = nextID }
        focusCard(index, clickFraction: .zero, isNew: false, caretAtEnd: true, arriving: offset)
    }

    /// Says something to VoiceOver that the screen shows without words.
    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The spread is closing with a card still in Focus.
    private func endFocusForClose() {
        guard let model, let focus = model.focus else { return }
        model.focus = nil
        model.leavingFocus = nil
        discardIfBlankNew(focus)
        if isEditable { model.replaceCards(currentCards()) }
    }

    /// - fromShoe: the card comes out of the shoe (a new sticky, or one opened from the peek).
    /// - isNew: left empty, it is discarded when Focus ends. Nil: the same as `fromShoe`.
    /// - duringDeal: the deal goes on around it; otherwise a running deal is finished first.
    /// - caretAtEnd: there was no click on the card's text to place the caret by.
    /// - arriving: it follows another sticky by Ctrl-Tab, and comes in from this far to the side.
    func focusCard(_ index: Int?, clickFraction: CGPoint, fromShoe: Bool = false, isNew: Bool? = nil,
                   duringDeal: Bool = false, caretAtEnd: Bool = false, arriving: CGFloat? = nil, requested: SpreadCard? = nil) {
        guard let model, model.focus == nil, let panel else { return }
        let slot = index.flatMap { model.cards.indices.contains($0) ? $0 : nil }
        guard let card = slot.map({ model.cards[$0] }) ?? requested,
              let id = UUID(uuidString: card.id), let drafts, let note = drafts.note(id) else { return }
        waitingFocus = nil
        if canUseFloatingNote?(id) == false {
            // Preserve a deliberate click on the pending note. A newer focus request replaces it,
            // and closing or changing the board invalidates the captured board model.
            waitingFocus = { [weak self, weak model] in
                guard let self, let model, self.model === model, model.focus == nil else { return }
                let slot = model.cards.firstIndex(where: { $0.id == id.uuidString })
                focusCard(slot, clickFraction: clickFraction, fromShoe: fromShoe,
                          isNew: isNew, caretAtEnd: caretAtEnd, arriving: arriving, requested: requested)
            }
            return
        }
        if !duringDeal { model.finishNow() }
        searchChosenForDictation = false
        #if DEBUG
        EditorCheck.beginFocusProbe(screen: panel.screen)
        #endif
        do {
            let document = try document(for: note, drafts: drafts)
            #if DEBUG
            EditorCheck.focusStage("document ready")
            #endif
            let side = model.layout.side
            // A new card starts small at the shoe, as a dealt card does (DESIGN.md 7.4 start state).
            let start = Motion.values.dealStartScale * side
            let shoe = model.shoeFinal.center
            let shoeFrame = CGRect(x: shoe.x - start / 2, y: shoe.y - start / 2, width: start, height: start)
            let frame = slot.map { slotFrame($0, in: model) } ?? shoeFrame
            let startFrame = fromShoe ? shoeFrame : nil
            let screenVisible = panel.screen?.visibleFrame ?? panel.frame
            let visible = CGRect(x: screenVisible.minX - panel.frame.minX, y: panel.frame.maxY - screenVisible.maxY,
                                 width: screenVisible.width, height: screenVisible.height)
            let width = FocusLayout.frame(screenSize: model.screenSize, visibleArea: visible,
                                          contentHeight: 0, metrics: Theme.focusMetrics).width
            // Measure the themed layout before motion starts, so snapshot and live editor share one destination.
            // Ink appearance does not affect these metrics; this temporary value is never persisted.
            document.contentHeight = EditorTextView.contentHeight(of: PasteNormalizer.normalize(document.text, dark: false),
                                                                  viewWidth: width)
            #if DEBUG
            EditorCheck.focusStage("initial height prepared")
            #endif
            let insertionIndex = caretAtEnd ? (note.plainText as NSString).length
                : CardTextHitTesting.insertionIndex(text: note.plainText, side: side, fraction: clickFraction)
            #if DEBUG
            EditorCheck.focusStage("source hit resolved")
            #endif
            model.focus = FocusModel(document: document, card: card, sourceFrame: frame,
                                     startFrame: startFrame, isNew: isNew ?? fromShoe,
                                     visibleArea: visible, screenSize: model.screenSize,
                                     insertionIndex: insertionIndex,
                                     reduced: Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion),
                                     arriving: arriving)
            onFocus?()
            let opensReminder = reminderWhenFocused == id
            reminderWhenFocused = nil
            if opensReminder {
                // Focus is installed before its SwiftUI host mounts. Let that finish before switching to the form.
                Task { @MainActor [weak self, weak model] in
                    guard let self, let model, self.model === model, model.focus?.document.id == id,
                          let note = self.drafts?.note(id) else { return }
                    self.showReminder(for: note, at: nil)
                }
            }
        } catch { NSApp.presentError(error) }
    }

    @discardableResult
    func leaveFocus() -> Bool {
        guard let model, let focus = model.focus, !focus.returning else { return true }
        endCaretSessionBeforeFocusEnds()
        guard focus.document.flush() else { return false }
        endReminderBar(bell: nil, animated: true, restoringKeyboard: false)
        if focus.isNew, drafts?.isBlank(focus.document.id) == true { return closeFocusNow() }
        // The card shows its edited text, and returns to wherever its slot is now.
        refreshCards()
        focus.onReturned = { [weak self, weak model, weak focus] in
            guard let self, let model, model.focus === focus else { return }
            model.focus = nil
            panel?.makeFirstResponder(field)
        }
        onLeaveFocus?()
        focus.returnToSlot()
        return true
    }

    /// Focus is ending while a caret session runs: every word shown goes in at the caret first (as the board closing
    /// does, R15), so the editor's flush stores them and none is lost. No toast.
    private func endCaretSessionBeforeFocusEnds() {
        guard session?.kind == .caret else { return }
        closeDictation()
    }

    @discardableResult
    func flushEditor() -> Bool {
        // A failed encode may outlive Focus after collect/screen changes. Quit must still see it.
        var succeeded = true
        for document in documents.values {
            if !document.flush() { succeeded = false }
        }
        return succeeded
    }

    func finishNow() { model?.finishNow(); model?.focus?.finishNow() }

    /// Hides the spread and keeps the window for the next opening.
    /// - orderingOut: false when the window is to fade away instead (the spread moves to another screen).
    func hide(orderingOut: Bool = true) {
        // The spread closing, for any reason, cancels the New Board name bar.
        finishBoardName(nil, restoringKeyboard: false)
        endReminderBar(bell: nil, animated: false, restoringKeyboard: false)
        reminderTimer?.cancel()
        reminderTimer = nil
        if model?.toast?.kind == .reminder { forgetToastUndo(model?.toast) }
        waitingFocus = nil
        guard isShowing else { return }
        closeDictation()
        _ = flushEditor()
        endFocusForClose()
        undoSteps.removeAll()
        stopWatchingEditorUndo()
        isClosing = true
        isShowing = false
        keyboardWaits = false
        model?.commandHeld = false
        panel?.dropPointerHints()
        if orderingOut { panel?.orderOut(nil) }
        model?.onFinished = nil
        model = nil
        field = nil
        isClosing = false
    }

    /// Releases every window (quit).
    func close() {
        hide()
        windows.values.forEach { $0.panel.close() }
        windows.removeAll()
        panel = nil
        host = nil
        blur = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // Only the window the spread shows in counts: a window fading on the screen the spread left gives up
        // the keyboard to the new one, and that is no reason to collect.
        guard !isClosing, notification.object as? NSWindow === panel else { return }
        // Command's numbers show only while the spread has the keyboard: its release would not reach this window.
        model?.commandHeld = false
        // The new key window is known only after this call returns.
        DispatchQueue.main.async { [weak self] in
            guard let self, isShowing, NSApp.keyWindow !== panel else { return }
            #if DEBUG
            // Tuning in the Motion Lab must not collect the spread it is tuning.
            if NSApp.keyWindow?.identifier == MotionLabWindow.identifier { return }
            if isFilming { return }
            #endif
            // The Reminders prompt takes the keyboard during the first Add: the board waits for it.
            if panel?.attachedSheet != nil || model?.focus?.document.textView?.enteringLink == true
                || addingReminder || tutorialColourPickerHasKeyboard?() == true { return }
            onRequestCollect?()
        }
    }

    private func fadeBlur(_ shown: Bool, _ seconds: Double) {
        guard let blur else { return }
        let target = shown ? Theme.backdropBlurOpacity(model?.backdropAppearance ?? .saved) : 0
        guard seconds > 0 else { blur.alphaValue = target; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            context.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
            blur.animator().alphaValue = target
        }
    }
}
