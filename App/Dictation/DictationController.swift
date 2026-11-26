import AppKit
import AVFAudio
import ZtickiesCore

/// One dictation session at a time: it tells `DictationFlow` what happened and carries out the actions the
/// flow returns, in order. It owns the speech engine, the audio source and the listening model.
///
/// The microphone opens only when the flow says `openMicrophone`, which it says only at the start of a
/// session with the microphone already allowed. The prompt itself comes from the flow too, never at a hold's
/// start (a Control-click must not ask).
@MainActor
final class DictationController {
    let listening = ListeningModel()
    /// The window that draws `listening`, made at launch (`attachWindow`). A controller made by a check with no
    /// window still runs; it only draws nothing.
    private(set) var window: ListeningWindowController?
    /// A session started or ended: the menu's line follows.
    var onChange: (() -> Void)?
    /// True from the start of listening until the sticky is saved or the session is dropped.
    var isDictating: Bool { flow.isRunning || deliveringToOtherApp }

    private weak var coordinator: OverlayCoordinator?
    private let storeAvailable: Bool
    /// The engine of the session under way, or of the last one: read from Settings at each start, so a session
    /// keeps the engine it began with.
    private var engineKind = Preferences.speechEngine
    private var flow = DictationController.makeFlow(limit: Motion.dictationLimit)
    #if DEBUG
    /// The engine's words as heard, before any spoken command is applied: a check names them when the saved
    /// text is not the expected one, so a misheard command reads apart from a formatting fault.
    private(set) var checkHeard = ""
    #endif
    /// Each session's number: work that finishes after its session ended sees a newer number and stops.
    private var session = 0
    private var mode: DictationFlow.Mode?
    private var engine: (any SpeechEngine)?
    private var source: (any AudioSource)?
    private var engineRunning = false
    /// `finishEngine` came while the engine was still getting ready.
    private var finishPending = false
    /// The engine was asked to finish, so the end of its words is a normal end, not a failure.
    private var finishAsked = false
    /// Apple reports availability asynchronously. Parakeet's readiness comes from its current model.
    private var appleReadiness: DictationFlow.Model?
    private var lastLoudness: TimeInterval = 0
    private var tickTimer: Timer?
    private var chipTimer: Timer?
    private var countdownTimer: Timer?
    /// With recorded keys, clicks and scrolls cancel; their count is read on this poll.
    private var clickPoll: Timer?
    private var clicksAtStart: UInt64 = 0
    private var wasDictating = false
    /// The words of the sticky just saved: an out sticky and the board's session show them after the save.
    private var savedText = ""
    /// The note just written by a new floating sticky or by its open text editor.
    private var savedNote: UUID?
    /// Every dictated sticky out over the other apps. A session with the board closed goes to one of them.
    let out: OutStickyController

    /// Where a session's words go, decided once at the start (open-board plan R1 and floating editor section 4.7).
    enum Target: Equatable {
        /// The board was open: the board's own session, of this kind, onto this sticky (the card kind; the sticky in
        /// Focus at the caret; the toolbar's new, unsaved sticky made at the hold, R17; nil on the glass).
        case onBoard(BoardDictation.Kind, note: UUID?)
        /// The board was closed, or the pointer on another screen: this out sticky under the pointer.
        case out(OutStickyController.ID)
        case outAddition(OutStickyController.ID, note: UUID)
        /// The floating editor and its selection were captured at the hold, before the microphone opened.
        case outCaret(note: UUID)
        case field
        case otherApp
    }

    /// The target of the session under way, or of the last one; nil before the first session.
    private(set) var target: Target?
    private var fieldTarget: FieldDictationTarget?
    private var fieldWasEdited = false
    private var otherAppTarget: Task<OtherAppDictation.Target?, Never>?
    private var optionReleaseInput: UInt64?
    private var offerTypingAccessAfterSession = false
    private var deliveringToOtherApp = false
    private var hideAfterDelivery: Bool?
    private var requestedSticky: OutStickyController.ID?
    /// Sampled when the flow accepts the start, before opening the audio device can move or delay the pointer.
    private var startPoint = CGPoint.zero
    /// True from the start of a board session until its `.hideListening`: the board waits for its end.
    private var boardRunning = false
    /// The hold ended or the menu or time limit stopped listening. A later press leaves the final words alone.
    private var released = false
    /// What the board session's save wrote, for its toast; nil when it wrote nothing.
    private var boardSave: SpreadWindowController.BoardSave?
    /// On the glass, the new sticky's place in My order, from the hold (plan R12); nil gives the front.
    private var boardPlacement: MoveTarget?
    /// A paragraph break can be inserted into an existing note, but cannot create a sticky on its own.
    private var emptyNewSticky = false
    /// The time limit's countdown began: the session's next step is the end of the limit.
    private var limitWarned = false
    /// The last session asked to save words and nothing was written: the save failed (its error was shown).
    private var lastSaveFailed = false

