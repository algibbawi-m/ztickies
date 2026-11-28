import AppKit
import SwiftUI
import ZtickiesCore

/// Every sticky out over the other apps (docs/plans/2026-11-17-dictated-sticky-stays.md 4 and 5;
/// docs/plans/2026-11-18-sticky-stays-step-1.md, task 10). `OutStickies` decides; this carries out its actions
/// with one panel per sticky and the flight panels. Owned by `DictationController`.
@MainActor
final class OutStickyController: NSObject {
    typealias ID = OutStickies.ID

    /// A press on the drop of a menu session's sticky: the session is cancelled.
    var onDropCancel: (() -> Void)?
    var onDictateMore: ((ID) -> Void)?
    /// True when an addition consumes a press, including while its released words are being saved.
    var consumeAdditionPress: (() -> Bool)?
    /// `anyOut` changed: the menu shows or hides "Put Away Stickies".
    var onChange: (() -> Void)?
    /// During final recognition the editor stays alive until its original note is saved.
    var onCaretEditingWillEnd: (() -> Bool)?
    var caretRecognitionInFlight: (() -> Bool)?
    /// Retained independently of the display's window collection. A released sentence can finish
    /// saving into its original document even if its display is unplugged in the meantime.
    private var editingWindow: OutStickyWindowController?
    private var editingID: ID? { editingWindow?.model.id }
    private var endingEdit = false
    private var deferredEnd = false

    /// The places that take clicks changed, in global points: the pointer monitor reports the pointer there.
    var onFramesChanged: (([CGRect]) -> Void)?
    /// `watchesPresses` changed.
    var onWatchesPressesChanged: ((Bool) -> Void)?
    /// A flight or a floating editor holding the keyboard needs mouse-down delivery.
    private(set) var watchesPresses = false

    /// Some sticky is fresh, staying or carried.
    var anyOut: Bool { rule.anyOut }

    private weak var coordinator: OverlayCoordinator?
    private var rule = OutStickyController.makeRule()
    private var windows: [ID: OutStickyWindowController] = [:]
    /// Cancelled panels waiting for their drop and paper to go.
    private var leaving: [OutStickyWindowController] = []
    /// Panels whose save failed: the words stay on screen for the keep time, passive, then go as a cancel does.
    /// Out of the rules already; the screen each is on, so a screen that goes takes it at once.
    private var lingering: [(window: OutStickyWindowController, screen: UInt32?)] = []
    /// The drop's flight down of each sticky, until it lands: a cancel ends it.
    private var downFlights: [ID: FlightWindowController.Token] = [:]
    /// The flight panels (the check reads `flights.checkMade`).
    let flights = FlightWindowController()
    /// The fresh clock's poll: runs only while a sticky is fresh.
    private var poll: Timer?
    /// Presses and scrolls our own panels saw: taken off the other-input count (planner's call 8).
    private var ownInput: UInt64 = 0
    /// Where the pointer monitor last saw the pointer.
    private var lastPointer: CGPoint?
    private var frames: [CGRect] = []
    private var wasOut = false
    private var notesOut: Set<UUID> = []
    private var pendingPlacements: [KeptStickyPlacement]
    private var lastSavedPlacements: [KeptStickyPlacement]
    private var applyingLaunchChoice = false
    /// A press on a paper, until its button comes up.
    private var held: Hold?
    /// Runs only while a sticky is carried: the swing dies away when the pointer stops.
    private var dragTimer: Timer?
    private var toastTimers: [ID: Timer] = [:]
    private struct AdditionUndo {
        let note: UUID
        let before, after: Data
        let deadline: TimeInterval
        let timer: Timer
    }
    private var additions: [ID: AdditionUndo] = [:]
    private var failedAdditionExpiry: [ID: Task<Void, Never>] = [:]
    /// One-shot waits (a cancel's retract, a Reduce Motion fade).
    private var waits: [Int: Timer] = [:]
    private var lastWait = 0

    private struct Hold {
        let id: ID
        let press: CGPoint
        let origin: CGPoint
        var carrying = false
        var last: CGPoint
        var lastTime: TimeInterval
        var lastMove: TimeInterval
        /// Horizontal speed in points per second, lightly smoothed (`Motion.carrySpeedShare`).
        var speed: Double = 0
    }

