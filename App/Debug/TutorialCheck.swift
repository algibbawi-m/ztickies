#if DEBUG
import AppKit
import SwiftUI
import ZtickiesCore

/// An isolated check of the tutorial, through the real overlay. Launch with `-ZtickiesTutorialCheck YES`.
/// It works on its own made-up notes folder with one sticky in it, and every setting it reads lives in
/// memory only. It walks a first-launch run and a replay, then writes pictures of the card to the app's
/// temporary folder and prints where.
/// The dictation step is walked with a real dictation: the recorded voice `dictation-check-tutorial.m4a` is fed
/// to the built-in model in place of the microphone, which is never opened, and the microphone's state is a
/// pretend one (`checkMicrophone`).
/// Not covered here: a real hover, a real click on + and on Skip, real typing, the real Control hold (the check
/// starts its dictations from the menu's path, which saves the same way), the Mac's real microphone prompt and
/// its answer, and how the card looks over real glass.
@MainActor
enum TutorialCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesTutorialCheck") }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M13b-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        _ = try store.create(text: "Already here\nThis sticky must stay as it is", color: .sky)
        report("isolated fixture ready: 1 sticky; existing notes and settings untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?, actions: SettingsActions,
                               dictation: DictationController?) {
        guard isRequested, let store, let dictation else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            do {
                try check(!coordinator.tutorial.isRunning, "the tutorial started by itself during a check")
                try check(TutorialModel.words(0) == "None" && TutorialModel.words(5) == "Five"
                          && TutorialModel.words(-1) == "-1" && TutorialModel.words(6) == "6",
                          "the tutorial count words did not handle counts inside and outside the list")
                try prepareDictation(coordinator, dictation)
                try dictationOffer(coordinator)
                try await firstLaunch(coordinator, store, dictation)
                try await replay(coordinator, store, actions)
                try await emptySticky(coordinator, store)
                try await dictationOnReplay(coordinator, store, dictation)
                try loginChoices(coordinator)
                try stills()
                report("PASS M13b tutorial; a real hover, real clicks and typing, and the look over glass remain manual")
            } catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    /// A pretend microphone that is allowed and the pointer held in the middle of the screen.
    private static func prepareDictation(_ coordinator: OverlayCoordinator, _ dictation: DictationController) throws {
        try check(Preferences.isolated, "the check is not on memory-only settings")
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw Failure("the Mac has no screen") }
        // VoiceOver pauses the Control hold; the check decides it, not the Mac.
        coordinator.tutorial.checkVoiceOver = false
        dictation.checkMicrophone = .granted
        dictation.out.checkHoldsPointer = true
        dictation.out.checkPointer = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        dictation.out.checkInputCount = 0
        guard Bundle.main.url(forResource: "dictation-check-tutorial", withExtension: "m4a") != nil else {
            throw Failure("the recording dictation-check-tutorial.m4a is not in the Debug app")
        }
    }

    /// When the dictation step is offered, and its words for each way to dictate and each microphone state.
    private static func dictationOffer(_ coordinator: OverlayCoordinator) throws {
        let tutorial = coordinator.tutorial
        let keysBefore = DictateKeys.pretend
        defer {
            Preferences.dictateWith = .hold
            Preferences.dictation = true
            DictateKeys.pretend = keysBefore
            tutorial.checkVoiceOver = false
        }
        try check(Preferences.dictation && Preferences.dictateWith == .hold, "the check does not start with dictation on by the Control hold")
        try check(tutorial.dictationWay == .hold(.control), "with the Control hold and VoiceOver off the step is not offered")
        tutorial.checkVoiceOver = true
        try check(tutorial.dictationWay == nil, "with VoiceOver on the paused Control hold is still taught")
        tutorial.checkVoiceOver = false
        DictateKeys.pretend = nil
        Preferences.dictateWith = .keys
        try check(tutorial.dictationWay == .hold(.control), "recording extra keys replaced the Control gesture")
        tutorial.checkVoiceOver = true
        try check(tutorial.dictationWay == nil, "under VoiceOver there are no keys to teach yet")
        DictateKeys.pretend = "⌃⌥D"
        try check(tutorial.dictationWay == .keys("⌃⌥D"), "with recorded keys the step is not offered for those keys")
        let keys = TutorialModel(replay: false, hover: true, shortcut: "⌃⌥Z", doubleTap: true, loginItem: false,
                                 dictation: tutorial.dictationWay)
        try check(keys.text(.dictate) == "Press and hold ⌃⌥D while you talk", "the keys step reads \(keys.text(.dictate))")
        Preferences.dictateWith = .hold
        Preferences.dictation = false
        try check(tutorial.dictationWay == nil, "with Dictation off the step is still offered")
        try check(TutorialModel(replay: false, hover: true, shortcut: "⌃⌥Z", doubleTap: true, loginItem: false,
                                dictation: nil).guide.steps == [.reach, .make, .write, .putAway, .shortcut],
                  "with no dictation the steps changed")

        // The closing lines with the step done.
        let done: [TutorialGuide.Event] = [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true),
                                           .surface(.none), .dictated, .shortcutUsed]
        let completed: [(Bool, Bool, String?)] = [(false, true, nil),
                                                 (true, true, "The practice sticky moves to the Done pile. The dictated one stays."),
                                                 (true, false, "The dictated sticky stays.")]
        for (replay, practice, words) in completed {
            let model = TutorialModel(replay: replay, hover: true, shortcut: "⌃⌥Z", doubleTap: true, loginItem: false,
                                      dictation: .hold(.control))
            done.forEach { model.guide.handle($0) }
            model.madePractice = practice
            try check(model.guide.isComplete && model.closing == words,
                      "the closing note (replay \(replay), practice \(practice)) reads \(model.closing ?? "nothing")")
        }
        try check(TutorialModel.replayNote == "To replay this tutorial, go to Settings.", "the replay instruction is wrong")
        // Passed over with "Skip this step": the walkthrough goes on to its last page, the step is not counted
        // as done, and the closing line promises no dictated sticky.
        let before: [TutorialGuide.Event] = [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]
        let skipped: [(Bool, String?)] = [(false, nil), (true, "The practice sticky moves to the Done pile.")]
        for (replay, words) in skipped {
            let model = TutorialModel(replay: replay, hover: true, shortcut: "⌃⌥Z", doubleTap: true, loginItem: false,
                                      dictation: .hold(.control), microphone: .denied)
            before.forEach { model.guide.handle($0) }
            try check(model.guide.current == .dictate, "the walkthrough is not at the dictation step before the skip")
            model.guide.handle(.dictationSkipped)
            try check(model.guide.current == .shortcut && model.guide.skippedDictation,
                      "Skip this step did not pass over the dictation step")
            model.guide.handle(.shortcutUsed)
            model.madePractice = true
            try check(model.guide.isComplete && model.closing == words,
                      "after a skipped dictation step the closing note (replay \(replay)) reads \(model.closing ?? "nothing")")
        }
        report("dictation offered only when it can start: the selected modifier with VoiceOver off, or recorded keys; the keys' words and the closing notes are right; Skip this step passes over it")
    }

    /// A real dictation from the recorded voice, started from the menu's path: the same session and save as a
    /// hold. Returns the new sticky and its text, after checking it is a bulleted list with milk and eggs.
    private static func dictate(_ dictation: DictationController, _ store: NoteStore, _ step: String,
                                started: () throws -> Void = {}) async throws -> (UUID, String) {
        guard let audio = Bundle.main.url(forResource: "dictation-check-tutorial", withExtension: "m4a") else {
            throw Failure("the recording dictation-check-tutorial.m4a is not in the Debug app")
        }
        let before = Set(store.notes.keys)
        let source = AudioFileSource(url: audio)
        dictation.checkMakeSource = { source }
        defer { dictation.checkMakeSource = nil }
        dictation.menuAction()
        try check(dictation.isDictating, "\(step): the dictation did not start (chip \(String(describing: dictation.listening.visibleChip)))")
        try started()
        try await until(seconds: 10, { source.isDone }, "\(step): the recording was not fed")
        dictation.menuAction()
        try await until(seconds: 15, { !dictation.isDictating && store.notes.count == before.count + 1 },
                        "\(step): the dictation saved no sticky (heard \(dictation.checkHeard.debugDescription))")
        guard let id = Set(store.notes.keys).subtracting(before).first, let text = store.notes[id]?.plainText else {
            throw Failure("\(step): the dictated sticky is not in the store")
        }
        let lines = text.lowercased().components(separatedBy: "\n").map { line in
            var line = Substring(line)
            while line.hasSuffix(".") { line = line.dropLast() }
            return String(line)
        }
        try check(lines == ["• milk", "• eggs"],
                  "\(step): the sticky is not a bulleted list with milk and eggs: \(text.debugDescription); heard \(dictation.checkHeard.debugDescription)")
        return (id, text)
    }

    private static func firstLaunch(_ coordinator: OverlayCoordinator, _ store: NoteStore,
                                    _ dictation: DictationController) async throws {
        let tutorial = coordinator.tutorial
        let parakeet = ParakeetModel.for(Preferences.speechEngine)
        coordinator.startTutorial(replay: false)
        dictation.checkWarmsUp = true
        dictation.followSettings()
        guard let model = tutorial.model else { throw Failure("the tutorial did not start") }
        // The login item here is a pretend one: a check never touches the Mac's own.
        try check(Preferences.isolated && !LoginItem.isOn, "the check does not start with the pretend login item off")
        try check(model.login.on, "a first launch does not show the login switch on")
        try check(model.guide.current == .reach, "it does not start at the first step")
        try check(tutorial.holdsBackVoiceModel, "the first step does not hold back the voice model's first load")
        try check(!parakeet.isLoaded && !parakeet.checkIsUpdating && dictation.checkReadiness == .warming,
                  "the first step started loading the voice model, or reported it ready before loading")
        try check(model.guide.steps == [.reach, .make, .write, .putAway, .dictate, .shortcut],
                  "with hover on, a shortcut set and dictation on the steps are \(model.guide.steps)")
        guard let window = NSApp.windows.first(where: { $0.title == "Ztickies Tutorial" }), let screen = window.screen else {
            throw Failure("the card has no window")
        }
        try check(window.isVisible && !window.canBecomeKey, "the card's window is hidden or can take the keyboard")
        try check(screen.visibleFrame.contains(window.frame), "the card is not inside the screen's free area")
        try await until({ model.shown }, "the card did not come in")

        // Step 1: the peek opens, as a hover opens it.
        try check(model.hint == "You’ll see a quick look at your stickies with a + button.", "the hover step does not describe the peek")
        try check(model.startAnnouncement.contains("Ztickies works offline."), "the tutorial starts without the offline note")
        coordinator.checkHoldsPeek = true
        coordinator.checkHover(hint: false)
        try check(model.guide.current == .make, "opening the peek did not tick step 1")
        try check(model.text(.make) == "Click the peek to open the full board", "the peek step does not teach opening the board")
        // The spread opens from the peek: still step 2.
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .spread }, "the spread did not open")
        try check(model.guide.current == .make, "opening the spread ticked a step that waits for a new sticky")
        try check(model.text(.make) == "Press ⌃⌥N to make a sticky on the board"
                  && model.hint?.contains("⌘N") == true && model.hint?.contains("+ button") == true,
                  "the make step describes the board shortcut and where the global shortcut puts a sticky")
        try check(model.showsBackdropControls && coordinator.checkSpreadModel?.backdropPreview == BoardBackdropAppearance(),
                  "the board does not start its tutorial preview with the original backdrop")
        let saved = BoardBackdropAppearance.saved
        model.backdrop.tint = 0x22BBEE
        model.backdrop.frosting = 0
        guard let board = coordinator.checkSpreadPanel,
              let blur = board.contentView?.subviews.first(where: { $0 is NSVisualEffectView }) as? NSVisualEffectView else {
            throw Failure("the tutorial board has no native blur layer")
        }
        try check(coordinator.checkSpreadModel?.backdropAppearance == model.backdrop && blur.isHidden,
                  "the backdrop controls do not update the actual glass and tint")
        model.backdrop.frosting = 1
        try check(coordinator.checkSpreadModel?.backdropAppearance.frosting == 1 && BoardBackdropAppearance.saved == saved,
                  "previewing the backdrop changed the saved Settings or failed to update the board")
        if board.isKeyWindow {
            let colours = NSColorPanel.shared
            // The board borrows key while another app is active. A click in the native colour panel
            // activates Ztickies before the panel receives the keyboard.
            NSApp.activate()
            colours.makeKeyAndOrderFront(nil)
            try await until({ colours.isVisible }, "the standard colour panel did not open")
            try await pause(100)
            try check(colours.level.rawValue > window.level.rawValue && coordinator.phase == .spread,
                      "the colour panel fell behind the tutorial or closed the board")
            let tookKey = colours.isKeyWindow
            colours.close()
            if tookKey || NSApp.isActive {
                try await until({ board.isKeyWindow }, "closing the colour panel did not return the board keyboard")
            }
        }
        report("PASS the tutorial previews Clear, Frosted and a picked tint on the actual board without changing Settings")
        // Opening the old sticky is not making one.
        coordinator.checkFocus(0)
        try await until({ coordinator.phase == .focus }, "the old sticky did not open")
        coordinator.checkEscape()
        try await until({ coordinator.phase == .spread && coordinator.checkSpreadModel?.focus == nil }, "the old sticky did not close")
        try check(model.guide.current == .make, "opening an old sticky ticked step 2")
        try check(!parakeet.isLoaded && !parakeet.checkIsUpdating, "the voice model started loading during step 2")

        // Step 2: a new sticky. Step 3: write, then leave it.
        guard let makeKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: board.windowNumber,
                                            context: nil, characters: "n", charactersIgnoringModifiers: "n",
                                            isARepeat: false, keyCode: 45), board.performKeyEquivalent(with: makeKey) else {
            throw Failure("the board did not handle Command-N")
        }
        try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "the new sticky did not open")
        try check(model.guide.current == .write, "a new sticky did not tick step 2")
        try check(model.hint?.contains(TutorialModel.listTyping) == true && coordinator.checkSpreadModel?.backdropPreview == nil,
                  "the writing step omits typed lists or did not restore the saved backdrop")
        try check(parakeet.isLoaded || parakeet.checkIsUpdating, "step 3 did not start loading the built-in model")
        guard let editor = coordinator.checkEditor else { throw Failure("no editor") }
        editor.insertText("Practice words", replacementRange: editor.selectedRange())
        try check(model.guide.current == .write, "typing alone ticked step 3")
        coordinator.checkEscape()
        try await until({ model.guide.current == .putAway }, "leaving the written sticky did not tick step 3")
        try check(coordinator.phase == .spread, "leaving the sticky closed the spread")

        // Step 4: put them away. Step 5: a dictation with a spoken command. Step 6: the shortcut brings them back.
        try await until({ coordinator.checkSpreadModel?.focus == nil }, "the sticky did not return to its place")
        coordinator.checkEscape()
        try await until({ model.guide.current == .dictate }, "putting the stickies away did not tick step 4")
        try await until({ coordinator.phase == .idle }, "the spread did not close")
        try await until(seconds: 90, { parakeet.isLoaded && dictation.checkReadiness == .ready },
                        "the built-in model did not become ready after the writing step; build with the bundled voice model")
        report("PASS the first-launch tutorial holds the model back through step 2 and loads it during the writing step")
        try check(model.text(.dictate) == "Press Control once, let go, then press and hold it while you talk",
                  "the dictation step reads \(model.text(.dictate))")
        // The hint follows the microphone's state, read again at each tutorial event. Reading it never asks.
        let hints: [(DictationFlow.Microphone, String)] = [
            (.notAsked, "Allow the microphone when asked. Then say “New list, milk, next item, eggs” and let go to save."),
            (.denied, "The microphone is off for Ztickies. Turn it on in System Settings, or skip this step."),
            (.granted, "Try saying “New list, milk, next item, eggs” then let go to save two bullets.")]
        for (state, words) in hints {
            dictation.checkMicrophone = state
            tutorial.refreshMicrophone()
            try check(model.hint == words, "with the microphone \(state) the hint reads \(model.hint ?? "nothing")")
            try check(model.announcement == "Step 5 of 6: Press Control once, let go, then press and hold it while you talk",
                      "VoiceOver hears \(model.announcement)")
        }
        // A first launch: the voice model is still getting ready at this step. The hint says so, and changes
        // when the model is ready. The microphone turned off keeps its own hint first.
        let gettingReady = "Dictation is getting ready. Wait a moment, then try."
        try check(model.guide.needsVoiceModel && !tutorial.holdsBackVoiceModel,
                  "the dictation step holds back the voice model's first load")
        dictation.checkSetReadiness(.warming)
        try check(model.hint == gettingReady, "with the model getting ready the hint reads \(model.hint ?? "nothing")")
        dictation.checkMicrophone = .denied
        tutorial.refreshMicrophone()
        try check(model.hint == hints[1].1, "with the microphone off and the model getting ready the hint reads \(model.hint ?? "nothing")")
        dictation.checkMicrophone = .granted
        tutorial.refreshMicrophone()
        try check(model.hint == gettingReady, "with the model getting ready again the hint reads \(model.hint ?? "nothing")")
        dictation.checkSetReadiness(nil)
        try check(model.hint == hints[2].1, "once the model is ready the hint reads \(model.hint ?? "nothing")")
        dictation.checkMicrophone = .denied
        tutorial.handle(.shortcutUsed)
        try check(model.microphone == .denied && model.guide.current == .dictate,
                  "a tutorial event did not read the microphone again, or the shortcut ticked the dictation step")
        dictation.checkMicrophone = .granted
        // The first hold shows why it cannot listen yet. Only releasing it asks, and allowing the microphone
        // leaves the practice step open until a real dictation is saved.
        let requests = dictation.checkMicrophoneRequests
        dictation.checkMicrophone = .notAsked
        dictation.checkMicrophoneAnswer = true
        dictation.hold(.holdBegan)
        try check(dictation.listening.heldChip == .microphoneNotAsked && dictation.checkMicrophoneRequests == requests,
                  "the practice hold showed no microphone chip or asked before release")
        dictation.hold(.holdEnded)
        dictation.checkMicrophone = .granted
        try await until({ dictation.listening.chip == .ready }, "releasing the practice hold did not ask and show Ready")
        dictation.checkMicrophoneAnswer = false
        try check(dictation.listening.heldChip == nil && dictation.checkMicrophoneRequests == requests + 1
                  && model.guide.current == .dictate,
                  "allowing the microphone completed the practice step without saving a sticky")
        // A stale state: the start of the dictation reads it again.
        model.microphone = .notAsked
        let (dictated, _) = try await dictate(dictation, store, "the dictation step") {
            try check(model.microphone == .granted, "the start of a dictation did not read the microphone again")
        }
        try check(model.guide.current == .shortcut, "a saved dictation did not tick the dictation step")
        try check(!model.guide.isComplete, "the tutorial finished before the shortcut was pressed")
        // The last step teaches the double-tap, with the switch for someone who uses Control twice for Dictation.
        try check(model.text(.shortcut) == "Tap Control twice to bring them back", "the last step does not teach the double-tap: \(model.text(.shortcut))")
        try check(model.showsTapSwitch && model.tapNote == "Use Control twice for macOS Dictation? Turn this off",
                  "the double-tap step has no switch or the wrong words: \(model.tapNote)")
        model.setDoubleTap(false)
        try check(!Preferences.doubleTapControl, "the card's switch did not turn the setting off")
        try check(model.text(.shortcut).hasPrefix("Press ") && model.showsTapSwitch,
                  "with the double-tap off the step does not teach the recorded shortcut, or the switch went away: \(model.text(.shortcut))")
        Preferences.doubleTapControl = true
        try check(model.doubleTap, "turning the double-tap on in Settings did not reach the card")
        coordinator.toggleSpread()
        try check(model.guide.isComplete, "the shortcut did not finish the tutorial")
        try check(model.closing == nil, "a first run unexpectedly describes replay cleanup")
        try await until({ coordinator.phase == .spread }, "the spread did not open again")

        // The last page: the switch is shown on, and nothing is registered yet.
        try check(model.login.on && !LoginItem.isOn, "on the last page the switch is off, or the login item was registered before Done")
        // Visual pass block 7: the completion also offers the five extras.
        try check(model.announcement == "Tutorial complete. Open Ztickies when you log in is on. Done keeps it. Five more to try, if you like.",
                  "VoiceOver is not told about the login switch: \(model.announcement)")
        try await moreToTry(coordinator, store, dictation, model, dictated: dictated)
        // Another setting changes: the offer stays.
        tutorial.followSettings()
        try check(model.login.on, "a change of another setting took the login offer away")
        // The Mac refuses: the card stays, says why, and its switch shows what the Mac holds.
        LoginItem.pretendRefusal = Failure("The pretend Mac said no.")
        tutorial.close()
        try check(tutorial.isRunning && !model.login.on && model.loginNote == "The pretend Mac said no." && !LoginItem.isOn,
                  "a refused login item did not keep the card with the reason: \(model.loginNote ?? "no note")")
        LoginItem.pretendRefusal = nil
        // Done with the switch on: the card goes, and only now the login item is registered. On a first
        // launch the sticky that was written stays.
        model.login.set(true)
        tutorial.close()
        try check(LoginItem.isOn, "Done with the switch on did not register the login item")
        try check(!tutorial.isRunning, "Done did not end the tutorial")
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .idle }, "the spread did not close after Done")
        try await pause(400)
        try check(store.notes.count == 4, "after a first launch there should be 4 stickies, not \(store.notes.count)")
        try check(store.notes[dictated] != nil, "the dictated sticky did not stay after a first launch")
        try check(store.doneNotes(on: nil).map(\.id) == [dictated],
                  "the first launch should keep only the sticky explicitly marked Done in that pile")
        try check(!NSApp.windows.contains { $0.title == "Ztickies Tutorial" && $0.isVisible }, "the card's window stayed")
        report("first launch: six steps, each waited for its own action; the dictation saved two bullets, milk and eggs; the written and the dictated stickies stayed; the login item was registered at Done and not before")
    }

    private static func replay(_ coordinator: OverlayCoordinator, _ store: NoteStore, _ actions: SettingsActions) async throws {
        let tutorial = coordinator.tutorial
        let before = Dictionary(uniqueKeysWithValues: store.notes.map { ($0.key, $0.value.rtfData) })
        let orderBefore = store.orderedNotes.map(\.id)
        let doneBefore = Set(store.doneNotes(on: nil).map(\.id))
        let count = store.notes.count
        // The button in Settings.
        actions.replayTutorial()
        guard let model = tutorial.model else { throw Failure("Replay Tutorial did not start the tutorial") }
        try check(model.replay && model.guide.current == .reach, "the replay does not start at the first step")
        // Every start shows the five extras unticked; a replay shows them from the start and says so.
        try check(TutorialGuide.Extra.allCases.allSatisfy { model.guide.stage($0) == .first } && model.guide.extrasLive,
                  "a second start does not show the five rows unticked and live")
        try check(tutorial.checkLastAnnouncement?.hasPrefix("Step 1 of ") == true
                  && tutorial.checkLastAnnouncement?.hasSuffix(" Five more to try are below the steps.") == true,
                  "the replay's opening announcement does not say the extras are below: \(tutorial.checkLastAnnouncement ?? "nothing")")
        report("PASS a replay starts with the five extras unticked under the steps, and VoiceOver hears so")

        // The exercise opens the board before making its practice sticky.
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .spread }, "the practice board did not open")
        coordinator.newSticky()
        try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "the new sticky did not open")
        try check(model.guide.current == .write, "the new-sticky shortcut did not bring the tutorial to step 3")
        try check(model.hint?.hasSuffix("This practice sticky moves to the Done pile at the end.") == true,
                  "the replay does not say where the practice sticky goes")
        guard let practice = tutorial.focused, let editor = coordinator.checkEditor else { throw Failure("no practice sticky") }
        editor.insertText("Replay words", replacementRange: editor.selectedRange())
        // Closing everything while still writing: steps 3 and 4 together.
        coordinator.toggleSpread()
        try await until({ model.guide.current == .dictate }, "closing while writing did not tick steps 3 and 4")
        try await until({ coordinator.phase == .idle }, "the spread did not close")
        try check(store.notes.count == count + 1, "the practice sticky was not saved before the end: \(store.notes.count) stickies")

        // A new sticky for an extra must not take the practice sticky's place in the replay cleanup.
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .spread }, "the board for the extra did not open")
        coordinator.newSticky()
        try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "the extra's sticky did not open")
        guard let extra = tutorial.focused, let extraEditor = coordinator.checkEditor else { throw Failure("no extra sticky") }
        extraEditor.insertText("#today Replay extra", replacementRange: extraEditor.selectedRange())
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .idle && model.guide.stage(.hashtags) == .second }, "the extra's sticky did not save")

        // Skip, part-way: the practice sticky goes to Done, and the extra's sticky stays.
        try check(model.login.on && LoginItem.isOn, "a replay does not show the login item as it is")
        tutorial.close()
        try await pause(400)
        try check(!tutorial.isRunning, "Skip did not end the tutorial")
        try check(LoginItem.isOn, "Skip changed the login item")
        try check(store.notes.count == count + 2 && store.notes[extra]?.plainText == "#today Replay extra",
                  "the extra's sticky did not stay after the replay")
        let completed = Set(store.doneNotes(on: nil).map(\.id))
        try check(completed == doneBefore.union([practice]), "the replay should add only the practice sticky to Done")
        for (id, data) in before { try check(store.notes[id]?.rtfData == data, "a replay changed a sticky that was there before") }
        try check(store.orderedNotes.map(\.id).filter { $0 != extra } == orderBefore, "a replay changed the order of the old stickies")
        report("replay: started from the Settings action; only the practice sticky went to Done, and the hashtag sticky stayed")
    }

    private static func emptySticky(_ coordinator: OverlayCoordinator, _ store: NoteStore) async throws {
        let tutorial = coordinator.tutorial
        coordinator.startTutorial(replay: true)
        guard let model = tutorial.model else { throw Failure("the tutorial did not start a third time") }
        let count = store.notes.count
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .spread }, "the practice board did not open")
        coordinator.newSticky()
        try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "the new sticky did not open")
        coordinator.checkEscape()
        try await until({ model.guide.current == .make }, "an empty sticky, left, did not send the tutorial back to step 2")
        coordinator.toggleSpread()
        try await until({ coordinator.phase == .idle }, "the spread did not close")
        tutorial.close()
        try await pause(300)
        try check(store.notes.count == count, "an empty practice sticky left something behind")
        report("an empty new sticky: back to step 2, nothing left behind")
    }

    /// A replay with a dictation before its step and one at it. The one before does not tick the step and is
    /// not counted later; the one at the step ticks it; both stickies stay after the end.
    private static func dictationOnReplay(_ coordinator: OverlayCoordinator, _ store: NoteStore,
                                          _ dictation: DictationController) async throws {
        let tutorial = coordinator.tutorial
        coordinator.startTutorial(replay: true)
        guard let model = tutorial.model else { throw Failure("the tutorial did not start for the dictation replay") }
        let completed = Set(store.doneNotes(on: nil).map(\.id))
        try check(model.guide.current == .reach && coordinator.phase == .idle, "the dictation replay does not start at step 1 with nothing open")
        let (early, _) = try await dictate(dictation, store, "a dictation before its step")
        try check(model.guide.current == .reach && model.guide.done == 0, "a dictation before its step ticked a step")
        // A replay's extras are live from the start: the floating sticky's Done ticks one before any step.
        try check(coordinator.markDictatedDone(early), "the early dictated sticky could not be marked Done")
        try check(model.guide.stage(.done) == .ticked && model.guide.done == 0 && model.guide.current == .reach,
                  "on a replay, marking a sticky Done before the steps did not tick its row, or moved a step")
        try check(tutorial.checkLastAnnouncement == "Done ticked. 4 more to try.",
                  "VoiceOver heard \(tutorial.checkLastAnnouncement ?? "nothing") for the early tick")
        report("PASS on a replay an extra ticks before any step, and the six steps are untouched")
        // Steps 1 to 4 as the coordinator reports them; the real ones are walked in the first launch.
        for event: TutorialGuide.Event in [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)] {
            tutorial.handle(event)
        }
        try check(model.guide.current == .dictate, "the earlier dictation was counted for the dictation step")
        let (later, _) = try await dictate(dictation, store, "the dictation step on a replay")
        try check(model.guide.current == .shortcut, "a saved dictation did not tick the step on a replay")
        tutorial.handle(.shortcutUsed)
        try check(model.guide.isComplete && model.closing == "The dictated sticky stays.", "the replay's closing note reads \(model.closing ?? "nothing")")
        try check(model.guide.stage(.done) == .ticked && model.guide.extrasLeft == 4,
                  "finishing the six steps changed the extras' ticks")
        try check(model.announcement.hasSuffix("Done keeps it. Four more to try, if you like."),
                  "the replay's completion reads \(model.announcement)")
        // Done closes the card with four rows still to try: nothing about them is required.
        tutorial.close()
        try await pause(400)
        try check(!tutorial.isRunning, "Done did not end the dictation replay")
        try check(store.notes[early] != nil && store.notes[later] != nil, "a dictated sticky did not stay after a replay")
        try check(Set(store.doneNotes(on: nil).map(\.id)) == completed.union([early]),
                  "only the early dictation that was explicitly marked Done should join the pile")
        report("dictation on a replay: one saved before its step did not tick it; one at the step did; both dictated stickies stayed")
    }

    /// The first launch’s optional exercises use disposable notes and the app’s own windows.
    private static func moreToTry(_ coordinator: OverlayCoordinator, _ store: NoteStore, _ dictation: DictationController,
                                  _ model: TutorialModel, dictated: UUID) async throws {
        let tutorial = coordinator.tutorial
        let guide = { model.guide }
        func stages() -> [TutorialGuide.ExtraStage] { TutorialGuide.Extra.allCases.map { guide().stage($0) } }
        func heard(_ words: String, _ step: String) throws {
            try check(tutorial.checkLastAnnouncement == words, "\(step): VoiceOver heard \(tutorial.checkLastAnnouncement ?? "nothing"), not \(words)")
        }
        try check(stages() == [.first, .first, .first, .first, .first] && guide().extrasLive,
                  "the last page does not offer the five rows unticked")
        let first = TutorialGuide.Extra.allCases.map(model.text)
        try check(first == ["Click the dashed + to make a board", "Write #today on a sticky",
                            "Click a sticky’s bottom tick to mark Done", "With the board closed, press ⌃⌥N",
                            "On a board sticky, click Keep on screen (the down arrow)"],
                  "the five rows read \(first)")
        try check(model.moreHint == nil, "with the board open the closed-board hint shows")
        // Closed: one line says how to open the stickies again.
        coordinator.toggleSpread(viaShortcut: false)
        try await until({ coordinator.phase == .idle }, "the spread did not close")
        try check(model.moreHint == "Closed? Go to the top of the screen again.", "closed, the hint reads \(model.moreHint ?? "nothing")")
        coordinator.toggleSpread(viaShortcut: false)
        try await until({ coordinator.phase == .spread }, "the spread did not open again")
        try check(model.moreHint == nil, "open again, the closed-board hint stayed")
        guard let practice = store.notes.values.first(where: { $0.plainText == "Practice words" })?.id else {
            throw Failure("the practice sticky is not in the store")
        }
        func cardIndex(_ id: UUID) -> Int? { coordinator.checkSpreadModel?.cards.firstIndex { $0.id == id.uuidString } }

        // Hashtags: #today written on the practice sticky, then the sticky left.
        try await until({ cardIndex(practice) != nil }, "the practice sticky is not on the board")
        coordinator.checkFocus(cardIndex(practice)!)
        // The sticky was open before, so its document may still name that earlier text view: wait for the one on
        // screen now, with the flight over, as a person does before typing.
        try await until({ coordinator.phase == .focus && coordinator.checkSpreadModel?.focus?.isAnimating == false
                              && coordinator.checkEditor?.window != nil },
                        "the practice sticky did not open")
        guard let editor = coordinator.checkEditor else { throw Failure("no editor") }
        try check(editor.window?.firstResponder === editor && editor.string == "Practice words",
                  "the open practice sticky does not have the keyboard, or reads \(editor.string)")
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.insertText(" #today", replacementRange: editor.selectedRange())
        try check(guide().stage(.hashtags) == .first, "typing a hashtag moved the row before the sticky was left")
        coordinator.checkEscape()
        try await until({ guide().stage(.hashtags) == .second },
                        "leaving a sticky with #today did not move the Hashtags row on: phase \(coordinator.phase), "
                            + "open sticky \(coordinator.checkSpreadModel?.focus == nil ? "none" : "one"), the tutorial's sticky "
                            + "\(tutorial.focused == nil ? "none" : "one"), the sticky reads \(store.notes[practice]?.plainText ?? "nothing")")
        try check(model.text(.hashtags) == "Now click # by the blue +, then #today", "the Hashtags row reads \(model.text(.hashtags))")
        try heard("Now click # by the blue +, then #today", "the Hashtags row's second stage")
        try await until({ coordinator.phase == .spread && coordinator.checkSpreadModel?.focus == nil }, "the sticky did not close")
        coordinator.checkFind(.tag(TagParser.key("today")))
        try check(stages() == [.first, .ticked, .first, .first, .first], "choosing #today did not tick Hashtags alone: \(stages())")
        try heard("Hashtags ticked. 4 more to try.", "Hashtags")
        coordinator.checkFind(.tag(nil))

        // Boards: New Board, a name, then the first bubble.
        coordinator.checkBoardCommand(.new)
        try await until({ coordinator.checkBoardNameShowing }, "New Board did not ask for a name")
        coordinator.checkTypeBoardName("Errands")
        coordinator.checkAcceptBoardName()
        try await until({ guide().stage(.boards) == .second }, "making a board did not move the Boards row on")
        try check(model.text(.boards) == "Now click the first bubble to go back", "the Boards row reads \(model.text(.boards))")
        try heard("Now click the first bubble to go back", "the Boards row's second stage")
        try await pause(600)
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        try check(stages() == [.ticked, .ticked, .first, .first, .first], "opening the first board did not tick Boards: \(stages())")
        try heard("Boards ticked. 3 more to try.", "Boards")
        try await pause(600)

        // Done: the dictated sticky marked Done from its card.
        let alreadyDone = Set(store.doneNotes(on: nil).map(\.id))
        try await until({ cardIndex(dictated) != nil }, "the dictated sticky is not on the first board")
        coordinator.checkPerform(.markDone, on: dictated.uuidString)
        try await until({ guide().stage(.done) == .ticked }, "marking a sticky Done did not tick the Done row")
        try check(stages() == [.ticked, .ticked, .ticked, .first, .first], "Done ticked more than its row: \(stages())")
        try heard("Done ticked. 2 more to try.", "Done")
        try await pause(600)

        // Keep on screen and Put away: click the buttons in the real board window.
        guard let board = coordinator.checkSpreadModel, let panel = coordinator.checkSpreadPanel,
              let index = cardIndex(practice) else { throw Failure("no board card to pin") }
        await DragCheck.clickPinToScreen(index, on: board, in: panel)
        try await until({ guide().stage(.pinToScreen) == .second }, "clicking Keep on screen did not start the exercise")
        try check(coordinator.phase == .spread && model.text(.pinToScreen) == "Now click Put away on the floating sticky",
                  "the board closed or the tutorial did not prompt for Put away")
        try heard("Now click Put away on the floating sticky", "Keep on screen")
        try await until({ board.keptPapers.first?.arrived == true }, "the pinned paper did not arrive")
        // The arrival publishes the button. Give the hosting view a display turn before sending a click.
        try await pause(120)
        guard let paper = board.keptPapers.first else { throw Failure("no pinned paper to put away") }
        await DragCheck.clickPutAway(paper, in: panel)
        try await until({ guide().stage(.pinToScreen) == .ticked && !board.notesOut.contains(practice.uuidString) },
                        "clicking Put away left the exercise at \(guide().stage(.pinToScreen)), board \(coordinator.phase), "
                            + "and sticky \(String(describing: dictation.out.checkStickies.first { $0.note == practice }?.phase))")
        try check(coordinator.phase == .spread, "Put away closed the board")
        try heard("Keep on screen ticked. 1 more to try.", "Put away")

        // The global shortcut's action opens a blank floating sticky and waits for actual typing.
        coordinator.toggleSpread(viaShortcut: false)
        try await until({ coordinator.phase == .idle }, "the board did not close for the pointer exercise")
        try check(model.moreHint == nil, "the tutorial suggests reopening the board for the pointer exercise")
        coordinator.newSticky(viaShortcut: true)
        try await until({ dictation.out.checkEditor?.window?.isKeyWindow == true }, "the floating editor did not take the keyboard")
        guard let floatingEditor = dictation.out.checkEditor else { throw Failure("no floating editor") }
        try check(coordinator.phase == .idle && guide().stage(.newStickyAtPointer) == .second
                  && floatingEditor.string.isEmpty, "the exercise ticked before any text was written")
        try heard("Now type into the sticky at your pointer", "New sticky at the pointer")
        floatingEditor.insertText("Pointer practice", replacementRange: floatingEditor.selectedRange())
        try await until({ guide().stage(.newStickyAtPointer) == .ticked }, "typing did not tick the pointer exercise")
        try heard("All five ticked.", "the last extra")
        dictation.out.putAwayAll()
        try await until({ store.notes.values.contains { $0.plainText == "Pointer practice" } },
                        "the floating practice sticky did not save")
        coordinator.toggleSpread(viaShortcut: false)
        try await until({ coordinator.phase == .spread }, "the board did not reopen after the pointer exercise")
        try check(guide().extrasLeft == 0 && guide().isComplete && tutorial.isRunning, "the extras ended the tutorial or left an unticked row")
        try check(model.announcement == "Tutorial complete. Open Ztickies when you log in is on. Done keeps it.",
                  "with all five done the completion reads \(model.announcement)")
        try check(model.closing == nil, "the extras unexpectedly added a replay cleanup note")
        try check(store.notes[practice] != nil && store.notes[dictated] != nil
                  && Set(store.doneNotes(on: nil).map(\.id)) == alreadyDone.union([dictated]),
                  "only the dictated sticky should move to Done during the extras")
        report("PASS More to try: Hashtags, Boards, Done, Keep on screen and the pointer shortcut ticked on their actions")
    }

    /// The last page's switch, in every way the owner named (Nov 17). The login item is the pretend one.
    private static func loginChoices(_ coordinator: OverlayCoordinator) throws {
        let tutorial = coordinator.tutorial
        let finish: [TutorialGuide.Event] = [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true),
                                             .surface(.none), .dictated, .shortcutUsed]
        func run(replay: Bool, registered: Bool, finished: Bool) throws -> TutorialModel {
            LoginItem.pretend = registered
            tutorial.start(replay: replay, on: nil)
            guard let model = tutorial.model else { throw Failure("the tutorial did not start for the login choices") }
            if finished { finish.forEach { tutorial.handle($0) } }
            try check(model.guide.isComplete == finished, "the tutorial is not at the page the check asked for")
            return model
        }
        let before = tutorial.onLoginItemChange
        var told = 0
        tutorial.onLoginItemChange = { told += 1; before?() }
        defer { tutorial.onLoginItemChange = before; LoginItem.pretend = false }

        // A first launch, skipped: shown on, nothing registered.
        var model = try run(replay: false, registered: false, finished: false)
        try check(model.login.on, "a first launch does not show the switch on")
        tutorial.close()
        try check(!tutorial.isRunning && !LoginItem.isOn && told == 0, "skipping a first launch registered the login item")

        // A first launch, finished with the switch turned off: nothing registered.
        model = try run(replay: false, registered: false, finished: true)
        model.login.set(false)
        tutorial.close()
        try check(!tutorial.isRunning && !LoginItem.isOn && told == 0, "Done with the switch off registered the login item")

        // A replay shows what the Mac holds, and Done changes nothing when the switch was not touched.
        for registered in [false, true] {
            model = try run(replay: true, registered: registered, finished: true)
            try check(model.login.on == registered, "a replay does not show the login item as it is (\(registered))")
            tutorial.close()
            try check(!tutorial.isRunning && LoginItem.isOn == registered && told == 0, "an untouched replay changed the login item (\(registered))")
        }

        // A replay, toggled: Done changes the login item, and Settings is told to read it again.
        model = try run(replay: true, registered: false, finished: true)
        model.login.set(true)
        try check(!LoginItem.isOn, "the switch changed the login item before Done")
        tutorial.close()
        try check(LoginItem.isOn && told == 1, "a replay toggled on did not register, or Settings was not told (\(told))")
        model = try run(replay: true, registered: true, finished: true)
        model.login.set(false)
        tutorial.close()
        try check(!LoginItem.isOn && told == 2, "a replay toggled off did not remove the login item, or Settings was not told (\(told))")

        // Settings changes the login item while the last page shows: the card's switch follows.
        model = try run(replay: false, registered: false, finished: true)
        try LoginItem.set(true)
        tutorial.followSettings()
        try check(model.login.on, "turned on in Settings, the card's switch is off")
        try LoginItem.set(false)
        tutorial.followSettings()
        try check(!model.login.on, "turned off in Settings, the card's switch stayed on")
        tutorial.close()
        try check(!tutorial.isRunning && !LoginItem.isOn && told == 2, "Done after a choice made in Settings changed the login item")
        report("login switch: skipped, turned off, untouched replay, toggled replay and a change in Settings each did what the owner asked")
    }

    /// Pictures of the card at each stage, light and dark.
    private static func stills() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("ZtickiesTutorial", isDirectory: true)
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let events: [(String, Bool, [TutorialGuide.Event])] = [
            ("1-start", false, []),
            ("2-make", false, [.surface(.peek)]),
            ("3-make-closed", false, [.surface(.peek), .surface(.none)]),
            ("4-write-replay", true, [.surface(.peek), .focusBegan(new: true)]),
            ("4b-dictate", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]),
            ("4c-dictate-not-asked", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]),
            ("4d-dictate-denied", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]),
            ("5-shortcut", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]),
            ("5a-dictate-skipped", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none),
                                           .dictationSkipped]),
            ("5b-shortcut-tap-off", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]),
            ("5c-shortcut-recorded", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none)]),
            ("6-done", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none), .shortcutUsed]),
            ("6b-done-login-off", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none), .shortcutUsed]),
            ("6c-done-refused", false, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none), .shortcutUsed]),
            ("7-done-replay", true, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none), .shortcutUsed]),
            ("7b-done-dictated-replay", true, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none),
                                               .dictated, .shortcutUsed]),
            // The tallest card: a replay keeps its six steps open, and the Mac's refusal adds a note under the switch.
            ("7c-done-dictated-refused-replay", true, [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true), .surface(.none),
                                              .dictated, .shortcutUsed])
        ]
        for (name, replay, list) in events {
            for scheme in [ColorScheme.light, .dark] {
                // 5c: the double-tap was already off in Settings, so the card has no switch.
                // 4b, 4c, 7b: the dictation step is offered, by the Control hold; 4c before the Mac has asked.
                let model = TutorialModel(replay: replay, hover: true, shortcut: "⌃⌥Z", doubleTap: !name.hasPrefix("5c"),
                                          loginItem: false, dictation: name.contains("dictate") ? .hold(.control) : nil,
                                          microphone: name.hasPrefix("4c") ? .notAsked : name.hasPrefix("4d") ? .denied : .granted)
                if name.hasPrefix("6b") || name.hasPrefix("6c") || name.hasPrefix("7c") { model.login.set(false) }
                if name.hasPrefix("6c") || name.hasPrefix("7c") { model.loginNote = LoginItem.approvalNote }
                // 5b: the owner turned it off on the card itself.
                if name.hasPrefix("5b") { model.doubleTap = false }
                list.forEach { model.guide.handle($0) }
                model.madePractice = list.contains(.focusBegan(new: true))
                model.shown = true
                let card = TutorialCard(model: model)
                    .padding(Theme.tutorialMargin)
                    .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.82))
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: card)
                renderer.scale = 2
                guard let image = renderer.cgImage,
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw Failure("could not draw the card for \(name)")
                }
                // The still has a margin on both ends; the panel only reserves it at the bottom.
                let heightWithBottomMargin = CGFloat(image.height) / renderer.scale - Theme.tutorialMargin
                try check(heightWithBottomMargin <= Theme.tutorialHeightRoom,
                          "the tutorial needs \(heightWithBottomMargin) pt for \(name), more than its window allows")
                try png.write(to: out.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
        report("folder \(out.path)")
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    private static func pause(_ milliseconds: Int) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    private static func wait(seconds: Double = 5, _ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds * 40) {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func until(seconds: Double = 5, _ predicate: @escaping @MainActor () -> Bool,
                              _ reason: @autoclosure () -> String) async throws {
        if await !wait(seconds: seconds, predicate) { throw Failure(reason()) }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw Failure(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesTutorialCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