    init(coordinator: OverlayCoordinator?, storeAvailable: Bool) {
        self.coordinator = coordinator
        self.storeAvailable = storeAvailable
        out = OutStickyController(coordinator: coordinator)
        // The tutorial's dictation step names the microphone's state: it reads it here, as a hold does.
        coordinator?.tutorial.readMicrophone = { [weak self] in self?.microphoneStatus ?? MicrophoneCapture.status }
        coordinator?.endDictationForTermination = { [weak self] in self?.endForTermination() ?? true }
        // Its hint also says when the voice model is still getting ready. Reading it never loads the model.
        coordinator?.tutorial.readVoiceReady = { [weak self] in self?.voiceReady ?? true }
        coordinator?.tutorial.onVoiceModelGateChange = { [weak self] in self?.followVoiceModel() }
        let workspace = NSWorkspace.shared.notificationCenter
        // A press on an out sticky's drop during a menu session: nothing is saved.
        out.onDropCancel = { [weak self] in self?.cancelFromDrop() }
        out.consumeAdditionPress = { [weak self] in
            guard let self, flow.isRunning else { return false }
            switch target {
            case .outAddition, .outCaret:
                perform(flow.otherInput(includingMenu: true))
                return true
            default: return false
            }
        }
        out.caretRecognitionInFlight = { [weak self] in
            guard let self, flow.isRunning, case .outCaret = target else { return false }
            return true
        }
        out.onCaretEditingWillEnd = { [weak self] in
            guard let self, flow.isRunning, case .outCaret = target else { return true }
            // An outside click can give the other app the keyboard before the released audio produces a final word.
            // Keep this document and its selection until that word arrives.
            if released { return false }
            perform(flow.cancel())
            return true
        }
        out.onDictateMore = { [weak self] id in
            guard let self, !flow.isRunning, self.coordinator?.phase == .idle,
                  out.prepareForExplicitAddition() else { return }
            requestedSticky = id
            defer { requestedSticky = nil }
            begin(.menu)
        }
        // The board or the peek opens on any screen: every fresh out sticky goes up.
        coordinator?.onShow = { [weak self] in self?.out.boardOrPeekOpened() }
        // A click, key or scroll in the board while its session listens cancels it, whatever started it: the menu
        // too, which other input elsewhere never cancels (plan R8).
        coordinator?.onBoardDictationCancel = { [weak self] in
            guard let self else { return }
            perform(flow.cancel())
        }
        // The board is closing during its session: every word shown is saved now, onto its target (plan R15).
        coordinator?.onBoardClosing = { [weak self] in
            guard let self else { return }
            perform(flow.interrupted())
        }
        // Sleep, the lid, screens asleep, the screen locked, another user: stop at once, keep every word shown.
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(interrupt), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(interrupt),
                                                            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    }

    /// Makes the one listening window. Its drop cancels a menu session; its chip button opens the Microphone pane.
    func attachWindow() {
        guard window == nil else { return }
        window = ListeningWindowController(model: listening, cancel: { [weak self] in self?.cancelFromDrop() },
                                           openMicrophoneSettings: { [weak self] in self?.openMicrophoneSettings() })
    }

    private static func makeFlow(limit: TimeInterval) -> DictationFlow {
        DictationFlow(limit: limit, warning: min(Motion.dictationLimitWarning, limit), tail: Motion.dictationTail,
                      confirmWait: Motion.dictationConfirmWait)
    }

    // MARK: What starts and ends a session

    /// Each modifier releases or cancels only the session it started.
    func hold(_ event: ControlGesture.Event, modifier: DictateWith.Modifier = .control) {
        let heldMode: DictationFlow.Mode = modifier == .option ? .optionHold : .hold
        switch event {
        case .holdBegan: begin(heldMode)
        case .holdEnded:
            guard mode == heldMode, !deliveringToOtherApp else { return }
            let actions = flow.release(at: now)
            if heldMode == .optionHold {
                optionReleaseInput = ControlTapListener.otherInputCount()
                if coordinator?.tutorial.isRunning != true { offerTypingAccessAfterSession = true }
            }
            perform(actions)
            didRelease()
            if !isDictating, !actions.contains(.askMicrophone) { offerTypingAccess() }
        // Another key, click, scroll or modifier: the listener saw it, so it cancels.
        case .holdCancelled:
            if mode == heldMode { perform(flow.otherInput()) }
        case .doubleTap: break
        }
    }

    /// The recorded dictation keys went down.
    func keysDown() { begin(.keys) }
    func keysUp() {
        guard mode == .keys else { return }
        // A click or scroll since the last poll is still a cancellation.
        if clickPoll != nil, recordedKeysSawOtherInput { perform(flow.otherInput()) }
        perform(flow.release(at: now))
        didRelease()
    }