    init(coordinator: OverlayCoordinator?) {
        self.coordinator = coordinator
        let saved = Preferences.keptStickyPlacements
        pendingPlacements = saved
        lastSavedPlacements = saved
        super.init()
        coordinator?.finishFloatingEditor = { [weak self] in
            guard let self else { return true }
            // The board can take the keyboard as soon as the hold is released. Only the
            // original note's document must wait for its final words.
            return finishEditing() || deferredEnd
        }
        coordinator?.canUseFloatingNote = { [weak self] note in
            guard let self, editingWindow?.document?.id == note else { return true }
            return finishEditing(yieldKeyboard: false)
        }
        coordinator?.floatingRecognitionInFlight = { [weak self] in self?.caretRecognitionInFlight?() == true }
        coordinator?.onNewFloatingSticky = { [weak self] point, screen, viaShortcut in
            self?.makeNewSticky(at: point, on: screen, viaShortcut: viaShortcut)
        }
        coordinator?.onKeepOnScreen = { [weak self] note, anchor, screen in
            self?.bringOut(note, from: anchor, on: screen)
        }
        coordinator?.onPutAwayFromScreen = { [weak self] note in
            guard let self, let sticky = rule.stickies.first(where: { $0.note == note && $0.phase == .staying }) else { return }
            putAway(sticky.id)
        }
        // DictationController handles sleep and lock: it saves the words already shown
        // before ending the editor and putting fresh floating papers away.
        NotificationCenter.default.addObserver(self, selector: #selector(screensDidChange),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // The app quits: a paper whose save failed goes with it at once.
        NotificationCenter.default.addObserver(self, selector: #selector(willTerminate),
                                               name: NSApplication.willTerminateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    private static func makeRule(keep: TimeInterval = Motion.dictationKeep,
                                 quiet: TimeInterval = Motion.dictationBackToWorkAfter) -> OutStickies {
        OutStickies(keep: keep, grace: Motion.dictationKeepGrace, quiet: quiet, backToWork: Motion.dictationBackToWork)
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduced: Bool { Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }

    /// The card stays on the board. The second view uses the same note, editor and foot as dictated paper.
    private func bringOut(_ note: Note, from anchor: KeepOnScreenAnchor, on screen: NSScreen) {
        finishFlights()
        let seed: CGRect = switch anchor {
        case .card(let frame): frame
        case .release(let point):
            // Give the panel room for the longest preview. Its measured paper is centred below.
            CGRect(x: point.x, y: screen.visibleFrame.maxY, width: 0, height: 0)
        }
        let placement = OutStickyGeometry.keptAtCard(seed, visible: screen.visibleFrame, metrics: Theme.outStickyMetrics)
        bringOut(note, at: placement, on: screen, movingNear: anchor)
        refreshFromMouse()
    }

    @discardableResult
    private func bringOut(_ note: Note, at placement: OutStickyGeometry.Placement, on screen: NSScreen,
                          movingNear anchor: KeepOnScreenAnchor? = nil) -> ID {
        let result = rule.bringOut(note: note.id, on: ScreenResolver.id(of: screen))
        if windows[result.id] == nil {
            let model = OutStickyModel(id: result.id, phase: .staying, session: nil,
                                       colorIndex: Preferences.shownIndex(of: note),
                                       tilt: Preferences.loosePaper.drawn(note.details.lean).tiltDegrees,
                                       placement: placement)
            model.text = note.plainText
            let window = makeWindow(model, visible: screen.visibleFrame, scope: .oneSpace)
            if case .release(let point) = anchor {
                centrePaper(window, at: point, on: screen)
                model.onFirstPreview = { [weak self, weak window] in
                    guard let self, let window else { return }
                    centrePaper(window, at: point, on: screen)
                    saveKeptPlacements()
                    reportKeptPaper(window.model.id)
                }
            }
            window.show()
        }
        perform(result.actions, moveTo: anchor)
        reportKeptPaper(result.id)
        return result.id
    }

    /// The shortcut counts as an intentional edit, so the paper starts out with its editor open.
    private func makeNewSticky(at point: CGPoint, on screen: NSScreen, viaShortcut: Bool) {
        guard let coordinator, finishEditing(), let note = coordinator.newFloatingDraft() else { return }
        finishFlights()
        let id = bringOut(note, at: Self.birthPlacement(at: point, on: screen), on: screen)
        edit(id, at: nil)
        if editingID == id {
            if viaShortcut { coordinator.tutorial.handle(.newStickyAtPointer(note.id)) }
        } else {
            coordinator.discardBlankFloatingDraft(note.id)
            noteChanged(note.id)
        }
    }

    private static func birthPlacement(at tip: CGPoint, on screen: NSScreen) -> OutStickyGeometry.Placement {
        OutStickyGeometry.birth(tip: tip, screen: screen.frame, visible: screen.visibleFrame,
                                topInset: ScreenResolver.topInset(of: screen), metrics: Theme.outStickyMetrics)
    }

    /// Where a staying sticky's paper is, for the open board's picture of it (visual pass block 5). The board's
    /// picture stands in for it while the board, which is above it, is open; it is told again when the paper moves
    /// or measures its words.
    private func reportKeptPaper(_ id: ID) {
        guard let window = windows[id], let sticky = rule.stickies.first(where: { $0.id == id }),
              sticky.phase == .staying, let note = sticky.note else { return }
        let frame = OutStickyGeometry.paperFrame(window.placement, height: window.model.paperHeight,
                                                 metrics: Theme.outStickyMetrics)
        coordinator?.keptPaperPlaced(note, frame: frame, tilt: window.model.shownTilt, text: window.model.text)
    }

    private func makeWindow(_ model: OutStickyModel, visible: CGRect,
                            scope: OutStickies.SpaceScope) -> OutStickyWindowController {
        let id = model.id
        let window = OutStickyWindowController(model: model, actions: actions(for: id), visible: visible, scope: scope)
        window.panel.onMouse = { [weak self] id, kind, point, event in self?.mouse(id, kind, at: point, event: event) }
        wireEditor(window, id: id)
        window.panel.onOwnInput = { [weak self] in self?.ownInput += 1 }
        window.onFormatAction = { [weak self] action in self?.format(action, on: id) }
        #if DEBUG
        window.filming = filming
        #endif
        window.onChange = { [weak self] in
            self?.refreshPointer()
            self?.saveKeptPlacements()
            self?.reportKeptPaper(id)
        }
        windows[id] = window
        return window
    }

    // MARK: Remember kept paper across launches

    func offerKeptStickies(answer: ((Int) -> Bool)? = nil) {
        guard !pendingPlacements.isEmpty, !applyingLaunchChoice, let coordinator,
              let mainDisplay = NSScreen.screens.first else { return }
        let available = Set(pendingPlacements.compactMap { entry in
            coordinator.dictatedNote(entry.note) == nil || notesOut.contains(entry.note) ? nil : entry.note
        })
        let offered = KeptStickyPlacement.available(in: pendingPlacements, notes: available)
        applyingLaunchChoice = true
        let bringBack = !offered.isEmpty && (answer ?? Self.askAboutKeptStickies)(offered.count)
        pendingPlacements = []
        if bringBack {
            for entry in offered.reversed() where !notesOut.contains(entry.note) {
                guard let note = coordinator.dictatedNote(entry.note) else { continue }
                restorePlacement(entry, note: note, fallback: NSScreen.screens.first ?? mainDisplay)
            }
        }
        applyingLaunchChoice = false
        saveKeptPlacements()
    }

    /// The capsule in the listening chip's place (visual pass block 5), in place of a stock alert. It waits for the
    /// answer as the alert did.
    private static func askAboutKeptStickies(_ count: Int) -> Bool {
        KeptStickiesQuestion.ask(count)
    }

    private func restorePlacement(_ entry: KeptStickyPlacement, note: Note, fallback: NSScreen) {
        let display = Self.screen(id: entry.display) ?? fallback
        let visible = display.visibleFrame
        let metrics = Theme.outStickyMetrics
        var frame = entry.frame(on: ScreenResolver.id(of: display), visible: visible)
        var foot = frame
        foot.origin.y -= metrics.footHeight
        foot.size.height += metrics.footHeight
        if !visible.contains(foot) {
            let fitted = OutStickyGeometry.clamped(foot, visible: visible, screen: display.frame,
                                                   topInset: ScreenResolver.topInset(of: display), metrics: metrics)
            frame.origin = CGPoint(x: fitted.minX, y: fitted.minY + metrics.footHeight)
        }
        let placement = OutStickyGeometry.keptAtFrame(frame, growth: entry.growth, visible: visible, metrics: metrics)
        bringOut(note, at: placement, on: display)
    }

    private func saveKeptPlacements() {
        // A crash mid-drag should preserve the last settled position. The release or sleep commits the new one.
        guard !applyingLaunchChoice, held?.carrying != true else { return }
        let current = KeptStickyPlacement.capture(rule) { sticky, note in
            guard let window = windows[sticky.id], let screen = Self.screen(id: sticky.screen) else { return nil }
            let placement = window.placement
            let frame = OutStickyGeometry.paperFrame(placement, height: window.model.previewHeight, metrics: Theme.outStickyMetrics)
            return KeptStickyPlacement(note: note, frame: frame, display: sticky.screen,
                                       displayVisibleFrame: screen.visibleFrame, growth: placement.grows)
        }
        let checked = current + pendingPlacements.filter { !notesOut.contains($0.note) }
        if checked != lastSavedPlacements {
            Preferences.keptStickyPlacements = checked
            lastSavedPlacements = checked
        }
    }

    // MARK: From the dictation

    /// A hold starts with the board closed: a new sticky under the pointer, on the pointer's screen. The drop flies
    /// down from the bead (Reduce Motion: the panel fades in, no flight).
    func arrive(session: ListeningModel, at tip: CGPoint) -> ID {
        #if DEBUG
        takeCheckTimes()
        #endif
        guard let screen = Self.screen(at: tip) ?? NSScreen.main ?? NSScreen.screens.first else {
            let (id, first) = rule.arrive(on: 0)
            perform(first)
            return id
        }
        let (id, first) = rule.arrive(on: ScreenResolver.id(of: screen))
        perform(first)
        let placement = Self.birthPlacement(at: tip, on: screen)
        let model = OutStickyModel(id: id, session: session, colorIndex: session.colorIndex, tilt: session.tilt,
                                   placement: placement)
        let window = makeWindow(model, visible: screen.visibleFrame, scope: .allSpaces)
        // The drop leaves the top (Reduce Motion: it shows at the pointer): the top buds.
        coordinator?.showDictationStart(on: screen)
        if reduced {
            model.dropLanded = true
            window.panel.alphaValue = 0
            window.show()
            if !filmHidden {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = Motion.seconds(Motion.dictationReducedFade)
                    window.panel.animator().alphaValue = 1
                }
            }
        } else {
            window.panel.alphaValue = filmHidden ? 0 : 1
            window.show()
            downFlights[id] = flights.flyDown(on: screen, to: window.global(model.layout.drop)) { [weak self, weak model] in
                self?.downFlights[id] = nil
                model?.dropLanded = true
                self?.updateWatches()
                self?.refreshPointer()
            }
        }
        sync()
        return id
    }

    /// The dictation was saved as `note` with these words. The sticky is fresh: its clock runs.
    func saved(_ id: ID, note: UUID, text: String) {
        perform(rule.saved(id, note: note, at: now))
        guard let window = windows[id], rule.stickies.contains(where: { $0.id == id && $0.phase == .fresh }) else {
            return
        }
        let model = window.model
        model.session = nil
        model.text = text
        if let current = coordinator?.dictatedNote(note) {
            model.colorIndex = Preferences.shownIndex(of: current)
            model.tilt = current.details.lean.tiltDegrees * Preferences.loosePaper.tiltFactor
        }
        sync()
        // The board opened during the dictation: it goes up at once, as any fresh sticky does then.
        if coordinator?.isBoardOpen == true {
            perform(rule.boardOrPeekOpened())
            return
        }
        if Preferences.dictationHints < Theme.outHintTimes {
            model.showsHint = true
            Preferences.dictationHints += 1
        }
        refreshFromMouse()
    }

    /// Nothing was saved: the drop and the paper go.
    func cancelled(_ id: ID) { perform(rule.nothingSaved(id)) }

    /// Called once for the hold. Its caller keeps both IDs, independent of later pointer or panel movement.
    func beginAddition(at point: CGPoint, chosen: ID?, session: ListeningModel) -> (id: ID, note: UUID)? {
        guard let id = chosen ?? hit(at: point)?.id,
              let sticky = rule.stickies.first(where: { $0.id == id }),
              sticky.phase == .fresh || sticky.phase == .staying, let note = sticky.note,
              let current = coordinator?.dictatedNote(note), let window = windows[id] else { return nil }
        perform(rule.beginAddition(id))
        clearFailedAddition(id)
        window.model.text = current.plainText
        window.model.session = session
        endDownFlight(id)
        window.model.dropLanded = true
        refreshPointer()
        return (id, note)
    }

    func endAddition(_ id: ID, note: UUID, saved: SpreadWindowController.BoardSave?, failedWords: String?) {
        guard let window = windows[id], window.model.session != nil else { return }
        window.model.session = nil
        if let failedWords, window.model.phase == .staying {
            // Nothing was written. An earlier successful addition keeps its own Undo deadline.
            let words = NoteAddition.preview(in: window.model.text, confirmed: failedWords, provisional: "")
            window.model.failedAddition = words.confirmed + words.following
            let keep = rule.keep
            failedAdditionExpiry[id] = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(keep)) } catch { return }
                guard let self else { return }
                failedAdditionExpiry[id] = nil
                windows[id]?.model.failedAddition = nil
                noteChanged(note)
            }
        }
        noteChanged(note)
        guard windows[id] != nil, window.model.phase == .staying else { return }
        if case let .added(savedID, before, after) = saved, savedID == note {
            clearAdditionUndo(id)
            let duration = Motion.outAdditionUndo
            let deadline = now + duration
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.additions[id]?.deadline == deadline else { return }
                    self.clearAdditionUndo(id)
                    self.refreshPointer()
                }
            }
            additions[id] = AdditionUndo(note: note, before: before, after: after, deadline: deadline, timer: timer)
            window.model.showsAdditionUndo = true
            RunLoop.main.add(timer, forMode: .common)
        }
        refreshPointer()
    }

    private func clearAdditionUndo(_ id: ID) {
        additions.removeValue(forKey: id)?.timer.invalidate()
        windows[id]?.model.showsAdditionUndo = false
    }

    private func clearFailedAddition(_ id: ID) {
        failedAdditionExpiry.removeValue(forKey: id)?.cancel()
        windows[id]?.model.failedAddition = nil
    }

    private func undoAddition(_ id: ID) {
        guard editingID != id || finishEditing() else { return }
        guard let undo = additions[id], windows[id]?.model.listens == false else { return }
        clearAdditionUndo(id)
        if now < undo.deadline {
            clearFailedAddition(id)
            coordinator?.undoDictatedAddition(to: undo.note, before: undo.before, after: undo.after)
            noteChanged(undo.note)
        }
        refreshPointer()
    }

    /// The save failed (the error was shown): the sticky leaves the rules at once, as a cancel does, so a new
    /// dictation, Put Away Stickies and the counts never see it. Its paper stays with `text` for the keep time
    /// the rules use, passive, so the person can read the words and say or type them again; then it goes as a
    /// cancel does. Its drop goes now: nothing listens, and nothing was saved.
    func saveFailed(_ id: ID, text: String) {
        let keep = rule.keep
        let screen = rule.stickies.first { $0.id == id }?.screen
        perform(rule.nothingSaved(id).filter { $0 != .cancel(id) })
        guard let window = windows.removeValue(forKey: id) else { return }
        endDownFlight(id)
        let model = window.model
        model.text = text
        model.session = nil
        model.lingering = true
        model.pointedAt = false
        model.pointedPart = nil
        window.relayout()
        window.panel.ignoresMouseEvents = true
        lingering.append((window, screen))
        updateFrames()
        updateWatches()
        wait(keep) { [weak self, weak window] in
            guard let self, let window, lingering.contains(where: { $0.window === window }) else { return }
            lingering.removeAll { $0.window === window }
            retract(window)
        }
    }

    // MARK: Deliberate editing on a floating paper

    var activeEditingNote: UUID? {
        guard let window = editingWindow, window.panel.isKeyWindow, window.panel.editorTakesKeys,
              let text = window.document?.textView, window.panel.firstResponder === text else { return nil }
        return window.document?.id
    }

    func beginCaretDictation(note: UUID) -> Bool {
        guard activeEditingNote == note else { return false }
        return editingWindow?.document?.textView?.beginLiveWords() == true
    }

    func showCaretWords(confirmed: String, provisional: String) {
        editingWindow?.document?.textView?.showLiveWords(confirmed: confirmed, provisional: provisional)
    }

    func commitCaretWords(_ text: String, note: UUID) -> Bool {
        guard let document = editingWindow?.document, document.id == note,
              document.textView?.commitLiveWords(text) == true else { return false }
        return document.flush()
    }

    func cancelCaretWords() { editingWindow?.document?.textView?.cancelLiveWords() }

    func prepareForExplicitAddition() -> Bool { finishEditing() }

    func finishDeferredCaretEdit() {
        guard deferredEnd, finishEditing() else { return }
        coordinator?.floatingEditCompleted()
    }

    private func wireEditor(_ window: OutStickyWindowController, id: ID) {
        let panel = window.panel
        panel.consumeTextInput = { [weak self] in self?.consumeAdditionPress?() == true }
        panel.onSessionInput = { [weak self] event in
            event.type == .keyDown && self?.consumeAdditionPress?() == true
        }
        panel.forwardTextPress = { [weak window] event in
            guard let window, window.panel.isKeyWindow, window.document != nil,
                  window.isText(at: window.panel.convertPoint(toScreen: event.locationInWindow)) else { return false }
            window.releaseFirstSelection()
            return true
        }
        panel.onEditorScroll = { [weak window] in window?.document != nil }
        panel.onResignedEditor = { [weak self] in
            guard let self, editingID == id else { return }
            editingWindow?.panel.editorTakesKeys = false
            editingWindow?.hideFormatBar()
            updateWatches()
            _ = finishEditing(yieldKeyboard: false)
        }
        panel.onEscape = { [weak self, weak window] in
            // An input method may forward cancelOperation to the window while it still holds marked text.
            if let editor = window?.document?.textView, editor.hasMarkedText() {
                editor.inputContext?.discardMarkedText()
                editor.unmarkText()
            } else if let editor = window?.document?.textView, let scroll = editor.enclosingScrollView,
                      scroll.isFindBarVisible {
                scroll.isFindBarVisible = false
                window?.panel.makeFirstResponder(editor)
            } else {
                _ = self?.finishEditing()
            }
        }
        panel.onKey = { [weak self, weak window] event in
            guard let self, editingID == id, let editor = window?.document?.textView else { return false }
            if event.keyCode == 53 {
                if window?.panel.offerEscapeToInputMethod(event) == true { return true }
                window?.panel.onEscape?()
                return true
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
            case (.command, "w"):
                putAway(id)
            case (.command, "z") where window?.panel.firstResponder === editor:
                editor.undo(nil)
            case ([.command, .shift], "z") where window?.panel.firstResponder === editor:
                editor.redo(nil)
            default:
                return false
            }
            return true
        }
    }

    /// A click is the only pointer path that can open an editor. The native view handles all subsequent text presses.
    private func edit(_ id: ID, at point: CGPoint?) {
        guard let window = windows[id], !window.model.listens,
              let entry = rule.stickies.first(where: { $0.id == id }),
              entry.phase == .fresh || entry.phase == .staying, let note = entry.note else { return }
        let insertion = point.map(window.previewInsertion) ?? window.model.text.utf16.count
        if editingID == id, let editor = window.document?.textView {
            window.panel.editorTakesKeys = true
            window.panel.makeKeyAndOrderFront(nil)
            window.panel.makeFirstResponder(editor)
            window.showFormatBar()
            if let point { window.placeCaretInEditor(at: point) }
            updateWatches()
            if window.model.unsavedAfterLeaving, window.document?.flush() == true {
                window.model.unsavedAfterLeaving = false
            }
            return
        }
        guard let document = coordinator?.floatingDocument(note), finishEditing(yieldKeyboard: false) else { return }
        perform(rule.press(id))
        clearFailedAddition(id)
        editingWindow = window
        window.openEditor(document, insertion: insertion)
        updateWatches()
        let reportError = document.onError
        document.onError = { [weak window] error in
            if let window, window.document != nil, !window.panel.editorTakesKeys {
                // Saving after an outside click must not take the keyboard back with a modal alert.
                window.model.unsavedAfterLeaving = true
            } else {
                reportError?(error)
            }
        }
        // An Undo offered before the click is still valid until new text is actually written.
        if let editor = document.textView {
            editor.onChange = { [weak self, weak document, weak editor] words in
                guard let self, let document, let editor, document.textView === editor else { return }
                clearAdditionUndo(id)
                document.changed(words)
                if let tutorial = coordinator?.tutorial, tutorial.isRunning,
                   !words.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    tutorial.handle(.floatingStickyTyped(document.id))
                }
            }
        }
    }

    @discardableResult
    private func finishEditing(yieldKeyboard: Bool = true) -> Bool {
        guard let window = editingWindow, let document = window.document else { return true }
        guard !endingEdit else { return false }
        endingEdit = true
        defer { endingEdit = false }
        if onCaretEditingWillEnd?() == false {
            deferredEnd = true
            return false
        }
        deferredEnd = false
        guard document.flush() else { return false }
        // Clear ownership before returning key; AppKit sends resignKey synchronously from orderOut.
        editingWindow = nil
        if let sheet = window.panel.attachedSheet { window.panel.endSheet(sheet, returnCode: .cancel) }
        window.closeEditor(yieldKeyboard: yieldKeyboard)
        coordinator?.discardBlankFloatingDraft(document.id)
        updateWatches()
        noteChanged(document.id)
        return true
    }

    private func format(_ action: CardAction, on id: ID) {
        guard editingID == id, let window = editingWindow, let document = window.document,
              let coordinator else { return }
        switch action {
        case .color, .togglePin, .duplicate:
            guard document.flush() else { return }
            coordinator.changeFloatingNote(document, action: action)
        case .export(let format):
            guard finishEditing() else { return }
            coordinator.onExport?(document.id, format)
        case .share:
            guard document.flush(), let view = window.panel.contentView else { return }
            coordinator.shareFloatingNote(document.id, at: window.panel.convertFromScreen(window.paperWithFoot), in: view)
        case .remind:
            guard finishEditing() else { return }
            coordinator.remindFloatingNote(document.id)
        case .markDone: markStickyDone(id)
        default: break
        }
    }

    private func putAway(_ id: ID) {
        guard editingID != id || finishEditing() else { return }
        let note = rule.stickies.first { $0.id == id }?.note
        let actions = rule.putAway(id)
        guard !actions.isEmpty else { return }
        perform(actions)
        if let note { coordinator?.tutorial.handle(.putAwayFromScreen(note)) }
    }

    private func markStickyDone(_ id: ID) {
        guard editingID != id || finishEditing() else { return }
        perform(rule.markDone(id))
    }

    private func undoStickyToast(_ id: ID) {
        guard let note = rule.stickies.first(where: { $0.id == id })?.note,
              coordinator?.undoDictatedDone(note) == true else { return }
        perform(rule.toastEnded(id))
    }

    /// "Put Away Stickies" in the menu.
    func putAwayAll() { if finishEditing() { perform(rule.putAwayAll()) } }

    func boardOrPeekOpened() { perform(rule.boardOrPeekOpened()) }

    func followDictationSetting(_ enabled: Bool) {
        for window in windows.values { window.model.dictationEnabled = enabled }
    }

    func sleptOrLocked() {
        _ = finishEditing()
        closeLingering { _ in true }
        if let held, held.carrying { windows[held.id]?.model.swing = 0 }
        held = nil
        stopDragTimer()
        perform(rule.sleptOrLocked())
    }

    /// A note changed in the store: a sticky showing it takes its new words and colour; one whose note is gone
    /// (marked Done on the board) goes at once.
    func noteChanged(_ note: UUID) {
        guard let coordinator, rule.stickies.contains(where: { $0.note == note }) else { return }
        guard let current = coordinator.dictatedNote(note) else {
            perform(rule.noteGone(note))
            return
        }
        for sticky in rule.stickies where sticky.note == note && sticky.phase != .dictating {
            guard let model = windows[sticky.id]?.model else { continue }
            if !model.listens, model.text != current.plainText { model.text = current.plainText }
            let color = Preferences.shownIndex(of: current)
            if model.colorIndex != color { model.colorIndex = color }
        }
    }

    /// A press delivered to another app can leave our nonactivating panel key when its target
    /// takes clicks only. Local presses still reach their sticky, its foot, or the board normally.
    func pointerPressed(inOtherApp: Bool) {
        if flights.isFlying { finishFlights() }
        // A system input-method candidate can itself be a non-key window in another process.
        // Let it keep a marked composition; a normal window taking key still triggers resignKey.
        if inOtherApp, editingWindow?.document?.textView?.hasMarkedText() != true {
            leaveEditorForOutsideClick()
        }
    }

    /// Also used by our own status menu: a menu opening can leave the borrowed keyboard in our panel.
    func leaveEditorForOutsideClick() {
        guard let window = editingWindow, window.panel.editorTakesKeys, window.panel.attachedSheet == nil else { return }
        window.yieldEditorKeyboard()
        updateWatches()
        // Give the clicked app its keyboard even when a final word or a failed save needs
        // the original editor to stay alive for retry.
        _ = finishEditing(yieldKeyboard: false)
    }

    /// A press anywhere during a flight: every flight jumps to its end.
    func finishFlights() {
        flights.finishAll()
        updateWatches()
    }

    // MARK: From the pointer monitor

    /// The pointer moved in or just out of a place that takes clicks (`onFramesChanged`).
    func pointerMoved(_ point: CGPoint) {
        #if DEBUG
        if checkHoldsPointer { return }
        #endif
        lastPointer = point
        refreshPointer()
    }

    /// After a panel moved, the pointer may be on another sticky or none.
    private func refreshFromMouse() { pointerMoved(NSEvent.mouseLocation) }

    /// The front sticky whose hit area holds the pointer is pointed at; each panel takes clicks only there, and
    /// from a press to its release. VoiceOver's focus counts as the pointer on it for the clock.
    private func refreshPointer() {
        var on: (id: ID, part: OutStickyWindowController.Part)?
        if let point = lastPointer { on = hit(at: point) }
        #if DEBUG
        if checkForcesPointer { on = checkOn.map { (id: $0, part: OutStickyWindowController.Part.paper) } }
        #endif
        for (id, window) in windows {
            let model = window.model
            let part = on?.id == id ? on?.part : nil
            let pointed = part != nil && Self.isOut(model.phase)
            if model.pointedAt != pointed { model.pointedAt = pointed }
            if model.pointedPart != part { model.pointedPart = part }
            window.relayout()
            let takes = held?.id == id || on?.id == id
            if window.panel.ignoresMouseEvents == takes { window.panel.ignoresMouseEvents = !takes }
            window.formatBarTakesClicks(on?.id == id && on?.part == .formatBar)
        }
        let voiceOver = rule.stickies.last { windows[$0.id]?.model.voiceOverFocused == true }?.id
        rule.pointer(on: on?.id ?? voiceOver, at: now)
        updateFrames()
    }

    /// The front sticky first.
    private func hit(at point: CGPoint) -> (id: ID, part: OutStickyWindowController.Part)? {
        for sticky in rule.stickies.reversed() {
            if let window = windows[sticky.id], window.onActiveSpace, let part = window.part(at: point) {
                return (sticky.id, part)
            }
        }
        return nil
    }

    private func updateFrames() {
        let next = rule.stickies.compactMap { sticky -> CGRect? in
            guard let window = windows[sticky.id], window.onActiveSpace else { return nil }
            return window.hitBounds
        }
        guard next != frames else { return }
        frames = next
        onFramesChanged?(next)
    }

    // MARK: From the panels

    private func mouse(_ id: ID, _ kind: OutStickyPanel.Mouse, at point: CGPoint, event: NSEvent?) {
        switch kind {
        case .down:
            ownInput += 1
            if consumeAdditionPress?() == true { return }
            press(at: point)
        case .rightDown:
            ownInput += 1
            if consumeAdditionPress?() == true { return }
            rightPress(at: point, event: event)
        case .dragged:
            if editingWindow?.extendFirstSelection(to: point) != true { drag(to: point) }
        case .up:
            editingWindow?.releaseFirstSelection()
            release()
        }
    }

    private func press(at point: CGPoint) {
        guard let target = hit(at: point), let window = windows[target.id] else { return }
        let id = target.id
        if target.part == .formatBar { return }
        if target.part == .paper, window.isText(at: point) {
            edit(id, at: point)
            return
        }
        // Moving a paper by its margin and pressing its controls are passive, including after typing.
        guard finishEditing() else { return }
        switch target.part {
        case .drop:
            if window.model.phase == .fresh {
                perform(rule.clickDrop(id))
            } else if window.model.phase == .dictating {
                onDropCancel?()
            }
        case .putAway:
            putAway(id)
        case .undoAddition:
            undoAddition(id)
        case .done:
            markStickyDone(id)
        case .toast:
            undoStickyToast(id)
        case .formatBar:
            break // The child panel handles its own presses.
        case .paper:
            perform(rule.press(id))
            // The paper answers the press: it gives a little until the release or the carry.
            window.model.pressed = true
            let time = now
            held = Hold(id: id, press: point, origin: window.panel.frame.origin, last: point, lastTime: time,
                        lastMove: time)
        }
        refreshPointer()
    }

    /// A right-click counts as a press (planner's call 18), then the menu: Mark Done, Put Away and Open in Stickies.
    private func rightPress(at point: CGPoint, event: NSEvent?) {
        guard let target = hit(at: point), target.part != .toast, target.part != .formatBar, let window = windows[target.id],
              Self.isOut(window.model.phase) else { return }
        let id = target.id
        guard finishEditing() else { return }
        perform(rule.press(id))
        refreshPointer()
        guard let event, let view = window.panel.contentView else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(MenuAction.item("Mark Done") { [weak self] in self?.markStickyDone(id) })
        menu.addItem(MenuAction.item("Put Away") { [weak self] in self?.putAway(id) })
        menu.addItem(MenuAction.item("Open in Stickies") { [weak self] in
            guard let self, let note = rule.stickies.first(where: { $0.id == id })?.note else { return }
            coordinator?.openSticky(note)
        })
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    private func drag(to point: CGPoint) {
        guard var hold = held, let window = windows[hold.id] else { return }
        let time = now
        if !hold.carrying {
            guard hypot(point.x - hold.press.x, point.y - hold.press.y) >= Theme.dragThreshold else { return }
            switch window.model.phase {
            case .fresh, .staying: break
            default: return
            }
            hold.carrying = true
            window.model.pressed = false
            window.model.grab = window.grab(at: hold.press)
            startDragTimer()
        }
        let values = Motion.values
        if time > hold.lastTime {
            let speed = Double(point.x - hold.last.x) / (time - hold.lastTime)
            hold.speed += Motion.carrySpeedShare * (speed - hold.speed)
        }
        hold.last = point
        hold.lastTime = time
        hold.lastMove = time
        held = hold
        // Paper held by one point trails behind it (SPATIAL.md 4.1). Reduce Motion: no swing.
        let swing = reduced ? 0 : min(values.swingLimit, max(-values.swingLimit, hold.speed * values.swingPerSpeed))
        if window.model.swing != swing { window.model.swing = swing }
        window.move(to: CGPoint(x: hold.origin.x + point.x - hold.press.x, y: hold.origin.y + point.y - hold.press.y))
        let screen = Self.screen(at: point) ?? window.panel.screen ?? NSScreen.main
        if let screen {
            let away = OutStickyGeometry.inAwayZone(pointer: point, screen: screen.frame,
                                                    topInset: ScreenResolver.topInset(of: screen),
                                                    metrics: Theme.outStickyMetrics)
            perform(rule.carry(hold.id, on: ScreenResolver.id(of: screen), inAwayZone: away))
            // The top that shows the carry sign leans toward the paper (round 4).
            coordinator?.showCarryLean(Self.topLean(toward: window, on: screen), onScreen: ScreenResolver.id(of: screen))
        } else {
            sync()
        }
    }

    private func release() {
        guard let hold = held else { return }
        held = nil
        stopDragTimer()
        windows[hold.id]?.model.pressed = false
        if hold.carrying, let window = windows[hold.id] {
            window.model.swing = 0
            perform(rule.putDown(hold.id))
            if window.model.phase == .staying {
                settle(window, animated: !reduced)
                return
            }
        }
        refreshPointer()
    }

    /// A staying sticky slides back inside its screen's margin, foot included (planner's call 24).
    private func settle(_ window: OutStickyWindowController, animated: Bool) {
        let id = window.model.id
        guard let screenID = rule.stickies.first(where: { $0.id == id })?.screen,
              let screen = Self.screen(id: screenID) ?? window.panel.screen else {
            refreshFromMouse()
            return
        }
        let paper = window.paperWithFoot
        let target = OutStickyGeometry.clamped(paper, visible: screen.visibleFrame, screen: screen.frame,
                                               topInset: ScreenResolver.topInset(of: screen),
                                               metrics: Theme.outStickyMetrics)
        let delta = CGVector(dx: target.minX - paper.minX, dy: target.minY - paper.minY)
        guard delta.dx != 0 || delta.dy != 0 else {
            refreshFromMouse()
            return
        }
        window.slide(by: delta, duration: animated ? Motion.seconds(Motion.values.settle.response) : nil) { [weak self] in
            self?.refreshFromMouse()
            self?.saveKeptPlacements()
        }
    }

    private func startDragTimer() {
        guard dragTimer == nil else { return }
        let timer = Timer(timeInterval: Motion.dragTick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dragTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragTimer = timer
    }

    private func stopDragTimer() {
        dragTimer?.invalidate()
        dragTimer = nil
    }

    /// The pointer stopped: the swing dies away.
    private func dragTick() {
        guard var hold = held, hold.carrying, let window = windows[hold.id] else {
            stopDragTimer()
            return
        }
        if now - hold.lastMove > Motion.seconds(Motion.values.swingRest) {
            hold.speed = 0
            held = hold
            if window.model.swing != 0 { window.model.swing = 0 }
        }
    }

    /// What the view gives VoiceOver. Cancel is the press on a menu session's drop.
    private func actions(for id: ID) -> OutStickyView.Actions {
        OutStickyView.Actions(
            cancel: { [weak self] in
                guard let self, windows[id]?.model.listens == true else { return }
                if consumeAdditionPress?() == true { return }
                onDropCancel?()
            },
            putAway: { [weak self] in
                guard let self else { return }
                putAway(id)
            },
            keep: { [weak self] in
                guard let self else { return }
                perform(rule.press(id))
            },
            markDone: { [weak self] in self?.markStickyDone(id) },
            edit: { [weak self] in self?.edit(id, at: nil) },
            undo: { [weak self] in self?.undoStickyToast(id) },
            dictateMore: { [weak self] in
                guard let self, windows[id]?.model.voiceOverActions.contains(.dictateMore) == true else { return }
                onDictateMore?(id)
            },
            undoAddition: { [weak self] in self?.undoAddition(id) })
    }

    // MARK: The fresh clock

    private func startPoll() {
        guard poll == nil else { return }
        let timer = Timer(timeInterval: Motion.dictationInputPoll, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollTick() }
        }
        // `.common`, so the clock still runs while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    private func stopPoll() {
        poll?.invalidate()
        poll = nil
    }

    private func pollTick() {
        let time = now
        rule.otherInput(count: otherInput(), at: time)
        perform(rule.tick(at: time))
    }

    /// Keys, clicks and scrolls anywhere, less the presses and scrolls on our own panels.
    private func otherInput() -> UInt64 {
        #if DEBUG
        // The check's count stands for the input elsewhere already.
        if let checkInputCount { return checkInputCount }
        #endif
        let all = ControlTapListener.otherInputCount()
        return all >= ownInput ? all - ownInput : 0
    }

    // MARK: Actions

    private func perform(_ actions: [OutStickies.Action], moveTo anchor: KeepOnScreenAnchor? = nil) {
        for action in actions {
            switch action {
            case .goUp(let id):
                goUp(id)
            case .cancel(let id):
                cancel(id)
            case .remove(let id):
                remove(id)
            case .markDone(let note):
                dismissDone(note)
            case .toFront(let id):
                if let window = windows[id], let sticky = rule.stickies.first(where: { $0.id == id }) {
                    window.follow(scope: sticky.spaceScope)
                    if window.onActiveSpace { window.show() }
                }
            case .moveHere(let id):
                if let anchor { moveHere(id, near: anchor) }
            case .bead(let screen, let sign):
                coordinator?.showCarrySign(sign, onScreen: screen)
            }
        }
        sync()
    }

    private func moveHere(_ id: ID, near anchor: KeepOnScreenAnchor) {
        guard let window = windows[id], let sticky = rule.stickies.first(where: { $0.id == id }),
              let screen = Self.screen(id: sticky.screen) else { return }
        window.refreshActiveSpace()
        let wasHere = window.onActiveSpace && window.panel.screen == screen
        window.follow(scope: sticky.spaceScope)
        if !wasHere { window.close() }
        switch anchor {
        case .release(let point):
            window.model.onFirstPreview = nil
            centrePaper(window, at: point, on: screen)
        case .card(let card) where !wasHere:
            let paper = window.paperWithFoot
            let target = OutStickyGeometry.clamped(
                paper.offsetBy(dx: card.midX - paper.midX, dy: card.maxY - paper.maxY), visible: screen.visibleFrame,
                screen: screen.frame, topInset: ScreenResolver.topInset(of: screen), metrics: Theme.outStickyMetrics)
            window.move(to: CGPoint(x: window.panel.frame.minX + target.minX - paper.minX,
                                    y: window.panel.frame.minY + target.minY - paper.minY))
        case .card:
            break
        }
        window.show()
    }

    private func centrePaper(_ window: OutStickyWindowController, at point: CGPoint, on screen: NSScreen) {
        let metrics = Theme.outStickyMetrics
        let paper = OutStickyGeometry.paperFrame(window.placement, height: window.model.previewHeight, metrics: metrics)
        let target = OutStickyGeometry.centredKeptFrame(at: point, height: paper.height,
                                                       visible: screen.visibleFrame, metrics: metrics)
        window.move(to: CGPoint(x: window.panel.frame.minX + target.minX - paper.minX,
                                y: window.panel.frame.minY + target.maxY - paper.maxY))
    }

    /// The flight to the bead (Reduce Motion: a fade), the bead answers, and VoiceOver hears "Put away".
    private func goUp(_ id: ID) {
        // A sticky born while the Mac had no screen has no panel: it lands at once, or the rules would keep it
        // "going up" for ever.
        guard let window = windows[id] else {
            landed(id)
            return
        }
        guard window.onActiveSpace else { landed(id); return }
        if held?.id == id {
            held = nil
            stopDragTimer()
        }
        window.model.pressed = false
        window.panel.ignoresMouseEvents = true
        let screenID = rule.stickies.first { $0.id == id }?.screen
        let screen = screenID.flatMap(Self.screen(id:)) ?? window.panel.screen ?? NSScreen.main
        announce("Put away")
        // Put down in the away zone, the top is open already and holds it until the picture lands. Otherwise the
        // sticky goes up by itself, and the top opens as the flight starts.
        let opening = rule.stickies.first { $0.id == id }?.beadOpen != true
        if !reduced, let screen, let image = window.picture() {
            // The top takes the picture in as it arrives: a flight has no drop to retract, as the kept slip has.
            // Going up by itself, it opens leaning toward the sticky and is straight when the picture lands.
            coordinator?.answerDictation(on: screen, after: Motion.dictationDrawUp, opening: opening,
                                         startLean: opening ? Self.topLean(toward: window, on: screen) : 0)
            // The picture already shows the sticky's tilt. It ends at the edge, inside the open half-ball.
            flights.flyUp(image: image, from: window.panel.frame, tilt: 0, on: screen,
                          shown: { [weak window] in window?.panel.orderOut(nil) }) { [weak self] in
                self?.landed(id)
            }
            updateWatches()
        } else {
            // Reduce Motion: the top steps back to rest when the sticky's fade in place ends.
            coordinator?.answerDictation(on: screen, after: Motion.dictationReducedFade, opening: opening)
            window.model.leaving = true
            wait(Motion.seconds(Motion.dictationReducedFade)) { [weak self] in self?.landed(id) }
        }
    }

    /// How far the top of `screen` leans toward the sticky's paper (`OutStickyGeometry.topLean`, global points).
    private static func topLean(toward window: OutStickyWindowController, on screen: NSScreen) -> CGFloat {
        let paper = window.paperWithFoot
        return OutStickyGeometry.topLean(anchor: ScreenResolver.anchor(of: screen),
                                         paperCentre: CGPoint(x: paper.midX, y: paper.midY),
                                         max: Theme.dropLeanMax, minDrop: Theme.dropLeanMinDrop)
    }

    private func landed(_ id: ID) {
        updateWatches()
        perform(rule.landed(id))
    }

    /// Nothing saved: the drop and the paper go (`dictationRetract`; Reduce Motion: its fade), then the panel.
    /// A drop still on its way down from the top stops at once, so it never lands on an empty place.
    private func cancel(_ id: ID) {
        endDownFlight(id)
        guard let window = windows.removeValue(forKey: id) else { return }
        retract(window)
    }

    private func endDownFlight(_ id: ID) {
        guard let token = downFlights.removeValue(forKey: id) else { return }
        flights.end(token)
        updateWatches()
    }

    private func retract(_ window: OutStickyWindowController) {
        window.model.cancelling = true
        window.panel.ignoresMouseEvents = true
        leaving.append(window)
        wait(Motion.seconds(reduced ? Motion.dictationReducedFade : Motion.dictationRetract)) { [weak self] in
            window.close()
            self?.leaving.removeAll { $0 === window }
        }
    }

    /// Gone at once, with no motion.
    private func remove(_ id: ID) {
        if held?.id == id {
            held = nil
            stopDragTimer()
        }
        toastTimers.removeValue(forKey: id)?.invalidate()
        clearAdditionUndo(id)
        clearFailedAddition(id)
        if editingID == id { _ = finishEditing() }
        windows.removeValue(forKey: id)?.close()
    }

    /// Persist the dismissal before showing Undo. If the write fails, keep the original sticky out.
    private func dismissDone(_ note: UUID) {
        guard let id = rule.stickies.first(where: { $0.note == note && $0.phase == .done })?.id else { return }
        guard coordinator?.markDictatedDone(note) == true else {
            perform(rule.markDoneFailed(id))
            return
        }
        var seconds = Motion.undoToast
        #if DEBUG
        if let checkToast { seconds = checkToast }
        #endif
        toastTimers.removeValue(forKey: id)?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.toastTimers[id] = nil
                self.perform(self.rule.toastEnded(id))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        toastTimers[id] = timer
    }

    /// Each panel follows its sticky's phase; the clock's poll runs only while a sticky is fresh; the menu hears
    /// when `anyOut` changes.
    private func sync() {
        for sticky in rule.stickies {
            guard let window = windows[sticky.id] else { continue }
            if window.model.phase != sticky.phase { window.model.phase = sticky.phase }
            window.follow(scope: sticky.spaceScope)
            if sticky.phase == .goingUp || sticky.phase == .done {
                clearAdditionUndo(sticky.id)
                clearFailedAddition(sticky.id)
            }
            window.follow(dictating: sticky.phase == .dictating)
            if sticky.phase != .done { toastTimers.removeValue(forKey: sticky.id)?.invalidate() }
        }
        if rule.hasFresh { startPoll() } else { stopPoll() }
        if rule.anyOut != wasOut {
            wasOut = rule.anyOut
            onChange?()
        }
        let currentNotesOut = rule.notesOut
        if notesOut != currentNotesOut {
            notesOut = currentNotesOut
            coordinator?.outNotesChanged(currentNotesOut)
        }
        refreshPointer()
        updateWatches()
        saveKeptPlacements()
    }

    private func updateWatches() {
        let watches = flights.isFlying || editingWindow?.panel.editorTakesKeys == true
        guard watches != watchesPresses else { return }
        watchesPresses = watches
        onWatchesPressesChanged?(watches)
    }

    // MARK: The Mac

    @objc private func screensDidChange() {
        screensChanged(present: Set(NSScreen.screens.map(ScreenResolver.id(of:))))
    }

    @objc private func activeSpaceChanged() {
        for window in windows.values { window.refreshActiveSpace() }
        refreshFromMouse()
    }

    @objc private func willTerminate() { closeLingering { _ in true } }

    /// Papers whose save failed go at once, with no motion.
    private func closeLingering(where match: (UInt32?) -> Bool) {
        let gone = lingering.filter { match($0.screen) }
        lingering.removeAll { match($0.screen) }
        for entry in gone { entry.window.close() }
    }

    /// A sticky whose screen went is removed at once (planner's call 23); each staying sticky left is kept inside
    /// its screen.
    private func screensChanged(present: Set<UInt32>) {
        closeLingering { screen in screen.map { !present.contains($0) } ?? true }
        perform(rule.screensChanged(present: present))
        for sticky in rule.stickies where sticky.phase == .staying {
            if let window = windows[sticky.id] { settle(window, animated: false) }
        }
    }

    // MARK: Helpers

    private static func isOut(_ phase: OutStickies.Phase) -> Bool {
        switch phase {
        case .fresh, .staying, .carried: true
        default: false
        }
    }

    private static func screen(id: UInt32) -> NSScreen? {
        NSScreen.screens.first { ScreenResolver.id(of: $0) == id }
    }

    private static func screen(at point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        let frames = Dictionary(screens.map { (ScreenResolver.id(of: $0), $0.frame) }, uniquingKeysWith: { first, _ in first })
        guard let id = OverlayGeometry.screenID(at: point, frames: frames) else { return nil }
        return screens.first { ScreenResolver.id(of: $0) == id }
    }

    private func wait(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        lastWait += 1
        let key = lastWait
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.waits[key] = nil
                body()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        waits[key] = timer
    }

    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// While the film runs, panels are drawn but transparent.
    private var filmHidden: Bool {
        #if DEBUG
        filming
        #else
        false
        #endif
    }

    #if DEBUG
    // MARK: Check hooks

    /// The pointer a new sticky is born under; nil reads the real pointer.
    var checkPointer: CGPoint?
    /// Real pointer moves are ignored: the check says where the pointer is.
    var checkHoldsPointer = false
    private var checkForcesPointer = false
    private var checkOn: ID?

    /// The pointer is on sticky `id` (or on none), whatever the real pointer does.
    func checkPointerOn(_ id: ID?) {
        checkForcesPointer = true
        checkOn = id
        refreshPointer()
    }

    /// The pointer is at `point`, as the pointer monitor would report it, even while `checkHoldsPointer`.
    func checkPointerMoved(_ point: CGPoint) {
        checkForcesPointer = false
        lastPointer = point
        refreshPointer()
    }

    var checkEditorDocument: EditorDocument? { editingWindow?.document }
    var checkEditor: EditorTextView? { editingWindow?.document?.textView }

    /// A shorter keep or quiet time. Taken when no sticky is out (the rules are made again, and ids start at 1).
    var checkKeep: TimeInterval? { didSet { takeCheckTimes() } }
    var checkQuiet: TimeInterval? { didSet { takeCheckTimes() } }

    private func takeCheckTimes() {
        let keep = checkKeep ?? Motion.dictationKeep
        let quiet = checkQuiet ?? Motion.dictationBackToWorkAfter
        guard rule.stickies.isEmpty, rule.keep != keep || rule.quiet != quiet else { return }
        rule = Self.makeRule(keep: keep, quiet: quiet)
    }

    /// The other-input count as the check sets it; nil reads the Mac's.
    var checkInputCount: UInt64?
    /// A shorter "Deleted · Undo"; nil keeps `Motion.undoToast`.
    var checkToast: TimeInterval?
    var checkStickies: [OutStickies.Sticky] { rule.stickies }
    func checkModel(_ id: ID) -> OutStickyModel? { windows[id]?.model }
    func checkPanel(_ id: ID) -> OutStickyPanel? { windows[id]?.panel }
    func checkPicture(_ id: ID) -> NSImage? { windows[id]?.picture() }
    func checkFormatBar(_ id: ID) -> NSPanel? { windows[id]?.checkFormatBar }
    func checkFormatBarFrame(_ id: ID) -> CGRect? { windows[id]?.formatBarFrame }
    /// The lean the rule gives the top of `screen` for this sticky now (round 4).
    func checkTopLean(_ id: ID, on screen: NSScreen) -> CGFloat? { windows[id].map { Self.topLean(toward: $0, on: screen) } }
    /// What VoiceOver can ask of the sticky, as its view holds them.
    func checkActions(_ id: ID) -> OutStickyView.Actions? { windows[id]?.actions }
    /// A press, a drag and a release, as the panel would hand them over, in global points.
    func checkPress(_ id: ID, at point: CGPoint) { mouse(id, .down, at: point, event: nil) }
    func checkDrag(_ id: ID, to point: CGPoint) { mouse(id, .dragged, at: point, event: nil) }
    func checkRelease(_ id: ID) { mouse(id, .up, at: held?.last ?? .zero, event: nil) }
    /// Timers running now: none while every sticky out is staying and at rest.
    var checkTimerCount: Int {
        (poll == nil ? 0 : 1) + (dragTimer == nil ? 0 : 1) + toastTimers.count + waits.count
            + additions.count + failedAdditionExpiry.count
    }
    func checkScreensChanged(present: Set<UInt32>) { screensChanged(present: present) }
    func checkEndForRestart() {
        for window in windows.values { window.close() }
        windows.removeAll()
        rule = Self.makeRule()
        notesOut = []
        coordinator?.outNotesChanged([])
    }
    /// Papers whose save failed, still on screen.
    var checkLingering: [OutStickyModel] { lingering.map(\.window.model) }
    func checkLingeringPanel(_ model: OutStickyModel) -> OutStickyPanel? {
        lingering.first { $0.window.model === model }?.window.panel
    }
    /// The out panels and the live flight panels, for the film.
    var filmWindows: [NSWindow] { rule.stickies.compactMap { windows[$0.id]?.panel } + flights.filmWindows }
    var filming = false {
        didSet {
            flights.filming = filming
            for window in windows.values {
                window.filming = filming
                window.panel.alphaValue = filming ? 0 : 1
            }
        }
    }
    #endif
}

/// A menu item that runs a closure. The item keeps it alive: a menu item's target is weak.
private final class MenuAction: NSObject {
    private let run: () -> Void

    private init(_ run: @escaping () -> Void) { self.run = run }

    @objc private func fire() { run() }

    static func item(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}