    /// "Dictate New Sticky", or "Stop and Save Sticky" while a session runs (whatever started it).
    func menuAction() {
        guard !deliveringToOtherApp else { return }
        if flow.isRunning {
            perform(flow.stop(at: now))
            didRelease()
        } else {
            begin(.menu)
        }
    }

    private func didRelease() {
        guard flow.isRunning, !released else { return }
        released = true
        if boardRunning { coordinator?.boardDictationReleased() }
    }

    /// A click on the listening drop: nothing is saved.
    func cancelFromDrop() { perform(flow.cancel()) }

    /// The pointer for the board's hit test at `.showListening`, in screen points (plan R1 and R22). Read from
    /// AppKit, never from SwiftUI hover.
    private var sessionPointer: CGPoint {
        #if DEBUG
        if let checkPointer { return checkPointer }
        if let pointer = out.checkPointer { return pointer }
        #endif
        return NSEvent.mouseLocation
    }

    /// The button on the "Microphone is off" chip.
    func openMicrophoneSettings() { NSWorkspace.shared.open(MicrophoneCapture.settingsURL) }

    func followSettings() {
        out.followDictationSetting(Preferences.dictation)
        if !Preferences.dictation || (mode == .keys && Preferences.dictateWith != .keys) {
            perform(flow.cancel())
        }
        followVoiceModel()
        if appleReadiness == nil { refreshAppleReadiness() }
    }

    @objc private func interrupt() {
        optionReleaseInput = nil
        otherAppTarget?.cancel()
        offerTypingAccessAfterSession = false
        perform(flow.interrupted())
        // Finish the live editor only after its last visible words have reached the original note.
        out.sleptOrLocked()
    }

    @objc private func woke() {
        ParakeetModel.checkAfterWake()
        refreshAppleReadiness()
    }

    /// Quit, logout or restart: a running session ends as at sleep, so every word shown is saved where it was
    /// going. False when those words could not be saved: the quit is then cancelled, and the words stay.
    private func endForTermination() -> Bool {
        // Wait until the helper reports delivery or the words have been saved as a sticky.
        guard !deliveringToOtherApp else { return false }
        guard flow.isRunning || listening.heldChip != nil else { return true }
        lastSaveFailed = false
        interrupt()
        return !lastSaveFailed
    }

    private func begin(_ mode: DictationFlow.Mode) {
        guard Preferences.dictation, !isDictating else { return }
        let focused = mode == .menu ? nil : FieldDictationTarget.focusedControl()
        let canUseField = focused.map { !($0.field is NSSecureTextField) && !$0.editor.hasMarkedText() } ?? false
        if focused != nil, !canUseField, mode != .optionHold { return }
        let controlTarget: FieldDictationTarget? = focused.flatMap { control in
            !canUseField || coordinator?.allowsFieldDictation(in: control.field) == false ? nil
                : FieldDictationTarget.capture(field: control.field, editor: control.editor)
        }
        let field = controlTarget ?? (mode == .optionHold ? FieldDictationTarget.captureNoteEditor() : nil)
        let kind = Preferences.speechEngine
        let actions = flow.begin(mode: mode, microphone: microphoneStatus, model: modelReadiness(kind) ?? .ready,
                                 store: storeAvailable || field != nil, at: now)
        guard !actions.isEmpty else { return }
        engineKind = kind
        listening.engineKind = kind
        self.mode = mode
        if actions.contains(.askMicrophone) || actions.contains(.showHeldChip(.microphoneNotAsked)) {
            listening.readyWay = switch mode {
            case .hold: .hold(.control)
            case .optionHold: .hold(.option)
            case .keys: .keys(DictateKeys.recorded)
            case .menu: .menu
            }
        }
        if flow.isRunning {
            startPoint = sessionPointer
            released = false
            fieldTarget = field
            target = field == nil ? nil : .field
            if mode == .optionHold, field == nil {
                target = .otherApp
                // A non-activating Ztickies panel can have the keyboard while another app is still frontmost.
                if focused == nil, NSApp.keyWindow?.isKeyWindow != true,
                   coordinator?.tutorial.isRunning != true { captureOtherApp() }
            } else if field == nil, mode != .menu, coordinator?.isBoardOpen == false, let note = out.activeEditingNote {
                // Anchor the selection at the same instant as the pointer. Opening the input device can take time.
                guard out.beginCaretDictation(note: note) else {
                    perform(flow.cancel())
                    return
                }
                target = .outCaret(note: note)
            }
            listening.dropCancels = mode == .menu
        }
        perform(actions)
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private var microphoneStatus: DictationFlow.Microphone {
        #if DEBUG
        if let checkMicrophone { return checkMicrophone }
        #endif
        return MicrophoneCapture.status
    }

    private var voiceReady: Bool {
        !Preferences.dictation || flow.isRunning || modelReadiness(Preferences.speechEngine) != .warming
    }

    private func modelReadiness(_ kind: SpeechEngineKind) -> DictationFlow.Model? {
        #if DEBUG
        if let checkReadinessOverride { return checkReadinessOverride }
        #endif
        return kind == .apple ? appleReadiness : ParakeetModel.for(kind).readiness()
    }

    private func followVoiceModel(asked: Bool = false) {
        let kind = Preferences.speechEngine
        let selected = Preferences.dictation && kind != .apple ? kind : nil
        let tutorialAllowsLoad = asked || coordinator?.tutorial.holdsBackVoiceModel != true
        #if DEBUG
        let mayLoad = tutorialAllowsLoad && (!Preferences.isolated || checkWarmsUp)
        #else
        let mayLoad = tutorialAllowsLoad
        #endif
        ParakeetModel.followSelection(selected, mayLoad: mayLoad) { [weak self] in
            self?.coordinator?.tutorial.refreshMicrophone()
        }
    }

    private func refreshAppleReadiness() {
        guard Preferences.dictation, Preferences.speechEngine == .apple else { return }
        Task { [weak self] in
            let model = await AppleSpeechEngine().readiness()
            self?.appleReadiness = model
            self?.coordinator?.tutorial.refreshMicrophone()
        }
    }

    // MARK: Carrying out the flow's actions

    private func perform(_ actions: [DictationFlow.Action]) {
        let id = session
        for action in actions {
            // A synchronous callback (e.g. the editor resigning during microphone startup) can finish these actions.
            guard id == session else { break }
            carry(action)
        }
        scheduleTick()
        if wasDictating != isDictating {
            wasDictating = isDictating
            onChange?()
            coordinator?.dictationStateChanged()
        }
    }

    private func carry(_ action: DictationFlow.Action) {
        switch action {
        case .openMicrophone: openSource()
        case .stopMicrophone:
            source?.stop()
            stopClickPoll()
        case .startEngine: startEngine()
        case .finishEngine:
            listening.processing = true
            announce(ListeningView.processingLabel)
            finishAsked = true
            if engineRunning, let engine { Task { await engine.finish() } } else { finishPending = true }
        case .cancelEngine:
            engine?.cancel()
            engine = nil
            engineRunning = false
        case .showListening:
            let point = startPoint
            let wasIdle = coordinator?.phase == .idle
            let hold: SpreadWindowController.DictationHold?
            if target == .field || target == .otherApp {
                hold = nil
            } else {
                coordinator?.makeRoomForListening()
                // Without a chosen text field, an open board uses the pointer to decide where the words go.
                hold = coordinator?.isBoardOpen == true ? coordinator?.boardDictationTarget(at: point) : nil
            }
            moveIndicatorToSessionScreen()
            listening.heardSound = false
            listening.confirmed = ""
            listening.provisional = ""
            listening.loudness = 0
            listening.secondsLeft = nil
            listening.chip = nil
            listening.colorIndex = Preferences.newColorIndex
            listening.tilt = Theme.listeningSlipTilt * Preferences.loosePaper.tiltFactor
            listening.stage = .arriving
            savedNote = nil
            fieldWasEdited = false
            boardSave = nil
            boardPlacement = nil
            emptyNewSticky = false
            limitWarned = false
            // The board decides the path, once (planner's call 2). Closed, the pointer on another screen (plan R5), or
            // a board hold with no sticky to take the words (a card or a Focus with no note id: not seen): an out
            // sticky under the pointer, made after the fields above are reset, since it reads the colour and the tilt.
            if target == .field || target == .otherApp {
                listening.place = .editor
                announce("Listening, text field")
            } else if case let .outCaret(note) = target {
                listening.place = .editor
                announce("Listening, on \(firstLine(of: note))")
            } else if let hold, let board = Self.boardTarget(of: hold) {
                // Onto the end of the card under the pointer (plan task 12), a new sticky that hangs under the
                // pointer on the glass (task 13), a new sticky dealt from the toolbar (task 14), or in at the caret of
                // the sticky in Focus (task 19): no slip at the top and no out sticky. The board draws the drop, the
                // paper and the live words, from this same listening model; at the caret the editor shows the words.
                listening.place = .top
                listening.stage = .hidden
                target = board
                boardPlacement = hold.placement
                boardRunning = true
                let draft = coordinator?.beginBoardDictation(hold, session: listening)
                // The toolbar's card is an unsaved draft made by the board at the hold (R17): the words go into it.
                if case .onBoard(.toolbar, _) = board { target = .onBoard(.toolbar, note: draft) }
                if case .onBoard(let kind, let note?) = board, kind == .card || kind == .caret {
                    announce("Listening, on \(firstLine(of: note))")
                } else {
                    announce("Listening, new sticky")
                }
            } else {
                listening.place = .pointer
                if wasIdle, mode != .menu || requestedSticky != nil,
                   let sticky = out.beginAddition(at: point, chosen: requestedSticky, session: listening) {
                    target = .outAddition(sticky.id, note: sticky.note)
                    announce("Listening, on \(firstLine(of: sticky.note))")
                } else {
                    target = .out(out.arrive(session: listening, at: point))
                    announce("Listening, new sticky")
                }
            }
        case .hideListening(let requestedSave):
            if deliveringToOtherApp {
                hideAfterDelivery = requestedSave
                return
            }
            let saved = requestedSave && !emptyNewSticky
            listening.processing = false
            listening.loudness = 0
            listening.secondsLeft = nil
            let written = boardSave != nil || savedNote != nil
            // Words with nothing written: the save failed. No words (or only spaces) is not a failure.
            lastSaveFailed = target != .field && saved && !written && !savedText.allSatisfy(\.isWhitespace)
            announce(ListeningView.stopped(saved: saved && (written || fieldWasEdited),
                                           words: !listening.confirmed.isEmpty || !listening.provisional.isEmpty))
            if target == .field || target == .otherApp {
                listening.stage = .hidden
            } else if case .out(let id) = target {
                // A chip ("Dictation stopped.") does not send the sticky up: the chip is at the top-centre
                // (planner's call 21).
                if saved, let note = savedNote {
                    out.saved(id, note: note, text: savedText)
                } else if saved {
                    // The save threw (the error was shown): the words stay on screen a while, so they can be
                    // said or typed again.
                    out.saveFailed(id, text: savedText)
                } else {
                    out.cancelled(id)
                }
                listening.stage = .hidden
            } else if case .outCaret = target {
                // Cancel or silence restores the selected text. A commit already ended the live replacement.
                out.cancelCaretWords()
                listening.stage = .hidden
            } else if case let .outAddition(id, note) = target {
                out.endAddition(id, note: note, saved: boardSave, failedWords: saved && !written ? savedText : nil)
                listening.stage = .hidden
            } else if case .onBoard = target {
                finishBoardSession(saved: saved)
            }
            // The one place a dictation is known saved and written to a sticky, whatever its target. A cancel,
            // silence, a whitespace-only session or a failed save does not get here with both true.
            if saved && written { coordinator?.dictationSaved() }
            endSession()
            offerTypingAccess()
        case .askMicrophone:
            Task { [weak self] in
                let granted = await self?.requestMicrophone() ?? false
                guard let self else { return }
                perform(flow.microphoneAnswered(granted))
                // The Mac's prompt was answered: the tutorial's hint names the new state.
                coordinator?.dictationStateChanged()
                offerTypingAccess()
            }
        case .showHeldChip(let chip):
            chipTimer?.invalidate()
            chipTimer = nil
            listening.chip = nil
            window?.moveToPointer(sessionPointer)
            listening.heldChip = chip
            if mode == .keys { startClickPoll() }
            sayChip(chip)
        case .hideHeldChip:
            listening.heldChip = nil
            mode = nil
            stopClickPoll()
        case .chip(let chip):
            // A chip with no drop up shows on the pointer's screen; with the drop, under it where it is.
            if listening.stage == .hidden, fieldTarget == nil { window?.moveToPointerScreen() }
            listening.chip = chip
            sayChip(chip)
            chipTimer?.invalidate()
            chipTimer = after(Motion.dictationChip) { [weak self] in self?.listening.chip = nil }
        case .countdown:
            limitWarned = true
            startCountdown()
            // The time-limit warning, in one line, as the ring starts.
            announce("\(Int(flow.warning.rounded())) seconds left")
        case .save(let text):
            savedText = text
            if target == .field {
                fieldWasEdited = fieldTarget?.insert(text) == true
                guard !fieldWasEdited else { return }
                if mode == .optionHold { saveOptionFallback(text) }
                else { carry(.chip(.fieldChanged)) }
                return
            }
            if target == .otherApp {
                deliverOptionText(text)
                return
            }
            if text.allSatisfy(\.isWhitespace) {
                switch target {
                case .onBoard(.card, _), .onBoard(.caret, _), .outCaret, .outAddition: break
                default:
                    emptyNewSticky = true
                    return
                }
            }
            if case .onBoard(let kind, let note) = target, boardRunning {
                if kind == .card, let note {
                    // Onto the end of the card's note, as a normal edit (plan R10, R11); a sticky marked Done
                    // gives a new one at the front (R14).
                    boardSave = coordinator?.addDictated(text, to: note)
                } else if kind == .caret, let note {
                    // In at the caret of the sticky in Focus, as one edit through its editor (plan R18); a Focus
                    // that has gone gives a new sticky at the front, so no word is lost.
                    boardSave = coordinator?.addDictatedAtCaret(text, of: note)
                } else if kind == .toolbar, let note {
                    // Into the toolbar's draft, made at the hold, where it already sits (R17): its first write.
                    boardSave = coordinator?.saveDictated(text, into: note)
                } else {
                    // A new sticky from the glass, with the place worked out at the hold (R12). The board shows it
                    // when its paper slides in.
                    boardSave = coordinator?.saveDictated(text, placement: boardPlacement)
                }
            } else if case let .outCaret(note) = target {
                if out.commitCaretWords(text, note: note) { savedNote = note }
            } else if case .outAddition(_, let note) = target {
                boardSave = coordinator?.addDictated(text, toFloatingNote: note)
            } else {
                // An out sticky shows this note.
                savedNote = coordinator?.saveDictated(text)
            }
        case .discard: break
        }
    }

    private func deliverOptionText(_ text: String) {
        guard !text.allSatisfy(\.isWhitespace) else { return }
        #if DEBUG
        if Preferences.isolated {
            fieldWasEdited = checkInsertOtherApp?(text) ?? false
            if !fieldWasEdited { saveOptionFallback(text) }
            return
        }
        #endif
        guard let otherAppTarget, let inputAtRelease = optionReleaseInput else {
            saveOptionFallback(text)
            return
        }
        deliveringToOtherApp = true
        Task { @MainActor in
            if let destination = await otherAppTarget.value, optionReleaseInput == inputAtRelease,
               ControlTapListener.otherInputCount() == inputAtRelease, NSApp.keyWindow?.isKeyWindow != true {
                fieldWasEdited = await destination.insert(text)
            }
            deliveringToOtherApp = false
            if !fieldWasEdited { saveOptionFallback(text) }
            if let saved = hideAfterDelivery {
                hideAfterDelivery = nil
                perform([.hideListening(saved: saved)])
            }
        }
    }

    private func captureOtherApp() {
        #if DEBUG
        if Preferences.isolated { return }
        #endif
        let app = NSWorkspace.shared.frontmostApplication
        otherAppTarget = Task { @MainActor in await OtherAppDictation.capture(in: app) }
    }

    private func saveOptionFallback(_ text: String) {
        guard !text.allSatisfy(\.isWhitespace) else { return }
        listening.place = .pointer
        target = .out(out.arrive(session: listening, at: startPoint))
        savedNote = coordinator?.saveDictated(text)
    }

    private func offerTypingAccess() {
        guard offerTypingAccessAfterSession else { return }
        offerTypingAccessAfterSession = false
        #if DEBUG
        if Preferences.isolated { return }
        #endif
        // Let the completed dictation finish before an explanation takes keyboard focus.
        Task { @MainActor in await OtherAppDictation.offerAccess() }
    }

    private func moveIndicatorToSessionScreen() {
        switch target {
        case .field, .outCaret:
            if let screen = NSApp.keyWindow?.screen {
                window?.moveAboveEditor(on: screen)
                return
            }
        default: break
        }
        window?.moveToPointerScreen()
    }

    /// The board session's end, from `.hideListening`: the board shows the tick and the toast, keeps the words for
    /// the keep time after a failed save, or lets them go (plan R24). The words stay in `listening` until the next
    /// session, so the card still shows them, all in full ink, during the hold after the save.
    private func finishBoardSession(saved: Bool) {
        guard boardRunning else { return }
        boardRunning = false
        if saved {
            listening.confirmed = savedText
            listening.provisional = ""
            if let boardSave { coordinator?.boardDictationSaved(boardSave) } else { coordinator?.boardDictationFailed() }
        } else if released || saved {
            coordinator?.boardDictationNothingHeard()
        } else {
            coordinator?.boardDictationCancelled()
        }
        listening.stage = .hidden
    }

    /// The board's own session for this hold, or nil when the hold keeps another path: a card with its sticky, the
    /// glass, the toolbar (plan tasks 12 to 14) and the caret of the sticky in Focus (task 19); `.elsewhere` gives an
    /// out sticky. The toolbar's sticky is made by the board at the hold, so its note comes later.
    private static func boardTarget(of hold: SpreadWindowController.DictationHold) -> Target? {
        switch hold.kind {
        case .card: hold.noteID.map { .onBoard(.card, note: $0) }
        case .glass: .onBoard(.glass, note: nil)
        case .toolbar: .onBoard(.toolbar, note: nil)
        case .caret: hold.noteID.map { .onBoard(.caret, note: $0) }
        case .elsewhere: nil
        }
    }

    /// The first line of the sticky's text, for VoiceOver's "Listening, on …" (plan R20).
    private func firstLine(of note: UUID) -> String {
        let text = coordinator?.dictatedNote(note)?.plainText ?? ""
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return line.isEmpty ? "a sticky" : line
    }

    private func openSource() {
        let source: any AudioSource
        #if DEBUG
        if let checkMakeSource {
            source = checkMakeSource()
        } else if Preferences.isolated {
            // A check with made-up notes never opens the real microphone.
            failLater()
            return
        } else {
            source = MicrophoneCapture.microphone()
        }
        #else
        source = MicrophoneCapture.microphone()
        #endif
        let id = session
        source.onBuffer = { [weak self] buffer in
            guard let self, id == session else { return }
            engine?.feed(buffer)
        }
        source.onLoudness = { [weak self] level in
            guard let self, id == session else { return }
            showLoudness(level)
        }
        source.onInterrupted = { [weak self] in
            guard let self, id == session else { return }
            perform(flow.interrupted())
        }
        self.source = source
        do { try source.start() } catch {
            failLater()
            return
        }
        if mode == .keys { startClickPoll() }
    }

    /// The audio could not start. Reported after the actions in hand are carried out, so they do not act on
    /// a session that has already ended.
    private func failLater() {
        let id = session
        Task { [weak self] in
            guard let self, id == session else { return }
            perform(flow.engineFailed())
        }
    }

    private func startEngine() {
        let engine = SpeechEngines.make(engineKind)
        self.engine = engine
        let id = session
        Task { [weak self] in
            do {
                let format = try await engine.prepare()
                guard let self, id == session, self.engine === engine else { engine.cancel(); return }
                let transcripts = try engine.start()
                engineRunning = true
                if listening.stage == .arriving { listening.stage = .listening }
                // The audio held since the hold began goes first, in order. The microphone hands its held
                // buffers to the engine before `deliver` returns.
                source?.deliver(in: format)
                // Only now does the engine's wait count the held recording (ruling 11): an engine that starts
                // after the release gets a wait for all of it, not the 0.6 s of an engine that heard nothing.
                perform(flow.engineStarted(at: now, wait: engine.lastWordsWait))
                read(transcripts, session: id)
                if finishPending {
                    finishPending = false
                    await engine.finish()
                }
            } catch {
                guard let self, id == session else { return }
                perform(flow.engineFailed())
            }
        }
    }

    private func read(_ transcripts: AsyncStream<Transcript>, session id: Int) {
        Task { [weak self] in
            for await transcript in transcripts {
                guard let self, id == session else { return }
                let previous = flow.text
                switch transcript {
                case .segment(let text, let final): perform(flow.words(text, final: final))
                case .live(let confirmed, let provisional): flow.liveWords(confirmed: confirmed, provisional: provisional)
                case .whole(let text): perform(flow.wholeText(text))
                }
                guard previous.confirmed != flow.text.confirmed || previous.provisional != flow.text.provisional else { continue }
                // A paper shows the formatting the save will apply (a spoken "new paragraph" breaks the line at
                // once, in place of the two words). Display only: the save formats the finished transcript itself.
                let live = SpokenFormatting.live(confirmed: flow.text.confirmed, provisional: flow.text.provisional)
                #if DEBUG
                checkHeard = flow.text.shown
                #endif
                listening.confirmed = live.confirmed
                listening.provisional = live.provisional
                if !flow.text.shown.isEmpty { listening.heardSound = true }
                // At the caret the words show in the editor itself, not in a SwiftUI view that reads the model.
                // They stay as spoken until the save: the caret's own rules place a list or a break there.
                if case .onBoard(.caret, _) = target, boardRunning {
                    coordinator?.boardDictationWords(confirmed: flow.text.confirmed, provisional: flow.text.provisional)
                } else if case .outCaret = target {
                    out.showCaretWords(confirmed: flow.text.confirmed, provisional: flow.text.provisional)
                }
            }
            guard let self, id == session else { return }
            perform(finishAsked ? flow.engineFinished() : flow.engineFailed())
        }
    }

    /// The flow ended the session: everything of it is let go, and late callbacks find a newer number.
    private func endSession() {
        session += 1
        source?.stop()
        source = nil
        engine?.cancel()
        engine = nil
        engineRunning = false
        finishPending = false
        finishAsked = false
        mode = nil
        fieldTarget = nil
        otherAppTarget?.cancel()
        otherAppTarget = nil
        optionReleaseInput = nil
        listening.dropCancels = false
        stopClickPoll()
        countdownTimer?.invalidate()
        countdownTimer = nil
        refreshAppleReadiness()
        if case .outCaret = target { out.finishDeferredCaretEdit() }
    }

    private func requestMicrophone() async -> Bool {
        #if DEBUG
        // A check never shows the Mac's prompt.
        if Preferences.isolated {
            checkMicrophoneRequests += 1
            return checkMicrophoneAnswer
        }
        #endif
        return await MicrophoneCapture.request()
    }

    // MARK: Time

    private func scheduleTick() {
        tickTimer?.invalidate()
        tickTimer = nil
        guard let next = flow.nextTick else { return }
        tickTimer = after(max(0, next - now)) { [weak self] in
            guard let self else { return }
            // After the countdown the next step that moves the flow on is the end of the time limit: the board
            // session is let go then, as at a release (plan R8).
            let warned = limitWarned, before = flow.nextTick
            // The engine says how long its last words may take, from the audio it heard (ruling 9).
            perform(flow.tick(at: now, wait: engine?.lastWordsWait))
            if warned, flow.nextTick != before { didRelease() }
        }
    }

    private func startCountdown() {
        guard let next = flow.nextTick else { return }
        let end = next
        listening.secondsLeft = Int((end - now).rounded(.up))
        countdownTimer?.invalidate()
        let timer = Timer(timeInterval: Motion.dictationRingStep, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let left = Int((end - self.now).rounded(.up))
                self.listening.secondsLeft = self.flow.isRunning && left > 0 ? left : nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    private func after(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { body() } }
        // `.common`, so the session still ends on time while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func showLoudness(_ level: Double) {
        let time = now
        let step = lastLoudness == 0 ? Motion.dictationInputPoll : min(1, time - lastLoudness)
        lastLoudness = time
        listening.loudness = Loudness.smoothed(listening.loudness, toward: level, after: step,
                                               rise: Motion.dictationLoudnessRise, fall: Motion.dictationLoudnessFall)
        if listening.loudness >= Theme.listeningSoundFloor { listening.heardSound = true }
    }

    /// With recorded keys only clicks and scrolls cancel: the held keys' own auto-repeat raises the key count.
    private var recordedKeysSawOtherInput: Bool { recordedKeysInputCount != clicksAtStart }

    private var recordedKeysInputCount: UInt64 {
        #if DEBUG
        if let checkRecordedKeysInputCount { return checkRecordedKeysInputCount }
        #endif
        return ControlTapListener.otherInputCount(keys: false)
    }

    private func startClickPoll() {
        clicksAtStart = recordedKeysInputCount
        let timer = Timer(timeInterval: Motion.dictationInputPoll, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.recordedKeysSawOtherInput else { return }
                self.perform(self.flow.otherInput())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        clickPoll = timer
    }

    private func stopClickPoll() {
        clickPoll?.invalidate()
        clickPoll = nil
    }

    private func sayChip(_ chip: DictationFlow.Chip) {
        // The listening window is never key: VoiceOver hears the chip's own words.
        announce(chip.text(engine: listening.engineKind, way: listening.readyWay))
        // A hold that finds the model getting ready can also start its warm-up (ruling 12).
        if chip == .modelWarming { followVoiceModel(asked: true) }
    }

    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    #if DEBUG
    // MARK: Check hooks

    /// The microphone as the check pretends it is; nil reads the Mac.
    var checkMicrophone: DictationFlow.Microphone?
    /// The answer a check gives to the microphone prompt, which is never shown under a check.
    var checkMicrophoneAnswer = false
    private(set) var checkMicrophoneRequests = 0
    /// The made-up click and scroll count for the recorded shortcut. Nil reads the Mac.
    var checkRecordedKeysInputCount: UInt64?
    /// Makes the audio source in place of the microphone.
    var checkMakeSource: (() -> any AudioSource)?
    /// The source of the session under way.
    var checkSource: (any AudioSource)? { source }
    var checkReadiness: DictationFlow.Model? { modelReadiness(Preferences.speechEngine) }
    private var checkReadinessOverride: DictationFlow.Model?
    /// Where the pointer is for the board's hit test, in screen points, as the check or the film says; nil reads
    /// the real pointer (plan R22).
    var checkPointer: CGPoint?
    var checkInsertOtherApp: ((String) -> Bool)?
    /// Starts the ordinary model lifecycle when a check needs to exercise it.
    var checkWarmsUp = false
    /// Pretends the chosen engine's model reads `model`, as if it had just been read; the tutorial's hint follows.
    func checkSetReadiness(_ model: DictationFlow.Model?) {
        checkReadinessOverride = model
        coordinator?.tutorial.refreshMicrophone()
    }

    /// A shorter limit for the check, taken when no session runs.
    func checkSetLimit(_ seconds: TimeInterval) {
        guard !flow.isRunning else { return }
        flow = Self.makeFlow(limit: seconds)
    }

    #endif
}
