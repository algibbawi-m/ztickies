#if DEBUG
import AppKit
import AVFoundation
import CryptoKit
import SwiftUI
import ZtickiesCore

/// v2 dictation: tap, then hold Control, speak, let go, and a new sticky is saved. Run with
/// `-ZtickiesDictationCheck YES`. Made-up notes in a temporary folder, settings in memory. It never opens the
/// microphone: the spoken fixture is played to no one through an audio player node and captured by the same
/// tap, conversion and loudness code the microphone uses (orchestrator's ruling 6), or fed from the file.
/// It fails if the microphone's permission changes or its input node is touched. The Control key is made up,
/// through the listener's own path. Ends with PASS and exit 0, or FAIL and exit 1.
///
/// The built-in engine (Parakeet) first: its files and offline mode, the "getting ready" hold, its launch
/// load, the steps below, a 28 s fixture through its window, and residency across idle, wake and Settings
/// changes. Then Apple's engine, the other choice in Settings, on the menu path.
///
/// `-ZtickiesDictationModel parakeetUltra` runs the Parakeet steps on Parakeet Ultra instead, from the Debug
/// gate folder (model-picker plan, task A4: build with ZTICKIES_GATE_MODEL=parakeet-ultra).
@MainActor
enum DictationCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesDictationCheck") }

    /// Whether the run includes the open board's session steps (`boardSession`, plan
    /// `docs/plans/2026-11-18-open-board-pointer-plan.md` section 6). On since a dictation with the pointer on a
    /// card goes onto that card (that plan's task 12).
    static let runsBoardSessionSteps = true

    /// Whether the run includes the real-path caret steps of the open-board plan (6c by the Esc key, 6d, 6e): a real
    /// dictation with a sticky in Focus, whose toast shows over Focus and whose Undo goes through the editor (R16),
    /// and whose words are kept when Focus ends or the board goes while it listens (R15). On since a dictation in
    /// Focus goes to the caret (that plan's task 19). Steps 6a to 6c drive the editor's live words directly and
    /// always run; step 6 is the real Control hold.
    static let runsCaretPathSteps = true

    /// The Parakeet build the check runs: the built-in one unless `-ZtickiesDictationModel` names another.
    /// Nil: the flag names no Parakeet build.
    static var parakeetKind: SpeechEngineKind? {
        guard let name = UserDefaults.standard.string(forKey: "ZtickiesDictationModel") else { return .parakeetV2 }
        guard let kind = SpeechEngineKind(rawValue: name), kind != .apple else { return nil }
        return kind
    }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Dictation-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        for index in (1...2).reversed() { try store.create(text: "Dictation sample \(index)", color: .butter) }
        report("isolated fixture ready: 2 stickies; the owner's notes and settings untouched; the microphone is never opened")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?, controlTap: ControlTapListener,
                               dictation: DictationController?, statusItem: StatusItemController?) {
        guard isRequested, let store, let dictation else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let run = Run(coordinator: coordinator, store: store, controlTap: controlTap, dictation: dictation,
                          statusItem: statusItem)
            do {
                let summary = try await run.all()
                report("PASS v2 dictation: \(summary)")
                NSApp.terminate(nil)
            } catch {
                report("FAIL \(error.localizedDescription)")
                exit(1)
            }
        }
    }

    private struct CheckError: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    @MainActor
    private final class Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore
        let controlTap: ControlTapListener
        let dictation: DictationController
        let statusItem: StatusItemController?
        let fixture: URL?
        /// The made-up clock and other-input count the Control key is fed with.
        var clock = ProcessInfo.processInfo.systemUptime
        var input: UInt64 = 0
        /// The other-input count the out stickies' clock reads: fixed, unless the back-to-work step raises it.
        var outInput: UInt64 = 0
        /// The notes the out-sticky steps saved, in order.
        var outSaved: [UUID] = []

        init(coordinator: OverlayCoordinator, store: NoteStore, controlTap: ControlTapListener,
             dictation: DictationController, statusItem: StatusItemController?) {
            self.coordinator = coordinator
            self.store = store
            self.controlTap = controlTap
            self.dictation = dictation
            self.statusItem = statusItem
            fixture = Bundle.main.url(forResource: "dictation-check", withExtension: "m4a")
            longFixture = Bundle.main.url(forResource: "dictation-check-long", withExtension: "m4a")
            kind = DictationCheck.parakeetKind ?? .parakeetV2
            parakeet = ParakeetModel.for(kind)
        }

        let longFixture: URL?
        /// The load after the failed-load step: a load once the first is done.
        var reloadTime: TimeInterval?
        /// The Parakeet build under test, and its name in the report.
        let kind: SpeechEngineKind
        let parakeet: ParakeetModel
        var modelName: String { kind == .parakeetUltra ? "Parakeet Ultra" : "the built-in model" }

        var listening: ListeningModel { dictation.listening }

        func all() async throws -> String {
            let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            guard MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the microphone's input node was touched at launch") }
            if UserDefaults.standard.bool(forKey: "ZtickiesCheckHandsOnFixAWord") {
                guard let screen = NSScreen.main else { throw CheckError("the Mac has no screen for the two papers") }
                dictation.checkMicrophone = .denied
                try await handsOnFixAWord(on: screen)
                guard microphone == AVCaptureDevice.authorizationStatus(for: .audio),
                      MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the hands-on editor check touched the microphone") }
                return "hands-on floating editor, both edits saved"
            }
            guard let fixture else { throw CheckError("the fixture dictation-check.m4a is not in the Debug app") }
            guard let longFixture else { throw CheckError("the fixture dictation-check-long.m4a is not in the Debug app") }
            guard DictationCheck.parakeetKind != nil else {
                throw CheckError("-ZtickiesDictationModel names no Parakeet build; use parakeetV2 or parakeetUltra")
            }
            report("the Parakeet build under test: \(modelName) (\(kind.rawValue)), from \(parakeet.folder?.lastPathComponent ?? "no folder")")
            dictation.checkMicrophone = .granted
            // The Parakeet build under test, the built-in one by default (isolated: only the check's memory changes).
            Preferences.speechEngine = kind
            // The check drives the gesture itself, so the Mac's own state must not decide it: with the screen
            // locked, secure keyboard entry is on and every hold would be refused. Step 9 turns each one on.
            controlTap.checkVoiceOver = false
            controlTap.checkSecureInput = false
            // Out stickies (sticky-stays plan, section 6): the check says where the pointer is, and holds the
            // count of input elsewhere still, so neither the owner's typing nor the check's own made-up presses
            // count as "back to work". The back-to-work step raises the count itself.
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw CheckError("the Mac has no screen") }
            dictation.out.checkHoldsPointer = true
            dictation.out.checkPointer = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            dictation.out.checkInputCount = outInput

            if UserDefaults.standard.bool(forKey: "ZtickiesCheckIdleMemory") {
                try await tenMinuteIdle(fixture)
                guard microphone == AVCaptureDevice.authorizationStatus(for: .audio),
                      MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the idle check touched the microphone") }
                return "short dictation saved after ten idle minutes"
            }

            // 1. The built-in model: every file complete, offline mode on before the first load, the "getting
            // ready" hold, then its one long first load. A check never fetches anything.
            let loadTime = try await parakeetReady()

            if UserDefaults.standard.bool(forKey: "ZtickiesCheckOnlySpokenFormatting") {
                try await spokenFormatting()
                try await spokenMarksAndChecklist()
                guard microphone == AVCaptureDevice.authorizationStatus(for: .audio),
                      MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the formatting check touched the microphone") }
                return "spoken formatting saved on a disposable sticky"
            }

            // A shorter diagnostic through the same guarded app and the same steps as the full check.
            if UserDefaults.standard.bool(forKey: "ZtickiesCheckOnlySayMore") {
                try await floatingPair(fixture, on: screen)
                guard microphone == AVCaptureDevice.authorizationStatus(for: .audio),
                      MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the floating-pair check touched the microphone") }
                return "floating Say more only"
            }

            if UserDefaults.standard.bool(forKey: "ZtickiesCheckOnlyFixAWord") {
                try await fixAWord(fixture, on: screen)
                try await checkPauses()
                guard microphone == AVCaptureDevice.authorizationStatus(for: .audio),
                      MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the floating editor check touched the microphone") }
                return "floating Fix a word only"
            }

            try await refusedHolds(on: screen)

            // 2. The menu, with the fixture played through the microphone's own tap code.
            try await menuPath(fixture, "the menu path")

            // 3. Tap, then hold Control, with the same played fixture; let go after it is done.
            var firstWords: TimeInterval = 0
            var ready: TimeInterval = 0
            var heard = ""
            var shortDistance = 0
            try await sameKeyWindow("the hold path") {
                let played = try PlayedFileSource(url: fixture)
                dictation.checkMakeSource = { played }
                heard = try await saving("the hold path") {
                    await tapThenHold()
                    let start = ProcessInfo.processInfo.systemUptime
                    guard dictation.isDictating, !coordinator.state.isSpreadOpen else {
                        throw CheckError("tap, then hold did not start dictation with the board closed")
                    }
                    try await wait(5, "the engine to be ready under the hold") { self.listening.stage == .listening }
                    ready = ProcessInfo.processInfo.systemUptime - start
                    try await wait(5, "the first words of the hold") { !self.listening.provisional.isEmpty || !self.listening.confirmed.isEmpty }
                    firstWords = ProcessInfo.processInfo.systemUptime - start
                    try await wait(10, "the fixture to finish playing under the hold") { played.isDone }
                    letGo()
                }
                try words(heard, "the hold path")
                shortDistance = Self.editDistance(Self.words(of: heard), Self.words(of: Self.shortScript))
                report("PASS tap, then hold Control keeps the board closed and saves \"\(heard)\"; first words \(String(format: "%.2f", firstWords)) s after the hold qualified (engine ready after \(String(format: "%.2f", ready)) s); \(shortDistance) words off its script")
            }

            // 4. Another key during the hold cancels: nothing saved, the drop goes.
            try await sameKeyWindow("the cancel") {
                dictation.checkMakeSource = { AudioFileSource(url: fixture, silenceAfter: 2) }
                let before = Set(store.notes.keys)
                await tapThenHold()
                try await wait(5, "the drop to start listening for the cancel") { self.listening.stage == .listening }
                input += 1
                clock += 0.5
                controlTap.checkTick(at: clock, otherInput: input)
                try await wait(2, "the cancelled drop to go") { self.listening.stage == .hidden && !self.dictation.isDictating }
                letGo()
                try await settle(1.5)
                guard Set(store.notes.keys) == before else { throw CheckError("a cancelled hold saved a sticky") }
                report("PASS a key during the hold cancels: no sticky, the drop is hidden")
            }

            // 5. The double-tap still opens the board and starts nothing; a plain hold starts nothing.
            try await sameKeyWindow("the double-tap") {
                doubleTap()
                try await wait(5, "the double-tap to open the board") { self.coordinator.state.isSpreadOpen }
                guard !dictation.isDictating, listening.stage == .hidden else { throw CheckError("the double-tap started dictation") }
                try await settle(0.5)
                doubleTap()
                try await wait(5, "the second double-tap to put the board away") { self.coordinator.phase == .idle }
                clock += 2
                controlTap.checkModifiers(control: true, other: false, at: clock, otherInput: input)
                controlTap.checkTick(at: clock + 0.5, otherInput: input)
                controlTap.checkTick(at: clock + 1.5, otherInput: input)
                guard !dictation.isDictating, listening.stage == .hidden else { throw CheckError("a plain hold of Control started dictation") }
                controlTap.checkModifiers(other: false, at: clock + 2, otherInput: input)
                report("PASS a Control double-tap opens and closes the board with no dictation; a plain hold of Control starts nothing")
            }

            try await sameKeyWindow("the independent Option gesture") {
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                let spoken = try await saving("Option with no editable destination") {
                    await tapThenHold(.option)
                    guard dictation.target == .otherApp, dictation.isDictating, !coordinator.state.isSpreadOpen else {
                        throw CheckError("tap, then hold Option did not start the text-cursor action")
                    }
                    try await wait(10, "the Option fixture to finish") { source.isDone }
                    letGo()
                }
                try words(spoken, "the Option fallback sticky")

                let before = Set(store.notes.keys)
                var delivered: [String] = []
                dictation.checkInsertOtherApp = {
                    delivered.append($0)
                    return true
                }
                defer { dictation.checkInsertOtherApp = nil }
                let insertion = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { insertion }
                await tapThenHold(.option)
                try await wait(10, "the text-cursor recording to finish") { insertion.isDone }
                letGo()
                try await wait(10, "the text-cursor dictation to finish") { !self.dictation.isDictating }
                guard delivered.count == 1, Set(store.notes.keys) == before else {
                    throw CheckError("successful Option delivery did not insert once without making a sticky")
                }
                try words(delivered[0], "the text-cursor dictation")
                report("PASS Option routes words to the text cursor or saves a new sticky on fallback; Control remains independent")
            }

            // 6. Board open, a sticky in Focus: a held dictation goes in at the caret (open-board plan, R18).
            try await caretByHold(fixture)

            // 7. Silence saves nothing; sleep keeps every word shown, though none is confirmed yet (ruling 10).
            try await sameKeyWindow("silence") {
                let silent = AudioFileSource.silent(seconds: 2)
                dictation.checkMakeSource = { silent }
                let before = Set(store.notes.keys)
                coordinator.checkHoldsPeek = true
                defer { coordinator.checkHoldsPeek = false }
                coordinator.checkHover(hint: false)
                try await wait(5, "the peek before dictation") { self.coordinator.phase == .peek }
                await tapThenHold()
                try await wait(5, "the silent session to start listening") { self.listening.stage == .listening }
                guard case .out(let id) = dictation.target, out.checkPanel(id)?.isVisible == true else {
                    throw CheckError("dictation from the peek did not open a sticky under the pointer")
                }
                try await wait(3, "the peek to close during the hold") { self.coordinator.phase == .idle }
                try await wait(5, "the silence to finish") { silent.isDone }
                letGo()
                try await wait(5, "the silent session to end") { !self.dictation.isDictating }
                try await settle(0.5)
                guard Set(store.notes.keys) == before else { throw CheckError("a silent session saved a sticky") }
                report("PASS starting a hold in the peek closes it and opens a floating sticky; silence leaves the store untouched")
            }
            var shownAtSleep = ""
            try await sameKeyWindow("the interruption") {
                // 6 s of silence: the built-in engine confirms nothing from less than 6 s of audio
                // (ParakeetWindow.Config.standard), and the sentence is under 2 s. The sleep comes while every
                // word is still provisional: the short dictation a lid close used to lose.
                let source = AudioFileSource(url: fixture, silenceAfter: 6)
                dictation.checkMakeSource = { source }
                let saved = try await saving("the interruption", sentUp: true) {
                    dictation.menuAction()
                    try await wait(10, "the sentence to be fed before the interruption") { source.fedSeconds >= 2 }
                    try await wait(5, "words shown before the interruption") { !self.listening.provisional.isEmpty }
                    guard listening.confirmed.isEmpty else {
                        throw CheckError("words were confirmed before the interruption: the step no longer cuts off an unconfirmed dictation")
                    }
                    shownAtSleep = listening.provisional
                    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
                }
                guard saved == shownAtSleep else {
                    throw CheckError("after sleep the sticky says \"\(saved)\", not the words shown \"\(shownAtSleep)\"")
                }
                report("PASS silence saves nothing; going to sleep before any word is confirmed saves every word shown (\"\(saved)\")")
            }
            // The interruption saves immediately while a preview already using the model may still be retiring.
            try await wait(5, "the model to finish the interrupted preview") { self.dictation.checkReadiness == .ready }
            // Quit, logout or restart during a menu dictation: the app's own quit step ends it as sleep does, so
            // every word shown is in the store before the quit goes on. The app does not quit here.
            var shownAtQuit = ""
            try await sameKeyWindow("the quit") {
                let source = AudioFileSource(url: fixture, silenceAfter: 6)
                dictation.checkMakeSource = { source }
                let saved = try await saving("the quit", sentUp: true) {
                    dictation.menuAction()
                    try await wait(10, "the sentence to be fed before the quit") { source.fedSeconds >= 2 }
                    try await wait(5, "words shown before the quit") { !self.listening.provisional.isEmpty }
                    guard listening.confirmed.isEmpty else {
                        throw CheckError("words were confirmed before the quit: the step no longer cuts off an unconfirmed dictation")
                    }
                    shownAtQuit = listening.provisional
                    guard coordinator.flushForTermination() else {
                        throw CheckError("the quit was cancelled although the dictation's words could be saved")
                    }
                    guard !dictation.isDictating else { throw CheckError("the dictation still ran after the quit's flush") }
                }
                guard saved == shownAtQuit else {
                    throw CheckError("after the quit the sticky says \"\(saved)\", not the words shown \"\(shownAtQuit)\"")
                }
                report("PASS quitting during a dictation saves every word shown before the quit goes on (\"\(saved)\")")
            }
            // This fixture keeps the process alive after simulating quit and immediately starts a new hold.
            try await wait(5, "the model to finish the preview after the simulated quit") { self.dictation.checkReadiness == .ready }

            // 8. The menu during a hold stops it once; the time limit saves by itself.
            try await sameKeyWindow("the menu during a hold") {
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                let before = Set(store.notes.keys)
                await tapThenHold()
                try await wait(10, "the fixture to be fed under the hold") { source.isDone }
                dictation.menuAction()
                letGo()
                try await wait(5, "the hold stopped from the menu to end") { !self.dictation.isDictating }
                try await settle(1)
                let added = Set(store.notes.keys).subtracting(before)
                guard added.count == 1 else { throw CheckError("the menu during a hold saved \(added.count) stickies, not 1") }
            }
            try await sameKeyWindow("the time limit") {
                dictation.checkSetLimit(2)
                defer { dictation.checkSetLimit(Motion.dictationLimit) }
                dictation.checkMakeSource = { AudioFileSource(url: fixture, silenceAfter: 4) }
                let start = ProcessInfo.processInfo.systemUptime
                _ = try await saving("the time limit") {
                    dictation.menuAction()
                    try await wait(6, "the 2 s limit to end the session") { !self.dictation.isDictating }
                }
                let took = ProcessInfo.processInfo.systemUptime - start
                guard took >= 2, took < 2 + Motion.dictationTail + Motion.dictationConfirmWait + 0.5 else {
                    throw CheckError("a 2 s limit ended the session after \(String(format: "%.2f", took)) s")
                }
                report("PASS the menu during a hold saves one sticky, not two; a 2 s limit saved by itself after \(String(format: "%.2f", took)) s")
            }

            // The open board follows the pointer: the session steps of the open-board plan (section 6).
            if DictationCheck.runsBoardSessionSteps {
                try await boardSession(fixture)
                try await glassSession(fixture)
                try await toolbarSession(fixture)
                try await caretSession(fixture)
            }

            // 8c. With the board closed, a dictated sticky stays out under the pointer (sticky-stays plan, 6).
            let outSummary = try await outStickies(fixture, on: screen)
            try await fixAWord(fixture, on: screen)

            // 9. Paused under VoiceOver and in a password field; no notes folder opens nothing.
            try await checkPauses()

            // 10. Parakeet's window over a long dictation; staying ready through idle and wake; a failed load.
            let long = try await longDictation(longFixture)
            try await residency(fixture)

            // 11. Apple's engine, the other choice in Settings: installed, and the menu path hears the same words.
            var retainedForSession = false
            let savedWhileSwitching = try await quickSave("dictation during an engine change", fixture) {
                Preferences.speechEngine = .apple
                retainedForSession = parakeet.isLoaded
            }
            guard retainedForSession else { throw CheckError("changing the engine unloaded the model under its session") }
            try words(savedWhileSwitching, "dictation during an engine change")
            try await wait(5, "Parakeet to unload when Apple's engine is picked") {
                !self.parakeet.isLoaded && !self.parakeet.checkIsUpdating
            }
            report("PASS choosing Apple's engine lets Parakeet finish its active dictation and then unloads it")
            try await wait(5, "the answer to whether Apple's English speech model is installed") { self.dictation.checkReadiness != nil }
            guard dictation.checkReadiness == .ready else {
                throw CheckError("Apple's English speech model is not installed on this Mac; a check never fetches it")
            }
            report("PASS Apple's English speech model is installed (read, never fetched)")
            try await menuPath(fixture, "the menu path on Apple's engine")

            // 12. The microphone was never asked for nor opened.
            guard AVCaptureDevice.authorizationStatus(for: .audio) == microphone else {
                throw CheckError("the microphone's permission changed during the check")
            }
            guard MicrophoneCapture.inputNodeUses == 0 else { throw CheckError("the microphone's input node was touched") }
            report("PASS the microphone was never opened and its permission never changed; the key window never moved")
            guard let panel = dictation.window?.panel else { throw CheckError("the listening window was never made") }
            guard !panel.canBecomeKey, !panel.canBecomeMain else { throw CheckError("the listening panel can become key") }
            guard panel.ignoresMouseEvents else { throw CheckError("the listening panel takes clicks at rest") }
            report("PASS the listening panel can never become key and lets every click through at rest")
            let reload = reloadTime.map(format) ?? "none"
            return "\(modelName): \"\(heard)\" (\(shortDistance) words off its script), first words \(String(format: "%.2f", firstWords)) s after the hold qualified; first load \(format(loadTime)) s, a later load \(reload) s; \(long); \(outSummary)"
        }

        // MARK: The built-in engine

        /// Every model file complete (SHA-256 against the manifest), offline mode on before the first load, a hold
        /// while warming records nothing and says "getting ready", then the one long first load. Returns its time.
        func parakeetReady() async throws -> TimeInterval {
            let fix = kind == .parakeetUltra
                ? "Parakeet Ultra is not in the Debug app's gate folder; run scripts/fetch-model.sh --model parakeet-ultra, then build Debug with ZTICKIES_GATE_MODEL=parakeet-ultra"
                : "the Parakeet model is not in the Debug app; run scripts/fetch-model.sh, then build again"
            guard let folder = parakeet.folder,
                  let manifestURL = Bundle.main.url(forResource: parakeet.manifestName, withExtension: "manifest"),
                  let manifest = try? ModelManifest(parsing: String(contentsOf: manifestURL, encoding: .utf8)),
                  !manifest.entries.isEmpty else { throw CheckError(fix) }
            for entry in manifest.entries {
                guard let sum = Self.sha256(of: folder.appendingPathComponent(entry.path)) else {
                    throw CheckError("\(entry.path) is missing: \(fix)")
                }
                guard sum == entry.sha256 else { throw CheckError("\(entry.path) is damaged (SHA-256 \(sum)): \(fix)") }
            }
            report("PASS \(modelName) is complete: \(manifest.entries.count) files, \(manifest.totalSize) bytes, every SHA-256 as the manifest says")

            guard parakeet.offlineModeIsOn, !parakeet.isLoaded, parakeet.lastLoad == nil else {
                throw CheckError("FluidAudio's offline mode was not on before the first load")
            }
            report("PASS FluidAudio's offline mode is on before the first load")

            // Use the ordinary launch/settings path before a hold. Slow the load for the getting-ready check.
            guard dictation.checkReadiness == .warming else {
                throw CheckError("an unloaded Parakeet model did not report warming")
            }
            dictation.checkWarmsUp = true
            parakeet.checkLoadDelay = 4
            defer { parakeet.checkLoadDelay = nil }
            dictation.followSettings()
            guard parakeet.checkIsUpdating else {
                throw CheckError("following launch settings did not start loading the model")
            }
            try await sameKeyWindow("the hold while warming") {
                var made = 0
                dictation.checkMakeSource = { made += 1; return AudioFileSource.silent() }
                let before = Set(store.notes.keys)
                await tapThenHold()
                try await wait(2, "the getting-ready chip") { self.listening.heldChip == .modelWarming }
                letGo()
                guard listening.visibleChip == nil else { throw CheckError("the getting-ready chip stayed after release") }
                guard !dictation.isDictating, made == 0, MicrophoneCapture.inputNodeUses == 0 else {
                    throw CheckError("a hold while the model was warming opened the audio or started dictation")
                }
                try await settle(0.5)
                guard Set(store.notes.keys) == before else { throw CheckError("a hold while warming saved a sticky") }
                report("PASS while the model warms up, a hold records nothing and says \"getting ready\" until release")
            }

            try await wait(90, "the launch warm-up (\(modelName)'s first load)") {
                self.parakeet.isLoaded && self.dictation.checkReadiness == .ready
            }
            guard let elapsed = parakeet.lastLoad else {
                throw CheckError("the launch warm-up finished without a load time")
            }
            let took = max(0, elapsed - 4)
            report("PASS launch settings start the warm-up before a hold: it loaded \(modelName) in \(format(took)) s excluding the check delay; dictation is ready")
            return took
        }

        /// The actual window, with made-up permission and shortcut input so no Mac prompt is involved.
        func refusedHolds(on screen: NSScreen) async throws {
            guard let window = dictation.window else { throw CheckError("no listening window for refused holds") }
            let previousSource = dictation.checkMakeSource
            let previousKeys = DictateKeys.pretend
            let previousMode = Preferences.dictateWith
            defer {
                dictation.cancelFromDrop()
                dictation.checkPointer = nil
                dictation.checkRecordedKeysInputCount = nil
                dictation.checkMicrophone = .granted
                dictation.checkMicrophoneAnswer = false
                dictation.checkMakeSource = previousSource
                dictation.checkSetReadiness(nil)
                DictateKeys.pretend = previousKeys
                Preferences.dictateWith = previousMode
            }
            var audioSources = 0
            dictation.checkMakeSource = { audioSources += 1; return AudioFileSource.silent() }
            let notes = Set(store.notes.keys)
            let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
            dictation.checkPointer = point
            Preferences.dictateWith = .hold
            dictation.checkSetReadiness(.ready)
            dictation.checkMicrophone = .notAsked
            dictation.checkMicrophoneAnswer = true
            let requests = dictation.checkMicrophoneRequests

            try await sameKeyWindow("the refusal chips by the pointer") {
                await tapThenHold()
                guard listening.heldChip == .microphoneNotAsked, window.panel.isVisible,
                      window.geometry.chipFrame.midX == point.x, window.geometry.chipFrame.maxY < point.y,
                      window.panel.frame.contains(window.geometry.chipFrame) else {
                    throw CheckError("the first hold did not show the microphone chip by the pointer")
                }
                // Longer than the timer used for an ordinary chip.
                try await settle(Motion.dictationChip + Motion.dictationInputPoll)
                guard listening.heldChip == .microphoneNotAsked, dictation.checkMicrophoneRequests == requests else {
                    throw CheckError("the first-hold chip expired while held, or the hold requested the microphone")
                }
                letGo()
                guard listening.heldChip == nil else { throw CheckError("releasing Control left the first-hold chip up") }
                try await wait(2, "the Ready chip after Control is released") {
                    self.listening.chip == .ready && self.listening.readyWay == .hold(.control)
                }
                guard dictation.checkMicrophoneRequests == requests + 1 else {
                    throw CheckError("the clean Control release did not request the microphone exactly once")
                }

                await tapThenHold()
                input += 1
                controlTap.checkTick(at: clock + Motion.dictationInputPoll, otherInput: input)
                letGo()
                guard listening.visibleChip == nil, dictation.checkMicrophoneRequests == requests + 1 else {
                    throw CheckError("a cancelled Control hold kept its chip or asked for the microphone")
                }

                dictation.checkMicrophone = .denied
                await tapThenHold()
                guard listening.heldChip == .microphoneOff else { throw CheckError("a denied hold showed no chip") }
                letGo()
                guard listening.heldChip == nil, listening.chip == .microphoneOff,
                      window.geometry.chipButtonFrame.width == Theme.listeningChipButtonWidth else {
                    throw CheckError("releasing a denied hold did not leave its Settings button")
                }

                let shortcut = "⌃⌥D"
                DictateKeys.pretend = shortcut
                Preferences.dictateWith = .keys
                dictation.checkRecordedKeysInputCount = 0
                dictation.checkMicrophone = .notAsked
                dictation.keysDown()
                guard listening.heldChip == .microphoneNotAsked else { throw CheckError("the first shortcut hold showed no chip") }
                // A click at key-up must count even though the click poll has not run yet.
                dictation.checkRecordedKeysInputCount = 1
                dictation.keysUp()
                guard listening.visibleChip == nil, dictation.checkMicrophoneRequests == requests + 1 else {
                    throw CheckError("a clicked shortcut hold kept its chip or asked for the microphone")
                }

                dictation.keysDown()
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
                dictation.keysUp()
                guard listening.visibleChip == nil, dictation.checkMicrophoneRequests == requests + 1 else {
                    throw CheckError("sleep left the shortcut hold's chip up or let key-up ask for the microphone")
                }

                dictation.keysDown()
                dictation.keysUp()
                try await wait(2, "the Ready chip after the recorded shortcut is released") {
                    self.listening.chip == .ready && self.listening.readyWay == .keys(shortcut)
                }
                guard listening.heldChip == nil, dictation.checkMicrophoneRequests == requests + 2,
                      !dictation.isDictating, audioSources == 0, Set(store.notes.keys) == notes else {
                    throw CheckError("a refused hold opened audio, saved a sticky, or requested the microphone at the wrong time")
                }
            }
            report("PASS refusal chips stay by the pointer during a hold; cancel and sleep clear them; a clean first release asks once and Ready names its shortcut")
        }

        /// The markers of the long fixture, in the order of its script (scripts/dictation-fixture.sh).
        static let markers = ["plumber", "kitchen", "parcel", "restaurant", "library", "birthday", "dentist", "cleaning",
                              "petrol", "invoice", "landlord", "tomatoes", "garden", "tent", "torch", "camping"]

        /// About 28 s of notes in real time through the menu: every marker once, in order; several commits; no
        /// slow pass; confirmed words only ever grow.
        func longDictation(_ fixture: URL) async throws -> String {
            var summary = ""
            try await sameKeyWindow("the long dictation") {
                let played = try PlayedFileSource(url: fixture)
                dictation.checkMakeSource = { played }
                ParakeetEngine.checkPassTimes = []
                ParakeetEngine.checkCommits = []
                var seen: [String] = []
                var released: TimeInterval = 0
                let saved = try await saving("the long dictation") {
                    dictation.menuAction()
                    try await wait(5, "the drop to start listening for the long dictation") { self.listening.stage == .listening }
                    try await wait(60, "the long fixture to finish playing") {
                        let confirmed = self.listening.confirmed
                        if confirmed != seen.last ?? "" { seen.append(confirmed) }
                        return played.isDone
                    }
                    released = ProcessInfo.processInfo.systemUptime
                    dictation.menuAction()
                }
                let releaseToSaved = ProcessInfo.processInfo.systemUptime - released
                let tokens = Self.words(of: saved)
                // The saved text against the spoken script (ruling 9), never against a run: within 2 words.
                let distance = Self.editDistance(tokens, Self.words(of: Self.script))
                guard distance <= 2 else {
                    throw CheckError("the long dictation differs from its script by \(distance) words, not 2 or fewer: the sticky says \"\(saved)\"")
                }
                try Self.noWordTwice(tokens, saved, "the long dictation")
                var last = -1
                for marker in Self.markers {
                    let at = tokens.indices.filter { tokens[$0] == marker }
                    guard at.count == 1 else {
                        throw CheckError("the long dictation has \"\(marker)\" \(at.count) times, not once: the sticky says \"\(saved)\"")
                    }
                    guard at[0] > last else {
                        throw CheckError("the long dictation has \"\(marker)\" out of order: the sticky says \"\(saved)\"")
                    }
                    last = at[0]
                }
                let commits = ParakeetEngine.checkCommits.count
                guard commits >= 3 else { throw CheckError("the long dictation confirmed words \(commits) times, not 3 or more") }
                let slowest = ParakeetEngine.checkPassTimes.max() ?? 0
                guard slowest <= 0.5 else { throw CheckError("the slowest pass took \(format(slowest)) s, over 0.5 s") }
                // While the key is held, confirmed words only grow. At the release the last pass over the whole
                // session may change them once (ruling 9): the saved text is not held to them.
                let shown = seen.filter { !$0.isEmpty }
                for (text, next) in zip(shown, shown.dropFirst()) where !next.hasPrefix(text) {
                    throw CheckError("confirmed words changed on the slip: \"\(text)\" then \"\(next)\"")
                }
                let lastPass = ParakeetEngine.checkLastPass.map(format) ?? "none"
                summary = "long dictation: \(distance) words off its script, \(Self.markers.count) markers once each in order, \(commits) commits, \(ParakeetEngine.checkPassTimes.count) passes, slowest \(format(slowest)) s, last pass \(lastPass) s, release to saved \(format(releaseToSaved)) s"
                report("PASS the long dictation saves \"\(saved)\": \(distance) words off its script, no word twice in a row, every marker once, in order; \(commits) commits, \(ParakeetEngine.checkPassTimes.count) passes, slowest pass \(format(slowest)) s; confirmed words only grew while held (\(shown.count) seen); last pass over the whole session \(lastPass) s; release to saved \(format(releaseToSaved)) s")
            }
            try await sameKeyWindow("the ten-times backlog") {
                let line = try await backlog(fixture)
                summary += "; " + line
            }
            return summary
        }

        /// The long fixture ten times end to end, fed at once (about 285 s): one last pass over all of it at the
        /// release. The saved text has ten times the script's words, within 20.
        func backlog(_ fixture: URL) async throws -> String {
            let source = AudioFileSource(url: fixture, times: 10, atOnce: true)
            dictation.checkMakeSource = { source }
            ParakeetEngine.checkLastPass = nil
            var released: TimeInterval = 0
            let saved = try await saving("the ten-times backlog", within: 30) {
                dictation.menuAction()
                try await wait(10, "the ten-times backlog to be fed") { source.isDone }
                released = ProcessInfo.processInfo.systemUptime
                dictation.menuAction()
            }
            let releaseToSaved = ProcessInfo.processInfo.systemUptime - released
            let count = Self.words(of: saved).count
            let expected = 10 * Self.words(of: Self.script).count
            guard abs(count - expected) <= 20 else {
                throw CheckError("the ten-times backlog saved \(count) words, not \(expected) within 20: the sticky says \"\(saved)\"")
            }
            let audio = format(source.fedSeconds)
            guard let lastPass = ParakeetEngine.checkLastPass else {
                throw CheckError("the ten-times backlog ran no last pass over the whole session")
            }
            // Reported, not judged: how far the saved text is from the script spoken ten times.
            let script = Array(repeating: Self.words(of: Self.script), count: 10).flatMap { $0 }
            let distance = Self.editDistance(Self.words(of: saved), script)
            report("PASS the ten-times backlog (\(audio) s of audio fed at once) saves \(count) words (\(expected) expected, within 20), \(distance) words off ten times its script; the last pass took \(format(lastPass)) s, inside a wait of \(format(DictationFlow.lastPassWait(audio: source.fedSeconds))) s; release to saved \(format(releaseToSaved)) s")
            return "backlog \(audio) s: \(count) words, \(distance) off its script, last pass \(format(lastPass)) s, release to saved \(format(releaseToSaved)) s"
        }

        /// The short fixture's script, as scripts/dictation-fixture.sh speaks it.
        static let shortScript = "Buy milk and eggs on the way home."

        /// The long fixture's script, as scripts/dictation-fixture.sh speaks it.
        static let script = "Monday, call the plumber about the kitchen tap. Then pick up the parcel from the post office before lunch. On Tuesday, book a table at the Italian restaurant. Remember to renew the library books and buy a birthday card. Wednesday is the dentist in the afternoon. After that, collect the dry cleaning and fill the car with petrol. On Thursday, send the invoice to the landlord and water the tomatoes in the garden. On Friday evening, pack the tent, the torch and the sleeping bags for the camping trip."

        /// Lower-cased words, punctuation removed.
        static func words(of text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }

        /// The fewest words put in, taken out or changed to turn `a` into `b`.
        static func editDistance(_ a: [String], _ b: [String]) -> Int {
            var row = Array(0...b.count)
            for (i, word) in a.enumerated() {
                var next = [i + 1]
                for (j, other) in b.enumerated() {
                    next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (word == other ? 0 : 1)))
                }
                row = next
            }
            return row[b.count]
        }

        static func noWordTwice(_ tokens: [String], _ saved: String, _ step: String) throws {
            for (word, next) in zip(tokens, tokens.dropFirst()) where word == next {
                throw CheckError("\(step) has \"\(word)\" twice in a row: the sticky says \"\(saved)\"")
            }
        }

        func residency(_ fixture: URL) async throws {
            let loads = parakeet.checkLoadCount
            try await settle(2)
            guard parakeet.isLoaded, dictation.checkReadiness == .ready, parakeet.checkLoadCount == loads else {
                throw CheckError("the selected model did not stay loaded after dictation")
            }
            report("PASS the selected Parakeet model stays loaded and ready between dictations")

            let workspace = NSWorkspace.shared.notificationCenter
            workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
            guard dictation.checkReadiness == .warming else {
                throw CheckError("the selected model reported ready before its wake check")
            }
            try await wait(15, "the model to answer after wake") { self.dictation.checkReadiness == .ready }
            guard parakeet.checkLoadCount == loads else { throw CheckError("wake reloaded a working model") }

            parakeet.checkWakeProbeFails = true
            workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await wait(60, "the selected model to reload after a failed wake check") {
                self.dictation.checkReadiness == .ready && self.parakeet.checkLoadCount == loads + 1
            }
            parakeet.checkWakeProbeFails = false
            reloadTime = parakeet.lastLoad
            _ = try await quickSave("the first dictation after wake recovery", fixture)
            report("PASS wake checks the resident model; a failed check reloads it before the next dictation")

            Preferences.dictation = false
            try await wait(5, "the model to release when Dictation is turned off") {
                !self.parakeet.isLoaded && !self.parakeet.checkIsUpdating
            }
            let beforeRace = parakeet.checkLoadCount
            parakeet.checkLoadDelay = 1
            Preferences.dictation = true
            guard parakeet.checkIsUpdating, dictation.checkReadiness == .warming else {
                throw CheckError("turning Dictation back on did not start loading the model")
            }
            Preferences.dictation = false
            try await wait(60, "the in-flight load and its cleanup to finish with Dictation off") {
                !self.parakeet.checkIsUpdating
            }
            parakeet.checkLoadDelay = nil
            guard !parakeet.isLoaded, parakeet.checkLoadCount == beforeRace + 1 else {
                throw CheckError("a model loading when Dictation was turned off stayed loaded or never finished loading")
            }
            report("PASS turning Dictation off lets the model go, even if it is still loading")

            try await sameKeyWindow("the failed load") {
                parakeet.checkLoadFails = true
                defer { parakeet.checkLoadFails = false }
                Preferences.dictation = true
                try await wait(5, "the failed load to report unavailable") { self.dictation.checkReadiness == .unavailable }
                var made = 0
                dictation.checkMakeSource = { made += 1; return AudioFileSource(url: fixture) }
                let before = Set(store.notes.keys)
                await tapThenHold()
                try await wait(2, "the unavailable chip during the hold") { self.listening.heldChip == .modelUnavailable }
                letGo()
                guard listening.visibleChip == nil, !dictation.isDictating, made == 0, Set(store.notes.keys) == before else {
                    throw CheckError("the refused hold left its chip visible, opened audio or saved a sticky")
                }
            }
            dictation.followSettings()
            try await wait(60, "the selected model to load when it works again") { self.dictation.checkReadiness == .ready }
            report("PASS a failed background load reports unavailable; the next hold opens no audio and saves nothing")
        }

        /// The menu path on the chosen engine, with the fixture played through the microphone's own tap code.
        func menuPath(_ fixture: URL, _ step: String) async throws {
            try await sameKeyWindow(step) {
                let played = try PlayedFileSource(url: fixture)
                dictation.checkMakeSource = { played }
                var released: TimeInterval = 0
                let saved = try await saving(step) {
                    dictation.menuAction()
                    try await wait(5, "the drop to start listening from the menu") { self.listening.stage == .listening }
                    let lines = statusItem?.checkMenu().map(\.title) ?? []
                    guard lines.contains("Stop and Save Sticky") else {
                        throw CheckError("while dictating, the menu does not say Stop and Save Sticky: \(lines)")
                    }
                    try await wait(10, "the fixture to finish playing") { played.isDone }
                    released = ProcessInfo.processInfo.systemUptime
                    dictation.menuAction()
                }
                let releaseToSaved = ProcessInfo.processInfo.systemUptime - released
                try words(saved, step)
                report("PASS \(step): Dictate New Sticky listens, the menu says Stop and Save Sticky, and it saves \"\(saved)\"; release to saved \(format(releaseToSaved)) s")
            }
        }

        func format(_ seconds: TimeInterval) -> String { String(format: "%.2f", seconds) }

        /// Use the bundled recognizer, the ordinary menu action, and a freshly opened disposable store.
        func spokenFormatting() async throws {
            guard let audio = Bundle.main.url(forResource: "dictation-check-formatting", withExtension: "m4a") else {
                throw CheckError("the recording with spoken formatting commands is missing")
            }
            let existing = Set(store.notes.keys)
            let saved = try await quickSave("spoken formatting", audio)
            let reopened = try diskNotes()
            let created = Set(reopened.keys).subtracting(existing)
            guard created.count == 1, let id = created.first, reopened[id]?.plainText == saved else {
                throw CheckError("the formatted sticky did not survive reopening the store")
            }
            let lines = saved.lowercased().components(separatedBy: "\n")
            guard lines.count == 4, lines[0] == "the slides are ready.", lines[1].isEmpty,
                  ["1. review the slide", "1. review the slides"].contains(lines[2].trimmingCharacters(in: CharacterSet(charactersIn: "."))),
                  ["2. send the invitation", "2. send the invitation."].contains(lines[3]) else {
                throw CheckError("unexpected formatted transcript: \(saved.debugDescription)")
            }
            report("PASS the built-in recognizer saved a period, a blank line and two numbered items: \(saved.debugDescription)")
        }

        /// The marks, "new line", a checklist and "end list", through the same recognizer, menu action and store.
        /// The recognizer may add a closing period of its own after the last word.
        func spokenMarksAndChecklist() async throws {
            guard let audio = Bundle.main.url(forResource: "dictation-check-commands", withExtension: "m4a") else {
                throw CheckError("the recording with spoken marks and a checklist is missing")
            }
            let existing = Set(store.notes.keys)
            let saved = try await quickSave("spoken marks and a checklist", audio)
            let reopened = try diskNotes()
            let created = Set(reopened.keys).subtracting(existing)
            guard created.count == 1, let id = created.first, reopened[id]?.plainText == saved else {
                throw CheckError("the sticky with a spoken checklist did not survive reopening the store")
            }
            let lines = saved.lowercased().components(separatedBy: "\n")
            guard lines.count == 4, lines[0] == "is the room ready?", lines[1] == "☐ call sam",
                  lines[2] == "☐ book the room",
                  lines[3].trimmingCharacters(in: CharacterSet(charactersIn: ".")) == "see you at noon" else {
                throw CheckError("unexpected transcript for the marks and the checklist: \(saved.debugDescription); heard \(dictation.checkHeard.debugDescription)")
            }
            report("PASS the built-in recognizer saved a question mark, a new line, two tick boxes and plain words after the list: \(saved.debugDescription)")
        }

        /// A file's SHA-256, read in 1 MB pieces so a 445 MB file is never in memory at once.
        static func sha256(of url: URL) -> String? {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            var hasher = SHA256()
            while let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty { hasher.update(data: data) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }

        /// Step 6, the real hold in Focus (open-board plan, section 6, 6a by the Control hold; R16, R18): with the board
        /// open and a sticky in Focus, the caret in the middle of a line, a held dictation puts the words in at the
        /// caret, live while it listens, with no slip at the top, no out sticky, no new sticky and nothing written
        /// until the release. The release saves them as one edit with a space where the text needs one ("Hello ",
        /// the words, " world"); the toast "Added to sticky · Undo" shows over Focus; one real Cmd-Z takes the words
        /// out, closes the toast, and gives back the sticky's bytes from before. Focus and the keyboard stay.
        func caretByHold(_ fixture: URL) async throws {
            let step = "the hold in Focus"
            let original = "Hello world"
            let target = try store.create(text: original)
            coordinator.toggleSpread()
            try await wait(5, "the board to open for \(step)") { self.coordinator.phase == .spread }
            try await settle(0.5)
            guard let index = coordinator.checkSpreadModel?.cards.firstIndex(where: { $0.id == target.id.uuidString }) else {
                throw CheckError("\(step): the sticky is not on the board")
            }
            // Focus decides the path wherever the pointer is (plan R2); the pointer is set on the board anyway.
            if let panel = coordinator.checkSpreadPanel { dictation.checkPointer = CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
            defer { dictation.checkPointer = nil }
            coordinator.checkFocus(index)
            try await wait(5, "the sticky of \(step) to open in Focus") {
                self.coordinator.checkSpreadModel?.focus?.isAnimating == false
            }
            guard let editor = coordinator.checkEditor, let document = coordinator.checkSpreadModel?.focus?.document,
                  document.id == target.id else {
                throw CheckError("\(step): the sticky has no editor in Focus")
            }
            func saved() throws -> Note {
                guard document.flush(), let note = store.notes[target.id] else { throw CheckError("\(step): the editor could not save") }
                return note
            }
            // One ordinary edit and its undo first, so the stored bytes are the editor's own.
            editor.setSelectedRange(NSRange(location: (original as NSString).length, length: 0))
            editor.insertText("!", replacementRange: editor.selectedRange())
            try await settle(0.2)
            editor.undo(nil)
            guard editor.string == original else { throw CheckError("\(step): the first edit did not undo") }
            let before = try saved()
            try await sameKeyWindow(step) {
                editor.setSelectedRange(NSRange(location: 6, length: 0))
                let notes = Set(store.notes.keys)
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                await tapThenHold()
                try await wait(5, "a caret session for \(step)") {
                    self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.kind == .caret
                }
                guard dictation.target == .onBoard(.caret, note: target.id), listening.stage == .hidden,
                      out.checkStickies.isEmpty else {
                    throw CheckError("\(step): the session is \(String(describing: dictation.target)), slip \(listening.stage), \(out.checkStickies.count) out stickies; not the caret alone")
                }
                guard coordinator.checkSpreadModel?.dictation?.dropShown == true,
                      let drop = coordinator.checkSpreadModel?.dictation?.dropCenter,
                      let focus = coordinator.checkSpreadModel?.focus,
                      abs(drop.x - focus.dictationDropCentre.x) <= 1, abs(drop.y - focus.dictationDropCentre.y) <= 1 else {
                    throw CheckError("\(step): the drop is not on the centre of the editor's top edge")
                }
                try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                try await wait(5, "live words at the caret for \(step)") { editor.showsLiveWords && editor.string != original }
                guard editor.string.hasPrefix("Hello "), editor.string.hasSuffix("world") else {
                    throw CheckError("\(step): the live words are not at the caret (\"\(editor.string)\")")
                }
                guard store.notes[target.id]?.rtfData == before.rtfData, store.notes[target.id]?.details.edited == before.details.edited,
                      !document.holdsUnsavedText else {
                    throw CheckError("\(step): something was written while listening")
                }
                letGo()
                try await wait(5, "the words of \(step) to go in") { !self.dictation.isDictating && !editor.showsLiveWords }
                let heard = listening.confirmed.trimmingCharacters(in: .whitespacesAndNewlines)
                try words(heard, step)
                let expected = "Hello " + heard + " world"
                guard editor.string == expected, try saved().plainText == expected else {
                    throw CheckError("\(step): the sticky says \"\(editor.string)\", not \"\(expected)\"")
                }
                guard Set(store.notes.keys) == notes else { throw CheckError("\(step) made a new sticky") }
                let toast = coordinator.checkSpreadModel?.toast
                guard toast?.kind == .added, toast?.noteID == target.id, coordinator.phase == .focus,
                      coordinator.checkSpreadModel?.focus?.document.id == target.id else {
                    throw CheckError("\(step): the toast is \(String(describing: toast?.kind)), or Focus moved; not \"Added to sticky\" over this sticky's Focus")
                }
                // The undo group of the release closes at the end of its turn of the run loop, as a key press's does.
                try await settle(0.3)
                commandZ()
                try await wait(2, "one Cmd-Z to take the words out in \(step)") { editor.string == original }
                guard try saved().rtfData == before.rtfData else {
                    throw CheckError("\(step): after one Cmd-Z the sticky's bytes are not the ones from before")
                }
                try await wait(2, "the toast to close at the editor's undo in \(step)") {
                    self.coordinator.checkSpreadModel?.toast == nil
                }
                guard coordinator.phase == .focus, coordinator.checkSpreadModel?.focus?.document.id == target.id else {
                    throw CheckError("\(step): Focus closed or moved")
                }
            }
            coordinator.checkEscape()
            try await wait(5, "Focus to close after \(step)") { self.coordinator.phase == .spread }
            coordinator.toggleSpread()
            try await wait(5, "the board to go after \(step)") { self.coordinator.phase == .idle }
            try NoteDrafts(store: store, autosaver: Autosaver(store: store)).markDone(target.id)
            report("PASS a held dictation in Focus puts the words in at the caret, live while it listens, with no slip, no new sticky and nothing written; the release saves them with their spaces, \"Added to sticky · Undo\" shows over Focus; one Cmd-Z takes them out and closes the toast; the bytes are as before")
        }

        /// Cmd-Z, sent to the board's window through the application as the keyboard sends it.
        func commandZ() {
            guard let panel = coordinator.checkSpreadPanel,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: now,
                                               windowNumber: panel.windowNumber, context: nil, characters: "z",
                                               charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6) else { return }
            NSApp.sendEvent(event)
        }

        // MARK: The open board follows the pointer (docs/plans/2026-11-18-open-board-pointer-plan.md, section 6)

        /// Steps 8b to 8e, 8j and 8k of the open-board plan, and 8f's drop on the card, on a sticky made for them
        /// ("Shopping / ☐ milk") with the pointer on its card. Each dictation is a menu session, so a cancel can only
        /// come from the board. 8k runs here on the card; `glassSession` runs it again on the glass.
        func boardSession(_ fixture: URL) async throws {
            let neighbour = try store.create(text: "Leave this sticky alone")
            let target = try store.create(text: "Shopping\n☐ milk")
            defer { dictation.checkPointer = nil }
            coordinator.toggleSpread()
            try await wait(5, "the board to open for the board-session steps") { self.coordinator.phase == .spread }
            try await settle(0.5)
            try pointAtCard(target.id, "the board-session steps")

            // 8f, the drop shown: while a session listens on a card, the drop's centre is the centre of the card's
            // top edge, with its tilt and the session's lift (none under Reduce Motion), within 1 pt (plan R6).
            try await sameKeyWindow("the drop on the card's top edge") {
                try await cancelOnCard(target.id, fixture, "Esc after the drop check") {
                    try self.dropOnTopEdge(of: target.id)
                    self.coordinator.checkEscapeKey()
                }
                report("PASS while listening on a card, the drop sits on the centre of its top edge, within 1 pt")
            }

            // 8b. Words onto a card: while listening the session is on this card, with no slip at the top and no out
            // sticky; after the save the words are the note's next checklist item, no sticky is made, the toast says
            // "Added to sticky", the cards keep their order, and the board keeps the keyboard.
            try await sameKeyWindow("words onto a card") {
                let step = "words onto a card"
                guard let order = coordinator.checkSpreadModel?.cards.map(\.id) else { throw CheckError("\(step): the board has no model") }
                let head = "Shopping\n☐ milk"
                guard store.notes[target.id]?.plainText == head else {
                    throw CheckError("\(step): the sticky does not start as \"\(head)\"")
                }
                let notes = Set(store.notes.keys)
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                dictation.menuAction()
                try await wait(5, "a session on the card for \(step)") {
                    let picture = self.coordinator.checkSpreadModel?.dictation
                    return self.dictation.isDictating && picture?.kind == .card && picture?.noteID == target.id
                }
                // The card's words come from the session's own listening model (plan R7); the slip at the top stays
                // hidden, no out sticky is made, and no card is lifted by hover while a session runs (R9).
                guard coordinator.checkSpreadModel?.dictation?.session === listening else {
                    throw CheckError("\(step): the card's session does not show the dictation's words")
                }
                guard listening.stage == .hidden, out.checkStickies.isEmpty else {
                    throw CheckError("\(step): a dictation on a card showed the slip (\(listening.stage)) or an out sticky")
                }
                try await wait(5, "audio to start for \(step)") { source.fedSeconds > 0 }
                try pointAtCard(neighbour.id, step)
                guard let pointer = dictation.checkPointer, coordinator.boardDictationTarget(at: pointer).noteID == neighbour.id,
                      coordinator.checkSpreadModel?.dictation?.noteID == target.id else {
                    throw CheckError("\(step): moving to the second card changed the listening card")
                }
                try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                dictation.menuAction()
                try await wait(5, "the words of \(step) to be added") {
                    !self.dictation.isDictating && self.store.notes[target.id]?.plainText != head
                }
                guard Set(store.notes.keys) == notes else { throw CheckError("\(step) made a new sticky") }
                guard store.notes[neighbour.id]?.rtfData == neighbour.rtfData else {
                    throw CheckError("\(step): the second sticky changed after the pointer moved to it")
                }
                try pointAtCard(target.id, step)
                let text = store.notes[target.id]?.plainText ?? ""
                let item = head + "\n☐ "
                guard text.hasPrefix(item), !text.dropFirst(item.count).contains("\n") else {
                    throw CheckError("\(step): the sticky says \"\(text)\", not one new checklist item after \"\(head)\"")
                }
                let added = String(text.dropFirst(item.count))
                try words(added, step)
                let toast = coordinator.checkSpreadModel?.toast
                guard toast?.kind == .added, toast?.noteID == target.id else {
                    throw CheckError("\(step): the toast is \(String(describing: toast?.kind)), not \"Added to sticky\" for this sticky")
                }
                // During the hold after the save the card still shows the saved words, all in full ink.
                if let picture = coordinator.checkSpreadModel?.dictation {
                    guard picture.ticked, listening.provisional.isEmpty,
                          listening.confirmed.trimmingCharacters(in: .whitespacesAndNewlines) == added else {
                        throw CheckError("\(step): after the save the card shows \"\(listening.confirmed)\" + \"\(listening.provisional)\", not the saved \"\(added)\" with a tick")
                    }
                }
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                guard coordinator.checkSpreadModel?.cards.map(\.id) == order else {
                    throw CheckError("\(step) changed the order of the cards")
                }
                guard coordinator.phase == .spread, NSApp.keyWindow === coordinator.checkSpreadPanel else {
                    throw CheckError("\(step): the board closed or lost the keyboard")
                }
                report("PASS moving the pointer to a second card leaves it unchanged; the first card gets the next checklist item (\"\(added)\"), offers Undo and keeps its place; the board keeps the keyboard")
            }

            // 8c. Undo of the words added to a card, by the toast's Undo and then by Cmd-Z: the sticky's stored
            // bytes are the ones from before, byte for byte, and the toast is gone.
            try await sameKeyWindow("undo of added words") {
                let ways: [(String, () -> Bool)] = [
                    ("the toast's Undo", { self.coordinator.checkUndoToast() }),
                    ("Cmd-Z", { self.coordinator.checkUndo() }),
                ]
                for (way, undo) in ways {
                    guard let before = store.notes[target.id]?.rtfData else {
                        throw CheckError("the sticky for \(way) is not in the store")
                    }
                    try await addOnto(target.id, fixture, "the words before \(way)")
                    if way == "the toast's Undo" {
                        _ = try await openCardForToast(target.id, way)
                    }
                    guard undo() else { throw CheckError("\(way) undid nothing after words were added to a sticky") }
                    if way == "the toast's Undo" {
                        // The next keystroke must not bring the just-undone words back from a stale editor.
                        let reopened = try await openCardForToast(target.id, way)
                        guard reopened.string == (try RTFCodec.decode(before)).string else {
                            throw CheckError("after the toast's Undo the editor still shows the words it removed")
                        }
                        coordinator.checkEscapeKey()
                        try await wait(3, "the editor to return to the board after Undo") {
                            self.coordinator.checkSpreadModel?.focus == nil
                        }
                    }
                    guard store.notes[target.id]?.rtfData == before else {
                        throw CheckError("after \(way) the sticky's bytes are not the ones from before the words")
                    }
                    guard coordinator.checkSpreadModel?.toast == nil else {
                        throw CheckError("after \(way) the toast still shows")
                    }
                }
                report("PASS words added to a card are undone by the toast's Undo and by Cmd-Z: the sticky's bytes are as before, byte for byte")
            }

            // A move made after the toast was offered belongs to the board's own Undo history.
            try await sameKeyWindow("a move after a dictation") {
                let step = "a move after a dictation"
                try await addOnto(target.id, fixture, step)
                guard let board = coordinator.checkSpreadModel, let offer = board.toast else {
                    throw CheckError("\(step): the board or its Undo message disappeared before the move")
                }
                let started = now
                let order = store.orderedNotes.map(\.id)
                guard let movable = store.orderedNotes.first(where: { !$0.details.pinned }) else {
                    throw CheckError("\(step): the fixture has no movable sticky")
                }
                coordinator.checkPerform(.move(later: true), on: movable.id.uuidString)
                guard store.orderedNotes.map(\.id) != order else { throw CheckError("\(step): the card did not move") }
                try await wait(Motion.undoToast + 1, "the dictation toast to expire") {
                    self.coordinator.phase != .spread || self.coordinator.checkSpreadModel !== board || board.toast?.id != offer.id
                }
                let elapsed = format(now - started)
                guard coordinator.phase == .spread, coordinator.checkSpreadModel === board else {
                    throw CheckError("\(step): the board closed or changed after \(elapsed) s, before Undo (phase \(coordinator.phase))")
                }
                guard board.toast == nil else { throw CheckError("\(step): a different message replaced the dictation toast") }
                guard coordinator.checkUndo() else { throw CheckError("\(step): the board offered no Undo after \(elapsed) s") }
                guard store.orderedNotes.map(\.id) == order else {
                    throw CheckError("\(step): the board handled Undo but did not restore the original order")
                }
                try pointAtCard(target.id, step)
                report("PASS the same board restored the move's original order after the dictation toast disappeared (\(elapsed) s)")
            }

            // 8d. A typed key while listening on a card cancels: the sticky is as it was, the key did not reach the
            // search field, and no toast shows.
            try await sameKeyWindow("a typed key cancels") {
                try await cancelOnCard(target.id, fixture, "the typed key") { try self.key("x", code: 7, "the typed key") }
                guard coordinator.checkSearchField?.stringValue.isEmpty != false else {
                    throw CheckError("the typed key that cancelled reached the search field")
                }
                report("PASS a typed key while listening on a card cancels: the sticky is unchanged, the search field empty, no toast")
            }

            // 8e. Esc while listening on a card cancels, and is used up: the board stays open with the same key window.
            try await sameKeyWindow("Esc cancels") {
                try await cancelOnCard(target.id, fixture, "Esc") { self.coordinator.checkEscapeKey() }
                guard coordinator.phase == .spread, NSApp.keyWindow === coordinator.checkSpreadPanel else {
                    throw CheckError("Esc that cancelled a dictation also closed the board or moved the keyboard")
                }
                report("PASS Esc while listening on a card cancels; the board stays open and keeps the keyboard")
            }

            // 8k. The board is collected while listening on a card (plan R15): every word shown is saved onto the
            // card at once, no sticky is made, and no toast shows. The key window is compared up to the collect only:
            // the board's going takes the keyboard with it, as every step that closes the board does.
            do {
                let step = "the board collected while listening"
                guard let head = store.notes[target.id]?.plainText else { throw CheckError("\(step): the sticky is not in the store") }
                let notes = Set(store.notes.keys)
                // Silence after the words, so the session still listens when the board goes.
                let source = AudioFileSource(url: fixture, silenceAfter: 6)
                try await sameKeyWindow("listening before the board is collected") {
                    dictation.checkMakeSource = { source }
                    dictation.menuAction()
                    try await wait(5, "a session on the card for \(step)") {
                        self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.noteID == target.id
                    }
                    try await wait(10, "the sentence to be fed for \(step)") { source.fedSeconds >= 2 }
                    try await wait(5, "words shown before \(step)") {
                        !self.listening.provisional.isEmpty || !self.listening.confirmed.isEmpty
                    }
                }
                // Read and collect with no wait between, so no new word can come in between.
                let shown = Self.words(of: listening.confirmed + " " + listening.provisional)
                coordinator.collectNow()
                guard !dictation.isDictating else { throw CheckError("\(step): the dictation still runs after the board went") }
                let text = store.notes[target.id]?.plainText ?? ""
                let item = head + "\n"
                guard text.hasPrefix(item), Self.words(of: String(text.dropFirst(item.count))) == shown else {
                    throw CheckError("\(step): the sticky says \"\(text)\", not \"\(head)\" and the words shown \(shown)")
                }
                guard Set(store.notes.keys) == notes else { throw CheckError("\(step) made a new sticky") }
                guard coordinator.checkSpreadModel?.toast == nil, coordinator.checkSpreadModel?.dictation == nil else {
                    throw CheckError("\(step): a toast or the session's picture is left")
                }
                try await wait(5, "the board to go for \(step)") { self.coordinator.phase == .idle }
                report("PASS the board collected while listening on a card saves every word shown onto it; no new sticky, no toast")
            }

            // 8j. The sticky goes to Done while listening on its card (as a sync from another Mac would move it):
            // at the save the words become a new sticky at the front, so nothing is lost, and the toast says
            // "New sticky".
            coordinator.toggleSpread()
            try await wait(5, "the board to open again for the sticky in Done") { self.coordinator.phase == .spread }
            try await settle(0.5)
            try pointAtCard(target.id, "the sticky in Done")
            try await sameKeyWindow("the sticky in Done at the save") {
                let step = "the sticky in Done at the save"
                let notes = Set(store.notes.keys)
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                dictation.menuAction()
                try await wait(5, "a session on the card for \(step)") {
                    self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.noteID == target.id
                }
                try NoteDrafts(store: store, autosaver: Autosaver(store: store)).markDone(target.id)
                try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                dictation.menuAction()
                try await wait(5, "the words of \(step) to be saved") {
                    !self.dictation.isDictating && self.store.notes.count == notes.count + 1
                }
                let made = Set(store.notes.keys).subtracting(notes)
                guard made.count == 1, let new = made.first, let note = store.notes[new] else {
                    throw CheckError("\(step) made \(made.count) stickies, not 1")
                }
                guard store.notes[target.id]?.details.doneAt != nil else { throw CheckError("\(step): the completed sticky came back") }
                try words(note.plainText, step)
                guard store.orderedNotes.first(where: { !$0.details.pinned })?.id == new else {
                    throw CheckError("\(step): the new sticky is not at the front")
                }
                let toast = coordinator.checkSpreadModel?.toast
                guard toast?.kind == .created, toast?.noteID == new else {
                    throw CheckError("\(step): the toast is \(String(describing: toast?.kind)), not \"New sticky\" for the new sticky")
                }
                report("PASS a sticky moved to Done while listening on its card: the words go into a new sticky at the front, \"New sticky · Undo\"")
            }

            coordinator.toggleSpread()
            try await wait(5, "the board to go after the board-session steps") { self.coordinator.phase == .idle }
        }

        /// Steps 8f, 8h, 8m, 8g and 8k of the open-board plan (section 6): a dictation with the pointer on the glass
        /// makes a new sticky, saved with its place in My order (R12), never among the pinned; the paper hangs while
        /// the person speaks and nothing in the grid moves; the toast says "New sticky". A date view puts it where its
        /// date says (R13); a search is put away at the release (R13); a scrolled grid keeps its scroll; the board
        /// collected while listening saves the words with no toast (R15). Each dictation is a menu session, so a cancel
        /// can only come from the board. The order is checked by ids, from the store.
        func glassSession(_ fixture: URL) async throws {
            defer { dictation.checkPointer = nil }
            // One pinned sticky, so the place is checked against the pinned line; three a search finds, with stickies
            // between them in My order (each new sticky goes to the front, so the order is the reverse of this).
            let pinned = try store.create(text: "Pinned for the glass")
            var found: [UUID] = []
            for name in ["one", "two", "three"] {
                found.append(try store.create(text: "Kumquat \(name)").id)
                if name != "three" { _ = try store.create(text: "Between \(name)") }
            }
            coordinator.toggleSpread()
            try await wait(5, "the board to open for the glass steps") { self.coordinator.phase == .spread }
            try await settle(0.5)
            coordinator.checkPerform(.togglePin, on: pinned.id.uuidString)
            guard store.notes[pinned.id]?.details.pinned == true,
                  coordinator.checkSpreadModel?.cards.first?.id == pinned.id.uuidString else {
                throw CheckError("the glass steps: the sticky to pin is not pinned at the front of the board")
            }

            // 8f. A gap after the first unpinned card: the new sticky is saved right after it (3rd with one pinned),
            // not in front of the pinned ones; while listening no card moved; "New sticky · Undo"; Cmd-Z moves it to
            // Done and the order is as before.
            try await sameKeyWindow("a new sticky in a gap") {
                let step = "a new sticky in a gap"
                guard let model = coordinator.checkSpreadModel else { throw CheckError("\(step): the board has no model") }
                let pinnedCount = model.cards.prefix { $0.pinned }.count
                let order = store.orderedNotes.map(\.id)
                guard pinnedCount >= 1, model.cards.map(\.id) == order.map(\.uuidString) else {
                    throw CheckError("\(step): the board does not show My order with a pinned sticky first")
                }
                try pointAtGap(before: pinnedCount + 1, step)
                let cards = model.cards.map(\.id), slots = model.layout.slots
                let new = try await glassSave(fixture, step, whileListening: {
                    guard model.cards.map(\.id) == cards, model.layout.slots == slots else {
                        throw CheckError("\(step): a card moved while listening")
                    }
                })
                var expected = order
                expected.insert(new, at: pinnedCount + 1)
                guard store.orderedNotes.map(\.id) == expected else {
                    throw CheckError("\(step): the new sticky is at place \(store.orderedNotes.firstIndex { $0.id == new }.map { $0 + 1 } ?? 0), not \(pinnedCount + 2) (after the pinned and the first unpinned card)")
                }
                try createdToast(new, step)
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                guard model.cards.map(\.id) == expected.map(\.uuidString) else {
                    throw CheckError("\(step): after the slide the board does not show the new card in its place")
                }
                guard coordinator.checkUndo() else { throw CheckError("\(step): Cmd-Z undid nothing while the toast showed") }
                guard store.notes[new]?.details.doneAt != nil else {
                    throw CheckError("\(step): after Cmd-Z the new sticky is not in Done")
                }
                guard store.orderedNotes.map(\.id) == order, model.cards.map(\.id) == order.map(\.uuidString) else {
                    throw CheckError("\(step): after Cmd-Z the order is not as before")
                }
                guard model.toast == nil else { throw CheckError("\(step): after Cmd-Z a toast shows") }
                report("PASS words dictated on the glass in the gap after the first unpinned card make a new sticky in place \(pinnedCount + 2), after the pinned; no card moved while listening; \"New sticky · Undo\"; Cmd-Z moves it to Done and the order is as before")
            }

            // 8h. A date view: no place is worked out. The sticky gets the front rank in My order, as one with no
            // place does, and the view shows it where its date puts it (the newest, after the pinned). The toast's
            // Undo moves it to Done.
            try await sameKeyWindow("a new sticky in a date view") {
                let step = "a new sticky in a date view"
                coordinator.checkFind(.arrange(.createdNewest))
                defer { coordinator.checkFind(.arrange(.myOrder)) }
                guard let model = coordinator.checkSpreadModel, model.arrangement == .createdNewest else {
                    throw CheckError("\(step): the board is not in the date view")
                }
                let pinnedCount = model.cards.prefix { $0.pinned }.count
                // The same gap as in My order: a place worked out there would not be the front.
                try pointAtGap(before: pinnedCount + 1, step)
                let new = try await glassSave(fixture, step)
                guard store.orderedNotes.first(where: { !$0.details.pinned })?.id == new else {
                    throw CheckError("\(step): in My order the new sticky is not at the front, so a place was worked out")
                }
                try createdToast(new, step)
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                let byDate = NoteArrangement.createdNewest.arranged(store.orderedNotes, textEdited: { _ in Date() })
                guard model.cards.map(\.id) == byDate.map(\.id.uuidString), model.cards.firstIndex(where: { $0.id == new.uuidString }) == pinnedCount else {
                    throw CheckError("\(step): the board does not show the new sticky where its date puts it")
                }
                let editor = try await openCardForToast(new, step)
                editor.insertText("Edited before Undo. ", replacementRange: NSRange(location: 0, length: 0))
                guard coordinator.checkUndoToast(), model.focus == nil, store.notes[new]?.details.doneAt != nil,
                      store.notes[new]?.plainText.hasPrefix("Edited before Undo. ") == true else {
                    throw CheckError("\(step): Undo did not close the editor and move its latest words to Done")
                }
                report("PASS in a date view a sticky dictated on the glass is saved with no place worked out (the front of My order) and shows where its date puts it; the toast's Undo moves it to Done")
            }

            // 8m. A search is on: the place is worked out among the cards shown; at the release the search is put
            // away (the new card is not in the grid yet), and the new sticky sits right after the shown card before
            // the pointer, though hidden stickies lie between it and the next shown card.
            try await sameKeyWindow("a new sticky during a search") {
                let step = "a new sticky during a search"
                guard let model = coordinator.checkSpreadModel else {
                    throw CheckError("\(step): the board is not open (phase \(coordinator.phase))")
                }
                guard let field = coordinator.checkSearchField else {
                    throw CheckError("\(step): the open board has no search field (phase \(coordinator.phase), \(model.cards.count) cards, focus \(model.focus != nil), collecting \(model.collecting))")
                }
                field.stringValue = "kumquat"
                coordinator.checkFind(.query("kumquat"))
                let shown = model.cards.map(\.id)
                guard shown == found.reversed().map(\.uuidString), model.filtered else {
                    throw CheckError("\(step): the search shows \(shown.count) cards, not the three it should find")
                }
                let order = store.orderedNotes.map(\.id)
                try pointAtGap(before: 1, step)
                let new = try await glassSave(fixture, step, released: {
                    guard field.stringValue.isEmpty, !model.filtered, model.cards.map(\.id) == order.map(\.uuidString) else {
                        throw CheckError("\(step): at the release the search is not put away, or the new card is already in the grid")
                    }
                })
                var expected = order
                guard let before = order.firstIndex(of: found[2]) else { throw CheckError("\(step): the first card shown is gone") }
                expected.insert(new, at: before + 1)
                guard store.orderedNotes.map(\.id) == expected else {
                    throw CheckError("\(step): the new sticky is not right after the shown card before the pointer")
                }
                try createdToast(new, step)
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                guard model.cards.map(\.id) == expected.map(\.uuidString) else {
                    throw CheckError("\(step): after the slide the board does not show every sticky with the new one in its place")
                }
                report("PASS during a search a sticky dictated between two shown cards is saved right after the first of them; the search is put away at the release")
            }

            // 8g. A grid scrolled by a row or more: the pointer after the last card gives the last place, and the
            // scroll stays where it was. Stickies are added until the board scrolls by at least a row with one card
            // in its last row; they go to Done after the step.
            guard let open = coordinator.checkSpreadModel else { throw CheckError("the scrolled-grid step: the board has no model") }
            let (screenSize, topInset) = (open.screenSize, open.topInset)
            coordinator.toggleSpread()
            try await wait(5, "the board to go before the scrolled-grid step") { self.coordinator.phase == .idle }
            let activeCount = store.orderedNotes.count
            var count = activeCount
            var layout = SpreadLayout(count: count, screenSize: screenSize, topInset: topInset, metrics: Theme.spreadMetrics)
            func scrollsARow(_ layout: SpreadLayout) -> Bool {
                layout.scrolls && layout.columns >= 2 && count % layout.columns == 1
                    && layout.contentHeight - layout.viewportHeight >= layout.side + Theme.spreadMetrics.gap
            }
            while !scrollsARow(layout), count < 400 {
                count += 1
                layout = SpreadLayout(count: count, screenSize: screenSize, topInset: topInset, metrics: Theme.spreadMetrics)
            }
            guard scrollsARow(layout) else { throw CheckError("the scrolled-grid step: no number of stickies scrolls this screen by a row") }
            var fillers: [UUID] = []
            for index in activeCount..<count {
                fillers.append(try store.create(text: "Filler \(index - activeCount + 1)").id)
            }
            coordinator.toggleSpread()
            try await wait(5, "the board to open for the scrolled-grid step") { self.coordinator.phase == .spread }
            try await settle(0.5)
            try await sameKeyWindow("a new sticky after the last card of a scrolled grid") {
                let step = "a new sticky after the last card of a scrolled grid"
                guard let model = coordinator.checkSpreadModel, model.cards.count == count, model.layout.scrolls,
                      let last = model.layout.slots.last, model.layout.slots.count >= 2 else {
                    throw CheckError("\(step): the board does not scroll")
                }
                // To the bottom, which is a row or more down by the count chosen above.
                let row = model.layout.side + Theme.spreadMetrics.gap
                model.scrollPosition.scrollTo(y: model.layout.contentHeight - model.layout.viewportHeight)
                try await wait(2, "the board to scroll by a row for \(step)") { model.scrollOffset >= row - 0.5 }
                try await settle(0.3)
                let scrolled = model.scrollOffset
                // The next column of the last row, which is empty: the last card is alone in its row.
                let pitch = model.layout.slots[1].midX - model.layout.slots[0].midX
                try point(at: CGPoint(x: last.midX + pitch, y: last.midY - scrolled), glass: step)
                let order = store.orderedNotes.map(\.id)
                let new = try await glassSave(fixture, step)
                guard store.orderedNotes.map(\.id) == order + [new] else {
                    throw CheckError("\(step): the new sticky is not last")
                }
                try createdToast(new, step)
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                guard model.cards.last?.id == new.uuidString else { throw CheckError("\(step): the board does not show it last") }
                guard abs(model.scrollOffset - scrolled) < 0.5 else {
                    throw CheckError("\(step): the scroll moved from \(scrolled) to \(model.scrollOffset)")
                }
                report("PASS in a grid scrolled by \(Int(scrolled)) pt, a sticky dictated after the last card is saved last; the scroll is unchanged")
            }
            coordinator.toggleSpread()
            try await wait(5, "the board to go after the scrolled-grid step") { self.coordinator.phase == .idle }
            for id in fillers { try NoteDrafts(store: store, autosaver: Autosaver(store: store)).markDone(id) }

            // 8k. The board is collected while listening on the glass (plan R15): every word shown is saved into one
            // new sticky at once, and no toast shows. The key window is compared up to the collect only: the board's
            // going takes the keyboard with it, as every step that closes the board does.
            coordinator.toggleSpread()
            try await wait(5, "the board to open for the collect on the glass") { self.coordinator.phase == .spread }
            try await settle(0.5)
            do {
                let step = "the board collected while listening on the glass"
                try pointAtGlass(step)
                let notes = Set(store.notes.keys)
                // Silence after the words, so the session still listens when the board goes.
                let source = AudioFileSource(url: fixture, silenceAfter: 6)
                try await sameKeyWindow("listening on the glass before the board is collected") {
                    dictation.checkMakeSource = { source }
                    dictation.menuAction()
                    try await wait(5, "a session on the glass for \(step)") {
                        self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.kind == .glass
                    }
                    try await wait(10, "the sentence to be fed for \(step)") { source.fedSeconds >= 2 }
                    try await wait(5, "words shown before \(step)") {
                        !self.listening.provisional.isEmpty || !self.listening.confirmed.isEmpty
                    }
                }
                // Read and collect with no wait between, so no new word can come in between.
                let shown = Self.words(of: listening.confirmed + " " + listening.provisional)
                coordinator.collectNow()
                guard !dictation.isDictating else { throw CheckError("\(step): the dictation still runs after the board went") }
                let made = Set(store.notes.keys).subtracting(notes)
                guard made.count == 1, let new = made.first, let note = store.notes[new] else {
                    throw CheckError("\(step) made \(made.count) stickies, not 1")
                }
                guard Self.words(of: note.plainText) == shown else {
                    throw CheckError("\(step): the new sticky says \"\(note.plainText)\", not the words shown \(shown)")
                }
                guard coordinator.checkSpreadModel?.toast == nil, coordinator.checkSpreadModel?.dictation == nil else {
                    throw CheckError("\(step): a toast or the session's picture is left")
                }
                try await wait(5, "the board to go for \(step)") { self.coordinator.phase == .idle }
                report("PASS the board collected while listening on the glass saves every word shown into a new sticky; no toast")
            }
        }

        /// Steps 8i and 8l of the open-board plan (section 6). 8i: with the pointer on the toolbar, a hold deals an
        /// unsaved draft to the first place after the pinned stickies (the others move over; nothing is written; Focus
        /// does not open); the release saves it there with "New sticky · Undo"; a second run cancelled by a typed key
        /// leaves no note and no file, and the others close up (R17). 8l: a session started by the recorded keys
        /// with the pointer on a card runs to its save. Runs after `glassSession`, so one sticky is still pinned.
        func toolbarSession(_ fixture: URL) async throws {
            defer { dictation.checkPointer = nil }
            let keysTarget = try store.create(text: "Keys mode")
            coordinator.toggleSpread()
            try await wait(5, "the board to open for the toolbar steps") { self.coordinator.phase == .spread }
            try await settle(0.5)
            guard let model = coordinator.checkSpreadModel, model.arrangement == .myOrder else {
                throw CheckError("the toolbar steps: the board is not open in My order")
            }

            // 8i, the release: the draft is dealt at the hold, filled while listening, and saved where it sits.
            try await sameKeyWindow("a new sticky from the toolbar") {
                let step = "a new sticky from the toolbar"
                let pinnedCount = model.cards.prefix { $0.pinned }.count
                let order = store.orderedNotes.map(\.id)
                guard pinnedCount >= 1, model.cards.map(\.id) == order.map(\.uuidString) else {
                    throw CheckError("\(step): the board does not show My order with a pinned sticky first")
                }
                try pointAtToolbar(step)
                let notes = Set(store.notes.keys), written = files()
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                dictation.menuAction()
                try await wait(5, "a session on the toolbar's new card for \(step)") {
                    let picture = self.coordinator.checkSpreadModel?.dictation
                    return self.dictation.isDictating && picture?.kind == .toolbar && picture?.noteID != nil
                }
                guard let draft = model.dictation?.noteID else { throw CheckError("\(step): the session has no card") }
                guard dictation.target == .onBoard(.toolbar, note: draft), listening.stage == .hidden,
                      out.checkStickies.isEmpty else {
                    throw CheckError("\(step): a dictation on the toolbar showed the slip (\(listening.stage)) or an out sticky")
                }
                guard model.dictation?.session === listening, model.dictation?.cardWordsShown == true else {
                    throw CheckError("\(step): the new card does not show the dictation's words")
                }
                var dealt = order.map(\.uuidString)
                dealt.insert(draft.uuidString, at: pinnedCount)
                guard model.cards.map(\.id) == dealt else {
                    throw CheckError("\(step): the new card is at place \(model.cards.firstIndex { $0.id == draft.uuidString }.map { $0 + 1 } ?? 0), not \(pinnedCount + 1) (the first after the pinned), or the others did not move over")
                }
                try dropOnTopEdge(of: draft)
                guard model.focus == nil else { throw CheckError("\(step): the new card opened in Focus") }
                try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                // Nothing is written while the person speaks: the draft has no file until the save.
                guard store.notes[draft] == nil, Set(store.notes.keys) == notes, files() == written else {
                    throw CheckError("\(step): the draft was written before the save")
                }
                dictation.menuAction()
                try await wait(5, "the words of \(step) to be saved") {
                    !self.dictation.isDictating && self.store.notes[draft] != nil
                }
                guard Set(store.notes.keys) == notes.union([draft]), let note = store.notes[draft] else {
                    throw CheckError("\(step) saved \(store.notes.count - notes.count) stickies, not the draft alone")
                }
                try words(note.plainText, step)
                var expected = order
                expected.insert(draft, at: pinnedCount)
                guard store.orderedNotes.map(\.id) == expected else {
                    throw CheckError("\(step): the saved sticky is not first after the pinned")
                }
                try createdToast(draft, step)
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                guard model.cards.map(\.id) == expected.map(\.uuidString), model.focus == nil,
                      coordinator.phase == .spread, NSApp.keyWindow === coordinator.checkSpreadPanel else {
                    throw CheckError("\(step): after the display the board does not show the sticky in its place, or Focus opened, or the board lost the keyboard")
                }
                guard coordinator.checkUndoToast(), store.notes[draft]?.details.doneAt != nil else {
                    throw CheckError("\(step): the toast's Undo did not move the new sticky to Done")
                }
                report("PASS with the pointer on the toolbar a new card is dealt first after the pinned at the hold, unsaved, not in Focus; it fills with the words and is saved there; \"New sticky · Undo\" moves it to Done")
            }

            // 8i, the cancel: a typed key while listening; the draft goes and the others close up.
            try await sameKeyWindow("a cancelled sticky from the toolbar") {
                let step = "a cancelled sticky from the toolbar"
                try pointAtToolbar(step)
                let order = model.cards.map(\.id)
                let notes = Set(store.notes.keys), written = files()
                // Silence after the words, so the session still listens when the key comes.
                let source = AudioFileSource(url: fixture, silenceAfter: 4)
                dictation.checkMakeSource = { source }
                dictation.menuAction()
                try await wait(5, "a session on the toolbar's new card for \(step)") {
                    self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.noteID != nil
                }
                guard let draft = model.dictation?.noteID, model.cards.count == order.count + 1 else {
                    throw CheckError("\(step): no new card was dealt")
                }
                try key("x", code: 7, step)
                try await wait(2, "the typed key to cancel \(step)") { !self.dictation.isDictating }
                try await wait(2, "the session's picture to go after \(step)") { self.coordinator.checkSpreadModel?.dictation == nil }
                try await settle(0.5)
                guard Set(store.notes.keys) == notes, files() == written, coordinator.dictatedNote(draft) == nil else {
                    throw CheckError("\(step): the cancel left a note or a file")
                }
                guard model.cards.map(\.id) == order else { throw CheckError("\(step): the others did not close up") }
                guard model.toast == nil, coordinator.checkSearchField?.stringValue.isEmpty != false else {
                    throw CheckError("\(step): a toast shows, or the key reached the search field")
                }
                report("PASS a dictation from the toolbar cancelled by a typed key leaves no note and no file; the card goes and the others close up; no toast")
            }

            // 8l. The recorded keys (Dictate with: Key shortcut), the pointer on a card: the session runs to its save.
            // The check cannot press the real shortcut: posting a key event system-wide needs the Accessibility
            // permission, and a key event made in the app would not go through the shortcut's hot key, which takes the
            // real key-downs before any window sees them. So this calls what the shortcut's key-down and key-up call
            // (`keysDown`, `keysUp`, AppDelegate) and holds the session past several input polls. It proves that a
            // keys session on a card is a board session, that nothing in keys mode cancels it by itself (the poll of
            // clicks and scrolls, with the screen quiet), and that the key-up saves onto the card. It does not prove
            // that the real shortcut's key-downs, or their repeats, never reach the board's window.
            try await sameKeyWindow("a keys-mode session on a card") {
                let step = "a keys-mode session on a card"
                Preferences.dictateWith = .keys
                defer { Preferences.dictateWith = .hold }
                try pointAtCard(keysTarget.id, step)
                let notes = Set(store.notes.keys)
                let head = "Keys mode"
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                dictation.keysDown()
                try await wait(5, "a keys-mode session on the card for \(step)") {
                    self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.noteID == keysTarget.id
                }
                guard dictation.target == .onBoard(.card, note: keysTarget.id) else {
                    throw CheckError("\(step): the session is not on the card (\(String(describing: dictation.target)))")
                }
                try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                // Several polls of the click count pass with the keys still down.
                try await settle(4 * Motion.dictationInputPoll)
                guard dictation.isDictating else { throw CheckError("\(step): the session was cancelled before the key-up") }
                dictation.keysUp()
                try await wait(5, "the words of \(step) to be added") {
                    !self.dictation.isDictating && self.store.notes[keysTarget.id]?.plainText != head
                }
                guard Set(store.notes.keys) == notes else { throw CheckError("\(step) made a new sticky") }
                let text = store.notes[keysTarget.id]?.plainText ?? ""
                guard text.hasPrefix(head + "\n") else {
                    throw CheckError("\(step): the sticky says \"\(text)\", not a new line after \"\(head)\"")
                }
                try words(text, step)
                let toast = model.toast
                guard toast?.kind == .added, toast?.noteID == keysTarget.id else {
                    throw CheckError("\(step): the toast is \(String(describing: toast?.kind)), not \"Added to sticky\" for this sticky")
                }
                try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                report("PASS a dictation by the recorded keys with the pointer on a card runs to the key-up and adds its words to the card (\"Added to sticky · Undo\"); the real shortcut's own key-downs are not posted by the check")
            }

            coordinator.toggleSpread()
            try await wait(5, "the board to go after the toolbar steps") { self.coordinator.phase == .idle }
        }

        /// Steps 6a to 6e of the open-board plan (section 6): words dictated with a sticky in Focus go in at the caret
        /// (R18). 6a to 6c drive the editor's live words directly, as the dictation does (`beginLiveWords`,
        /// `showLiveWords`, `commitLiveWords`, `cancelLiveWords`): the live words are never on the undo list and never
        /// saved; the release is one undo step; a cancel gives the text and the selection back exactly. Then the real
        /// path (`runsCaretPathSteps`): 6d, the toast over Focus and its Undo through the editor (R16); 6c by the real
        /// Esc key (R8); 6e, Focus ended and then the board collected while listening, each keeping every word shown
        /// (R15). Step 6 is the real Control hold. The sticky is made for them: "Hello world".
        func caretSession(_ fixture: URL) async throws {
            let original = "Hello world"
            let target = try store.create(text: original)
            coordinator.toggleSpread()
            try await wait(5, "the board to open for the caret steps") { self.coordinator.phase == .spread }
            try await settle(0.5)
            guard let index = coordinator.checkSpreadModel?.cards.firstIndex(where: { $0.id == target.id.uuidString }) else {
                throw CheckError("the caret steps' sticky is not on the board")
            }
            coordinator.checkFocus(index)
            try await wait(5, "the caret steps' sticky to open in Focus") {
                self.coordinator.checkSpreadModel?.focus?.isAnimating == false
            }
            guard let editor = coordinator.checkEditor, let document = coordinator.checkSpreadModel?.focus?.document,
                  document.id == target.id else {
                throw CheckError("the caret steps' sticky has no editor in Focus")
            }
            func stored(_ step: String) throws -> Note {
                guard let note = store.notes[target.id] else { throw CheckError("\(step): the sticky is not in the store") }
                return note
            }
            func saved(_ step: String) throws -> Note {
                guard document.flush() else { throw CheckError("\(step): the editor could not save") }
                return try stored(step)
            }
            // One ordinary edit and its undo first, so the stored bytes are the editor's own: the bytes compared below
            // are then the note's as the editor writes it, before and after.
            editor.setSelectedRange(NSRange(location: (original as NSString).length, length: 0))
            editor.insertText("!", replacementRange: editor.selectedRange())
            try await settle(0.2)
            editor.undo(nil)
            guard editor.string == original else { throw CheckError("the caret steps' first edit did not undo") }
            let before = try saved("the caret steps").rtfData

            // 6a. A caret in the middle of a line: the live words stand there and grow, with nothing on the undo list
            // and nothing saved; the release puts them in as one undo step; one undo gives the bytes from before.
            try await sameKeyWindow("words at the caret") {
                let step = "words at the caret"
                editor.setSelectedRange(NSRange(location: 6, length: 0))
                let couldUndo = editor.undoManager?.canUndo
                guard editor.beginLiveWords(), editor.showsLiveWords else { throw CheckError("\(step): the live words did not start") }
                // A letter follows the caret, so a space goes after the words (the caret rule's spaces).
                editor.showLiveWords(confirmed: "", provisional: "big")
                guard editor.string == "Hello big world" else { throw CheckError("\(step): the live words show \"\(editor.string)\"") }
                editor.showLiveWords(confirmed: "big", provisional: "bold")
                guard editor.string == "Hello big bold world", editor.selectedRange() == NSRange(location: 15, length: 0) else {
                    throw CheckError("\(step): the live words show \"\(editor.string)\" with the caret at \(editor.selectedRange())")
                }
                guard editor.undoManager?.canUndo == couldUndo, !document.holdsUnsavedText else {
                    throw CheckError("\(step): the live words went on the undo list or into the note")
                }
                try await settle(0.3)
                guard try stored(step).rtfData == before else { throw CheckError("\(step): the live words were saved") }
                guard editor.commitLiveWords("big bold"), !editor.showsLiveWords else {
                    throw CheckError("\(step): the release put no words in")
                }
                guard editor.string == "Hello big bold world", editor.selectedRange() == NSRange(location: 15, length: 0) else {
                    throw CheckError("\(step): after the release the sticky says \"\(editor.string)\", caret at \(editor.selectedRange())")
                }
                guard try saved(step).plainText == "Hello big bold world" else { throw CheckError("\(step): the words were not saved") }
                // The undo group of the release closes at the end of its turn of the run loop, as a key press's does.
                try await settle(0.2)
                editor.undo(nil)
                guard editor.string == original, editor.undoManager?.canUndo == couldUndo else {
                    throw CheckError("\(step): one undo left \"\(editor.string)\", or more than one step was recorded")
                }
                guard try saved(step).rtfData == before else {
                    throw CheckError("\(step): after one undo the sticky's bytes are not the ones from before")
                }
                report("PASS words at the caret show live and go in at the release as one undo step; one undo gives the sticky's bytes from before")
            }

            // 6b. A word selected: the live words take its place, and the release replaces it.
            try await sameKeyWindow("words over a selection") {
                let step = "words over a selection"
                editor.setSelectedRange(NSRange(location: 6, length: 5))
                guard editor.beginLiveWords(), editor.string == "Hello " else {
                    throw CheckError("\(step): the selection was not taken out for the session (\"\(editor.string)\")")
                }
                editor.showLiveWords(confirmed: "", provisional: "there")
                guard editor.string == "Hello there" else { throw CheckError("\(step): the live words show \"\(editor.string)\"") }
                guard editor.commitLiveWords("there"), editor.string == "Hello there",
                      try saved(step).plainText == "Hello there" else {
                    throw CheckError("\(step): after the release the sticky says \"\(editor.string)\"")
                }
                try await settle(0.2)
                editor.undo(nil)
                guard editor.string == original, try saved(step).rtfData == before else {
                    throw CheckError("\(step): one undo did not give back the selected word")
                }
                report("PASS words dictated over a selection replace it; one undo gives the word back")
            }

            // 6c. A cancel while words show: the text and the selection are as before, nothing was written and nothing
            // is on the undo list; Focus stays open. An edit while words show is refused, and a save while words show
            // (as the board closing makes) stores none of them.
            try await sameKeyWindow("a cancel at the caret") {
                let step = "a cancel at the caret"
                let selection = NSRange(location: 6, length: 5)
                editor.setSelectedRange(selection)
                let couldUndo = editor.undoManager?.canUndo
                let edited = try stored(step).details.edited
                guard editor.beginLiveWords() else { throw CheckError("\(step): the live words did not start") }
                for (confirmed, provisional) in [("", "one"), ("one", "two three"), ("one two", "")] {
                    editor.showLiveWords(confirmed: confirmed, provisional: provisional)
                }
                editor.insertText("x", replacementRange: editor.selectedRange())
                guard editor.string == "Hello one two" else {
                    throw CheckError("\(step): an edit went in while the words showed (\"\(editor.string)\")")
                }
                try await settle(0.3)
                editor.cancelLiveWords()
                guard !editor.showsLiveWords, editor.string == original, editor.selectedRange() == selection,
                      editor.undoManager?.canUndo == couldUndo else {
                    throw CheckError("\(step): after the cancel the sticky says \"\(editor.string)\", selection \(editor.selectedRange())")
                }
                let note = try stored(step)
                guard note.rtfData == before, note.details.edited == edited, !document.holdsUnsavedText else {
                    throw CheckError("\(step): something was written during the session")
                }
                guard coordinator.phase == .focus, coordinator.checkSpreadModel?.focus?.document.id == target.id else {
                    throw CheckError("\(step): Focus closed")
                }

                // A save while words show: an edit not saved yet, then live words, then the editor's save.
                editor.setSelectedRange(NSRange(location: (original as NSString).length, length: 0))
                editor.insertText("!", replacementRange: editor.selectedRange())
                guard editor.beginLiveWords() else { throw CheckError("\(step): the second session did not start") }
                editor.showLiveWords(confirmed: "never", provisional: "kept")
                guard try saved(step).plainText == original + "!" else {
                    throw CheckError("\(step): a save while words showed stored \"\(try stored(step).plainText)\"")
                }
                editor.cancelLiveWords()
                guard editor.string == original + "!" else { throw CheckError("\(step): the second cancel left \"\(editor.string)\"") }
                try await settle(0.2)
                editor.undo(nil)
                guard editor.string == original, try saved(step).rtfData == before else {
                    throw CheckError("\(step): the edit before the second session did not undo")
                }
                report("PASS a cancel at the caret gives back the text and the selection exactly; nothing written or on the undo list; an edit while words show is refused; a save while they show stores none of them")
            }

            // 6d. Once a dictation in Focus goes to the caret (open-board plan, task 19): a real session with the
            // fixture, its toast "Added to sticky · Undo" over Focus, and the toast's Undo takes the words out.
            if DictationCheck.runsCaretPathSteps {
                try await sameKeyWindow("the toast over Focus") {
                    let step = "the toast over Focus"
                    editor.setSelectedRange(NSRange(location: 6, length: 0))
                    let source = AudioFileSource(url: fixture)
                    dictation.checkMakeSource = { source }
                    dictation.menuAction()
                    try await wait(5, "a caret session for \(step)") {
                        self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.kind == .caret
                    }
                    try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                    dictation.menuAction()
                    try await wait(5, "the words of \(step) to go in") { !self.dictation.isDictating && editor.string != original }
                    let toast = coordinator.checkSpreadModel?.toast
                    guard toast?.kind == .added, toast?.noteID == target.id, coordinator.phase == .focus else {
                        throw CheckError("\(step): the toast is \(String(describing: toast?.kind)) for \(String(describing: toast?.noteID)), not \"Added to sticky\" over Focus")
                    }
                    guard coordinator.checkUndoToast(), editor.string == original, try saved(step).rtfData == before else {
                        throw CheckError("\(step): the toast's Undo left \"\(editor.string)\"")
                    }
                    guard coordinator.checkSpreadModel?.toast == nil else { throw CheckError("\(step): the toast still shows after its Undo") }
                    // The toast's Undo acts only while the text is what the dictation left (R16): after a typed edit
                    // it only closes the toast, and the edit stays.
                    try await caretSave(editor, fixture, "the toast after an edit")
                    try await wait(3, "the display of the toast after an edit to end") {
                        self.coordinator.checkSpreadModel?.dictation == nil
                    }
                    editor.insertText("!", replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
                    let edited = editor.string
                    guard coordinator.checkSpreadModel?.toast?.kind == .added else {
                        throw CheckError("\(step): the toast closed at a typed edit")
                    }
                    _ = coordinator.checkUndoToast()
                    guard editor.string == edited, coordinator.checkSpreadModel?.toast == nil else {
                        throw CheckError("\(step): after a typed edit the toast's Undo changed the text (\"\(editor.string)\") or stayed")
                    }
                    // Back to the sticky as it was: the edit, then the dictation, by the editor's own undo.
                    try await settle(0.2)
                    editor.undo(nil)
                    editor.undo(nil)
                    guard editor.string == original, try saved(step).rtfData == before else {
                        throw CheckError("\(step): two undos left \"\(editor.string)\", not the sticky from before")
                    }
                    report("PASS a dictation in Focus shows \"Added to sticky · Undo\" over Focus; its Undo takes the words out; after a typed edit the Undo only closes the toast")
                }

                // Formatting adds an undo step even though the words stay the same.
                try await sameKeyWindow("the toast after formatting") {
                    let step = "the toast after formatting"
                    try await caretSave(editor, fixture, step)
                    try await wait(3, "the display of \(step) to end") { self.coordinator.checkSpreadModel?.dictation == nil }
                    editor.setSelectedRange(NSRange(location: 0, length: 5))
                    editor.toggleNoteUnderline(nil)
                    let formatted = try saved(step).rtfData
                    guard editor.currentFormat.underline, coordinator.checkUndoToast(),
                          try saved(step).rtfData == formatted else {
                        throw CheckError("\(step): the toast changed a later formatting edit")
                    }
                    try await settle(0.2)
                    editor.undo(nil)
                    editor.undo(nil)
                    guard try saved(step).rtfData == before else {
                        throw CheckError("\(step): ordinary Undo did not restore the formatting and dictation separately")
                    }
                    report("PASS the dictation toast leaves later underlining intact; both edits remain separately undoable")
                }

                try await sameKeyWindow("a failed caret save") {
                    let step = "a failed caret save"
                    let notes = Set(store.notes.keys)
                    let encode = document.encode, onError = document.onError
                    var reportedError = false
                    document.onError = { _ in reportedError = true }
                    document.encode = { _ in throw CheckError("made-up caret encoding failure") }
                    defer { document.encode = encode; document.onError = onError }
                    editor.setSelectedRange(NSRange(location: 6, length: 5))
                    try await caretSave(editor, fixture, step)
                    let retained = editor.string
                    guard reportedError, document.holdsUnsavedText, try stored(step).rtfData == before,
                          Set(store.notes.keys) == notes, coordinator.checkSpreadModel?.toast == nil,
                          coordinator.checkSpreadModel?.dictation?.kept == true else {
                        throw CheckError("\(step): the failed edit was reported as saved, duplicated or lost")
                    }
                    document.encode = encode
                    guard try saved(step).plainText == retained else { throw CheckError("\(step): retry lost the words") }
                    editor.undo(nil)
                    guard try saved(step).rtfData == before else { throw CheckError("\(step): Undo lost the original selection") }
                    report("PASS a failed caret save keeps the edit for retry without a success toast or another note; Undo restores the original")
                }

                // 6c by the real Esc key: while a caret session listens, Esc cancels and is used up. Focus stays open,
                // the text and the selection are as before, and nothing was written (the modified date is unchanged).
                try await sameKeyWindow("Esc at the caret") {
                    let step = "Esc at the caret"
                    let selection = NSRange(location: 6, length: 5)
                    editor.setSelectedRange(selection)
                    let edited = try stored(step).details.edited
                    let source = AudioFileSource(url: fixture, silenceAfter: 6)
                    dictation.checkMakeSource = { source }
                    dictation.menuAction()
                    try await wait(5, "a caret session for \(step)") {
                        self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.kind == .caret
                    }
                    try await wait(10, "live words at the caret for \(step)") { editor.showsLiveWords && editor.string != "Hello " }
                    coordinator.checkEscapeKey()
                    try await wait(5, "the caret session to end at Esc") { !self.dictation.isDictating && !editor.showsLiveWords }
                    guard editor.string == original, editor.selectedRange() == selection else {
                        throw CheckError("\(step): after Esc the sticky says \"\(editor.string)\", selection \(editor.selectedRange())")
                    }
                    let note = try stored(step)
                    guard note.rtfData == before, note.details.edited == edited, !document.holdsUnsavedText else {
                        throw CheckError("\(step): something was written during the session")
                    }
                    guard coordinator.phase == .focus, coordinator.checkSpreadModel?.focus?.document.id == target.id,
                          coordinator.checkSpreadModel?.toast == nil else {
                        throw CheckError("\(step): Esc closed Focus, or a toast shows")
                    }
                    try await wait(2, "the session's picture to go after \(step)") {
                        self.coordinator.checkSpreadModel?.dictation == nil
                    }
                    report("PASS Esc while a caret session listens cancels and is used up: Focus stays, the text and the selection are as before, nothing was written")
                }

                // 6e, leaving Focus while listening (R15): every word shown goes in at the caret before the editor
                // saves; nothing is lost, no sticky is made, and no toast shows.
                try await sameKeyWindow("leaving Focus while listening") {
                    let step = "leaving Focus while listening"
                    editor.setSelectedRange(NSRange(location: 6, length: 0))
                    let shown = try await listenAtCaret(editor, fixture, step)
                    let notes = Set(store.notes.keys)
                    coordinator.checkEscape()
                    guard !dictation.isDictating, !editor.showsLiveWords else {
                        throw CheckError("\(step): the dictation still runs after Focus ended")
                    }
                    try await wait(5, "Focus to finish returning for \(step)") {
                        self.coordinator.phase == .spread && self.coordinator.checkSpreadModel?.focus == nil
                    }
                    let text = try stored(step).plainText
                    guard text.hasPrefix("Hello "), text.hasSuffix(" world"),
                          Self.words(of: String(text.dropFirst(6).dropLast(6))) == shown else {
                        throw CheckError("\(step): the sticky says \"\(text)\", not the words shown \(shown) at the caret")
                    }
                    guard Set(store.notes.keys) == notes, coordinator.checkSpreadModel?.toast == nil,
                          coordinator.checkSpreadModel?.dictation == nil else {
                        throw CheckError("\(step) made a sticky, or a toast or the session's picture is left")
                    }
                    report("PASS leaving Focus while a caret session listens puts every word shown in at the caret; no new sticky, no toast")
                }

                // 6e. The board collected while listening at the caret (R15): every word shown is in the note on disk,
                // before the editor is flushed; no sticky is made. The key window is compared up to the collect only.
                // The caret at the end, after the words of the step before: one space goes before the new words.
                let step = "the board collected at the caret"
                let head = try stored(step).plainText
                guard let at = coordinator.checkSpreadModel?.cards.firstIndex(where: { $0.id == target.id.uuidString }) else {
                    throw CheckError("\(step): the sticky is not on the board")
                }
                coordinator.checkFocus(at)
                try await wait(5, "the sticky to open in Focus again for \(step)") {
                    let focus = self.coordinator.checkSpreadModel?.focus
                    return focus?.document.id == target.id && focus?.isAnimating == false &&
                        focus?.document.textView?.preparedForWindow == true
                }
                guard let again = coordinator.checkEditor, coordinator.checkSpreadModel?.focus?.document.id == target.id,
                      again.string == head else {
                    throw CheckError("\(step): the sticky did not open again as \"\(head)\"")
                }
                var shown: [String] = []
                try await sameKeyWindow("listening before the board is collected at the caret") {
                    again.setSelectedRange(NSRange(location: (head as NSString).length, length: 0))
                    shown = try await listenAtCaret(again, fixture, step)
                }
                let notes = Set(store.notes.keys)
                coordinator.collectNow()
                guard !dictation.isDictating else { throw CheckError("\(step): the dictation still runs after the board went") }
                // Read back from the files, as the next launch would.
                let files = try NoteStore(layout: store.layout)
                try files.load()
                let disk = files.notes[target.id]?.plainText ?? ""
                guard disk.hasPrefix(head + " "), Self.words(of: String(disk.dropFirst(head.count + 1))) == shown else {
                    throw CheckError("\(step): the note on disk says \"\(disk)\", not \"\(head)\" and the words shown \(shown)")
                }
                guard Set(store.notes.keys) == notes else { throw CheckError("\(step) made a new sticky") }
                try await wait(5, "the board to go for \(step)") { self.coordinator.phase == .idle }
                report("PASS the board collected while a caret session listens: every word shown is in the note on disk; no new sticky")
                return
            }

            coordinator.checkEscape()
            try await wait(5, "Focus to close after the caret steps") { self.coordinator.phase == .spread }
            coordinator.toggleSpread()
            try await wait(5, "the board to go after the caret steps") { self.coordinator.phase == .idle }
        }

        /// One menu dictation from the fixture at the caret of the sticky in Focus, to its save: the words go in.
        func caretSave(_ editor: EditorTextView, _ fixture: URL, _ step: String) async throws {
            let start = editor.string
            let source = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { source }
            dictation.menuAction()
            try await wait(5, "a caret session for \(step)") {
                self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.kind == .caret
            }
            try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
            dictation.menuAction()
            try await wait(5, "the words of \(step) to go in") { !self.dictation.isDictating && editor.string != start }
        }

        /// A menu dictation at the caret, still listening, with words shown at the caret: the words shown, read with
        /// no wait before the caller acts, so no new word comes in between.
        func listenAtCaret(_ editor: EditorTextView, _ fixture: URL, _ step: String) async throws -> [String] {
            // Silence after the words, so the session still listens when the caller acts.
            let source = AudioFileSource(url: fixture, silenceAfter: 6)
            dictation.checkMakeSource = { source }
            dictation.menuAction()
            try await wait(5, "a caret session for \(step)") {
                self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.kind == .caret
            }
            try await wait(10, "the sentence to be fed for \(step)") { source.fedSeconds >= 2 }
            try await wait(5, "words shown at the caret for \(step)") {
                editor.showsLiveWords && (!self.listening.provisional.isEmpty || !self.listening.confirmed.isEmpty)
            }
            return Self.words(of: listening.confirmed + " " + listening.provisional)
        }

        /// One menu dictation from the fixture with the pointer on the glass: a board session of the glass kind with
        /// its paper, no slip at the top and no out sticky; then one new sticky with the fixture's words. The new card
        /// is not in the grid while the paper still hangs. `whileListening` runs once the fixture is fed, before the
        /// stop; `released` right after the stop. Returns the new sticky's id.
        func glassSave(_ fixture: URL, _ step: String, whileListening: () throws -> Void = {},
                       released: () throws -> Void = {}) async throws -> UUID {
            let source = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { source }
            let notes = Set(store.notes.keys)
            dictation.menuAction()
            try await wait(5, "a session on the glass for \(step)") {
                let picture = self.coordinator.checkSpreadModel?.dictation
                return self.dictation.isDictating && picture?.kind == .glass && picture?.paperShown == true
            }
            guard dictation.target == .onBoard(.glass, note: nil), listening.stage == .hidden, out.checkStickies.isEmpty else {
                throw CheckError("\(step): a dictation on the glass showed the slip (\(listening.stage)) or an out sticky")
            }
            guard coordinator.checkSpreadModel?.dictation?.session === listening else {
                throw CheckError("\(step): the hanging paper does not show the dictation's words")
            }
            try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
            try whileListening()
            dictation.menuAction()
            try released()
            let cards = coordinator.checkSpreadModel?.cards.map(\.id)
            try await wait(5, "the sticky of \(step) to be saved") {
                !self.dictation.isDictating && self.store.notes.count == notes.count + 1
            }
            guard let new = Set(store.notes.keys).subtracting(notes).first, let note = store.notes[new] else {
                throw CheckError("\(step) saved no sticky")
            }
            if let model = coordinator.checkSpreadModel, let picture = model.dictation, !picture.slid {
                guard picture.ticked, picture.paperShown, model.cards.map(\.id) == cards,
                      !model.cards.contains(where: { $0.id == new.uuidString }) else {
                    throw CheckError("\(step): the new card is in the grid, or the paper is gone, before the slide")
                }
            }
            try words(note.plainText, step)
            return new
        }

        /// The toast says "New sticky · Undo" for this sticky.
        func createdToast(_ id: UUID, _ step: String) throws {
            let toast = coordinator.checkSpreadModel?.toast
            guard toast?.kind == .created, toast?.noteID == id else {
                throw CheckError("\(step): the toast is \(String(describing: toast?.kind)), not \"New sticky\" for the new sticky")
            }
        }

        /// Puts the check's pointer on the glass in the gap before the card at `index` in its row (after the card at
        /// `index - 1`). Cards lean and tilt, so a few heights along the gap are tried until the board calls one glass.
        func pointAtGap(before index: Int, _ step: String) throws {
            guard let model = coordinator.checkSpreadModel, model.layout.slots.indices.contains(index), index >= 1 else {
                throw CheckError("\(step): the board has no card \(index + 1)")
            }
            let a = model.layout.slots[index - 1], b = model.layout.slots[index]
            guard abs(a.midY - b.midY) < 0.5 else {
                throw CheckError("\(step): cards \(index) and \(index + 1) are not in one row on this screen")
            }
            let x = (a.midX + b.midX) / 2
            for share in [0, -0.3, 0.3, -0.45, 0.45] as [CGFloat] {
                let point = CGPoint(x: x, y: a.midY + share * a.height - model.scrollOffset)
                if (try? self.point(at: point, glass: step)) != nil { return }
            }
            throw CheckError("\(step): no point in the gap before card \(index + 1) is glass")
        }

        /// Puts the check's pointer at this board point (top-left, y down), in screen points, if the board calls it glass.
        func point(at board: CGPoint, glass step: String) throws {
            guard let panel = coordinator.checkSpreadPanel else { throw CheckError("\(step): the board has no window") }
            let screen = CGPoint(x: panel.frame.minX + board.x, y: panel.frame.maxY - board.y)
            guard case .glass = coordinator.boardDictationTarget(at: screen).kind else {
                throw CheckError("\(step): the board does not call \(board) glass")
            }
            dictation.checkPointer = screen
        }

        /// Puts the check's pointer on the centre of the toolbar of the open board, in screen points (plan R22).
        func pointAtToolbar(_ step: String) throws {
            guard let model = coordinator.checkSpreadModel, let panel = coordinator.checkSpreadPanel else {
                throw CheckError("\(step): the board has no window")
            }
            let centre = model.shoeFinal.center
            let point = CGPoint(x: panel.frame.minX + centre.x, y: panel.frame.maxY - centre.y)
            guard case .toolbar = coordinator.boardDictationTarget(at: point).kind else {
                throw CheckError("\(step): the board does not call the toolbar's centre the toolbar")
            }
            dictation.checkPointer = point
        }

        /// Puts the check's pointer on the glass of the open board: the first of a few empty corners the board itself
        /// calls glass (plan R2), in screen points (plan R22).
        func pointAtGlass(_ step: String) throws {
            guard let panel = coordinator.checkSpreadPanel else { throw CheckError("\(step): the board has no window") }
            let frame = panel.frame
            let candidates = [CGPoint(x: frame.minX + 4, y: frame.minY + 4), CGPoint(x: frame.maxX - 4, y: frame.minY + 4),
                              CGPoint(x: frame.midX, y: frame.minY + 4)]
            for point in candidates {
                if case .glass = coordinator.boardDictationTarget(at: point).kind {
                    dictation.checkPointer = point
                    return
                }
            }
            throw CheckError("\(step): no empty corner of the board is glass")
        }

        /// Puts the check's pointer on the centre of this sticky's card, in screen points (plan R22).
        func pointAtCard(_ id: UUID, _ step: String) throws {
            guard let model = coordinator.checkSpreadModel, let panel = coordinator.checkSpreadPanel,
                  let index = model.cards.firstIndex(where: { $0.id == id.uuidString }),
                  model.layout.slots.indices.contains(index) else {
                throw CheckError("\(step): the sticky has no card on the board")
            }
            let centre = model.cards[index].lean.center(in: model.layout.slots[index])
            dictation.checkPointer = CGPoint(x: panel.frame.minX + centre.x,
                                             y: panel.frame.maxY - (centre.y - model.scrollOffset))
        }

        /// The session's drop is on the centre of this sticky's card's top edge, in board points, within 1 pt.
        /// Worked out here by hand, not with the board's own helper: the card grows by the hover scale about its
        /// centre and comes up by the hover rise, both turned with its tilt; under Reduce Motion it does neither.
        func dropOnTopEdge(of id: UUID) throws {
            guard let model = coordinator.checkSpreadModel,
                  let index = model.cards.firstIndex(where: { $0.id == id.uuidString }),
                  model.layout.slots.indices.contains(index) else {
                throw CheckError("the drop check: the sticky has no card on the board")
            }
            guard let drop = model.dictation?.dropCenter else {
                throw CheckError("the drop check: a session listens on the card, but it has no drop")
            }
            let card = model.cards[index]
            let centre = card.lean.center(in: model.layout.slots[index])
            let reach = model.layout.side / 2 * (model.reduced ? 1 : Theme.hoverScale) + (model.reduced ? 0 : Theme.hoverRise)
            let angle = card.tilt * .pi / 180
            let expected = CGPoint(x: centre.x + reach * sin(angle), y: centre.y - model.scrollOffset - reach * cos(angle))
            guard hypot(drop.x - expected.x, drop.y - expected.y) <= 1 else {
                throw CheckError("the drop is at \(drop), not on the card's top-edge centre \(expected)")
            }
        }

        /// Open the sticky while its board toast is available, or read the existing editor if it stayed open.
        func openCardForToast(_ id: UUID, _ step: String) async throws -> EditorTextView {
            guard let model = coordinator.checkSpreadModel,
                  let index = model.cards.firstIndex(where: { $0.id == id.uuidString }) else {
                throw CheckError("\(step): the sticky is missing from the board")
            }
            if model.focus == nil { coordinator.checkFocus(index) }
            try await wait(3, "the editor for \(step) to open") {
                model.focus?.document.id == id && self.coordinator.checkEditor != nil
            }
            guard let editor = coordinator.checkEditor else { throw CheckError("\(step): the editor went away") }
            return editor
        }

        /// One menu dictation from the fixture onto the card under the check's pointer: the sticky's words grow,
        /// no sticky is made, and the toast says "Added to sticky".
        func addOnto(_ id: UUID, _ fixture: URL, _ step: String) async throws {
            let source = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { source }
            let notes = Set(store.notes.keys)
            let before = store.notes[id]?.rtfData
            dictation.menuAction()
            try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
            dictation.menuAction()
            try await wait(5, "the words of \(step) to be added to the sticky") {
                !self.dictation.isDictating && self.store.notes[id]?.rtfData != before
            }
            guard Set(store.notes.keys) == notes else { throw CheckError("\(step) made a new sticky") }
            try await wait(1, "the toast of \(step) to say the words were added") {
                let toast = self.coordinator.checkSpreadModel?.toast
                return toast?.kind == .added && toast?.noteID == id
            }
            try words(store.notes[id]?.plainText ?? "", step)
        }

        /// A menu dictation onto this sticky's card, cancelled by `press` while it listens: nothing is saved, the
        /// session's picture goes, and no toast shows.
        func cancelOnCard(_ id: UUID, _ fixture: URL, _ what: String, _ press: () throws -> Void) async throws {
            guard let before = store.notes[id]?.rtfData else { throw CheckError("the sticky for \(what) is not in the store") }
            let notes = Set(store.notes.keys)
            // Silence after the words, so the session still listens when the press comes.
            let source = AudioFileSource(url: fixture, silenceAfter: 4)
            dictation.checkMakeSource = { source }
            dictation.menuAction()
            try await wait(5, "a session on the card before \(what)") {
                self.dictation.isDictating && self.coordinator.checkSpreadModel?.dictation?.noteID == id
            }
            try press()
            try await wait(2, "\(what) to cancel the dictation") { !self.dictation.isDictating }
            try await wait(2, "the session's picture to go after \(what)") {
                self.coordinator.checkSpreadModel?.dictation == nil
            }
            try await settle(0.5)
            guard store.notes[id]?.rtfData == before, Set(store.notes.keys) == notes else {
                throw CheckError("\(what) cancelled, but words were saved")
            }
            guard coordinator.checkSpreadModel?.toast == nil else { throw CheckError("\(what) cancelled, but a toast shows") }
        }

        /// A key press, sent to the board's window through the application as the keyboard sends it.
        func key(_ characters: String, code: UInt16, _ step: String) throws {
            guard let panel = coordinator.checkSpreadPanel,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: now,
                                               windowNumber: panel.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false,
                                               keyCode: code) else {
                throw CheckError("\(step): the made-up key could not be made")
            }
            NSApp.sendEvent(event)
        }

        // MARK: Out stickies (docs/plans/2026-11-18-sticky-stays-step-1.md, section 6)

        var out: OutStickyController { dictation.out }
        var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

        func sticky(_ id: OutStickies.ID) -> OutStickies.Sticky? { out.checkStickies.first { $0.id == id } }
        func phase(_ id: OutStickies.ID) -> OutStickies.Phase? { sticky(id)?.phase }

        /// A part of the sticky's layout, in global points (y up).
        func global(_ id: OutStickies.ID, _ part: (OutStickyLayout) -> CGRect) -> CGRect? {
            guard let panel = out.checkPanel(id), let model = out.checkModel(id) else { return nil }
            let rect = part(model.layout), frame = panel.frame
            return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }

        func paper(_ id: OutStickies.ID, _ step: String) throws -> CGRect {
            guard let rect = global(id, { $0.paper }) else { throw CheckError("\(step): the out sticky has no panel") }
            return rect
        }

        static func centre(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

        /// Equal within half a point: the window server keeps a window's origin on whole points (seen on a 2x
        /// screen, Nov 18), so a place the geometry gives in half points (the centre of a screen with an odd
        /// height) moves by half a point at most.
        static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 0.5 + 0.001 }

        static func near(_ a: CGRect, _ b: CGRect) -> Bool {
            near(a.minX, b.minX) && near(a.minY, b.minY) && abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001
        }

        /// A dictation through the menu with the board closed: its out sticky's id.
        func outSave(_ step: String, _ fixture: URL, began: () -> Void = {}) async throws -> OutStickies.ID {
            guard !coordinator.isBoardOpen else { throw CheckError("\(step) began with the board open") }
            _ = try await quickSave(step, fixture, began: began)
            guard case .out(let id) = dictation.target, let note = sticky(id)?.note else {
                throw CheckError("\(step) did not go to an out sticky")
            }
            outSaved.append(note)
            return id
        }

        /// Independently project a point on the flat preview to the place SwiftUI draws it on screen.
        /// A raw layout point near the 12-point margin can land in the words after the paper tilts and lifts.
        func drawnPoint(_ point: CGPoint, on id: OutStickies.ID, _ step: String) throws -> CGPoint {
            guard let model = out.checkModel(id), let group = global(id, { $0.paper.union($0.drop) }) else {
                throw CheckError("\(step): the target paper has no layout")
            }
            let rect = try paper(id, step)
            let x = point.x - group.midX, y = point.y - rect.maxY
            let angle = -model.tilt * .pi / 180
            let turned = CGPoint(x: group.midX + x * cos(angle) - y * sin(angle),
                                 y: rect.maxY + x * sin(angle) + y * cos(angle))
            let lifted = model.pointedAt && !Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            let scale = lifted ? Theme.hoverScale : 1
            return CGPoint(x: group.midX + (turned.x - group.midX) * scale,
                           y: group.midY + (turned.y - group.midY) * scale + (lifted ? Theme.hoverRise : 0))
        }

        func margin(_ id: OutStickies.ID, _ step: String) throws -> CGPoint {
            let rect = try paper(id, step)
            return try drawnPoint(CGPoint(x: rect.minX + rect.width / 4, y: rect.maxY - Theme.outPadding / 2),
                                  on: id, step)
        }

        /// A press and its release on the margin: a fresh sticky stays.
        func keepOut(_ id: OutStickies.ID, _ step: String) throws {
            let at = try margin(id, step)
            out.checkPress(id, at: at)
            out.checkRelease(id)
            guard phase(id) == .staying else { throw CheckError("\(step): a press left the out sticky \(String(describing: phase(id))), not staying") }
        }

        func waitGone(_ id: OutStickies.ID, _ seconds: TimeInterval, _ what: String) async throws {
            try await wait(seconds, what) { self.sticky(id) == nil && self.out.checkPanel(id) == nil }
        }

        /// The keep and the quiet time take effect only while no sticky is in the rules.
        func setTimes(keep: TimeInterval?, quiet: TimeInterval?, _ step: String) async throws {
            try await wait(3, "every out sticky to be gone before \(step)") { self.out.checkStickies.isEmpty }
            out.checkKeep = keep
            out.checkQuiet = quiet
        }

        /// Sleeps until `time` (uptime).
        func until(_ time: TimeInterval) async throws { try await settle(max(0, time - now)) }

        /// A made-up mouse event at `point` (global), through the application as the window server would hand it.
        func send(_ type: NSEvent.EventType, at point: CGPoint, to panel: NSWindow, _ step: String) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
                                                 modifierFlags: [], timestamp: now, windowNumber: panel.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1,
                                                 pressure: type == .leftMouseDown ? 1 : 0) else {
                throw CheckError("\(step): the made-up mouse event could not be made")
            }
            NSApp.sendEvent(event)
        }

        /// What the person's Mac shows in front: our key window, whether we are the active app, the front app.
        func front() -> (NSWindow?, Bool, NSRunningApplication?) {
            (NSApp.keyWindow, NSApp.isActive, NSWorkspace.shared.frontmostApplication)
        }

        func sameFront(_ before: (NSWindow?, Bool, NSRunningApplication?), _ step: String) throws {
            let after = front()
            guard after.0 === before.0, after.1 == before.1, after.2 == before.2 else {
                throw CheckError("\(step) changed the key window, the active app or the front app")
            }
        }

        /// Every key of the in-memory store the check runs on, with its value as text: a key written for the
        /// first time counts as a change too.
        static func settings() -> [String: String] { Preferences.checkMemory }

        /// Every file under the made-up notes root, as paths relative to it.
        func files() -> Set<String> {
            // The temporary folder is reached through a link (/var is /private/var): both sides resolved.
            let root = store.layout.root.resolvingSymlinksInPath().path
            guard let walk = FileManager.default.enumerator(at: store.layout.root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
            var found = Set<String>()
            for case let url as URL in walk where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                found.insert(String(url.resolvingSymlinksInPath().path.dropFirst(root.count)))
            }
            return found
        }

        /// A path the layout builds from its root, relative to that root.
        func relative(_ url: URL) -> String { String(url.path.dropFirst(store.layout.root.path.count)) }

        /// The 20 steps of section 6 (the 20th, the top's shapes, needs no screen): a dictation with the board closed makes a sticky under the pointer that
        /// stays out, goes back up by itself or when the person goes back to work, and is kept by a touch.
        func outStickies(_ fixture: URL, on screen: NSScreen) async throws -> String {
            let metrics = Theme.outStickyMetrics
            let visible = screen.visibleFrame
            let topInset = ScreenResolver.topInset(of: screen)
            let screenID = ScreenResolver.id(of: screen)
            let centre = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            // The top's lean (round 4): toward the carried paper's side of the top's centre, and 0 at rest.
            let topAnchor = ScreenResolver.anchor(of: screen)
            func leansToward(_ id: OutStickies.ID, _ step: String, side expected: CGFloat? = nil) throws {
                let lean = coordinator.checkTopLean(onScreen: screenID) ?? 0
                let side = try paper(id, step).midX - topAnchor.x
                let want = expected ?? (side < 0 ? -1 : 1)
                guard side * want > 0, lean * want > 0 else {
                    throw CheckError("\(step) the paper is \(Int(side)) pt from the top's centre and the top leans \(lean), not \(want < 0 ? "left" : "right")")
                }
            }
            func leanIsZero(_ step: String) throws {
                let lean = coordinator.checkTopLean(onScreen: screenID) ?? 0
                guard lean == 0 else { throw CheckError("\(step) the top leans \(lean), not 0") }
            }
            // The flights are proven with motion on, whatever System Settings says; step 16 turns it off.
            let reduceMotion = MotionTuning.shared.reduceMotionOverride
            MotionTuning.shared.reduceMotionOverride = false
            defer { MotionTuning.shared.reduceMotionOverride = reduceMotion }
            guard let water = coordinator.checkPeekModel(onScreen: screenID) else {
                throw CheckError("the screen of the out-sticky steps has no top")
            }
            /// The top's water back at rest, straight, once a carry or a flight up has ended.
            func topAtRest(_ step: String) async throws {
                do {
                    try await wait(2, "the top's water to be back at rest after \(step)") { water.checkWaterAtRest }
                } catch {
                    throw CheckError("\(error.localizedDescription): its water is \(water.liquid), leaning \(water.lean), the last carry sign \(water.lastCarrySign)")
                }
            }
            /// The peek's openings in these steps (step 19 allows them).
            let peekOpenings = 2
            // The VoiceOver step toggles this preference. Give it a stored starting value to restore.
            Preferences.dictation = true
            let settingsBefore = Self.settings()
            let filesBefore = files()
            outSaved = []
            let start = now

            // 1. Under the pointer.
            out.checkPointer = centre
            let first = front()
            var budAtStart = false
            let one = try await outSave("the out sticky", fixture) { budAtStart = water.liquid == Theme.dropBud }
            guard budAtStart else {
                throw CheckError("as the out sticky's drop left the top, the top's water was \(water.liquid), not the bud")
            }
            try await wait(2, "one out sticky after the first out save") { self.out.checkStickies.count == 1 }
            guard let model1 = out.checkModel(one), let panel1 = out.checkPanel(one) else {
                throw CheckError("the out sticky has no panel")
            }
            try await wait(1, "the out sticky's paper to take its measured height") { model1.layout.paper.height == model1.paperHeight }
            let birth = OutStickyGeometry.birth(tip: centre, screen: screen.frame, visible: visible, topInset: topInset,
                                                metrics: metrics)
            let expected1 = OutStickyGeometry.paperFrame(birth, height: model1.paperHeight, metrics: metrics)
            let paper1 = try paper(one, "the out sticky")
            guard Self.near(paper1, expected1) else {
                throw CheckError("the out sticky's paper is at \(paper1), not under the pointer at \(expected1) (screen scale \(screen.backingScaleFactor))")
            }
            guard !panel1.canBecomeKey, !panel1.canBecomeMain else { throw CheckError("the out sticky's panel can become key") }
            // Non-activating: a press on it never makes Ztickies the active app.
            guard panel1.styleMask.contains(.nonactivatingPanel) else {
                throw CheckError("the out sticky's panel is not a non-activating panel (style mask \(panel1.styleMask.rawValue))")
            }
            // AppKit's own open and close animation runs on a thread of its own that never ends while the display
            // sleeps; enough of them left the speech model with no thread (Nov 18).
            guard panel1.animationBehavior == .none else {
                throw CheckError("the out sticky's panel plays AppKit's window animation (\(panel1.animationBehavior.rawValue)), not none")
            }
            try sameFront(first, "the out sticky")
            try await topAtRest("the first out sticky's drop left it")
            report("PASS with the board closed, a dictation makes one out sticky under the pointer (paper \(paper1)); the top buds as its drop leaves and is back at rest after; its panel is non-activating and cannot become key while passive; the key window, the active app and the front app stay")

            // 2. Near the bottom.
            let low = CGPoint(x: centre.x, y: visible.minY + 100)
            out.checkPointer = low
            let two = try await outSave("the sticky near the bottom", fixture)
            out.checkPointer = centre
            let paper2 = try paper(two, "the sticky near the bottom")
            guard Self.near(paper2.minY, low.y + 12) else {
                throw CheckError("near the bottom the paper's bottom is at \(paper2.minY), not 12 pt above the pointer at \(low.y + 12)")
            }
            // The pointer comes onto it: the foot comes below the paper's bottom; the top edge and the drop stay.
            guard let drop2 = global(two, { $0.drop }) else { throw CheckError("the sticky near the bottom has no drop") }
            out.checkPointerOn(two)
            guard out.checkModel(two)?.pointedAt == true, let pointedPaper2 = global(two, { $0.paper }),
                  let pointedDrop2 = global(two, { $0.drop }), let putAway2 = global(two, { $0.putAway }),
                  let done2 = global(two, { $0.done }) else {
                throw CheckError("with the pointer on it, the sticky near the bottom shows no foot")
            }
            out.checkPointerOn(nil)
            guard pointedDrop2 == drop2, pointedPaper2.maxY == paper2.maxY else {
                throw CheckError("as the pointer came onto the sticky near the bottom its drop moved from \(drop2) to \(pointedDrop2), its top from \(paper2.maxY) to \(pointedPaper2.maxY)")
            }
            guard putAway2.maxY <= paper2.minY + 0.001, done2.maxY <= paper2.minY + 0.001,
                  pointedPaper2.minY >= visible.minY + metrics.margin - 0.001 else {
                throw CheckError("the foot of the sticky near the bottom is not below its paper (paper bottom \(paper2.minY), Put away top \(putAway2.maxY), Done top \(done2.maxY)) or not 16 pt above the visible bottom (\(pointedPaper2.minY))")
            }
            report("PASS 100 pt above the bottom, the paper sits above the pointer, its bottom 12 pt over the tip; with the pointer on it the foot comes below the paper, keeps the margin, and the drop and the top edge do not move")

            // 3. By itself.
            out.putAwayAll()
            try await setTimes(keep: 1, quiet: nil, "the short keep")
            var answers = coordinator.checkBeadAnswers
            let three = try await outSave("the short keep of an out sticky", fixture)
            var saved = now
            var made = out.flights.checkMade
            try await wait(3, "the out sticky to go up by itself") { self.phase(three) != .fresh }
            let byItself = now - saved
            let flightPanels = out.flights.checkPanels
            guard !flightPanels.isEmpty, flightPanels.allSatisfy({ $0.animationBehavior == .none }) else {
                throw CheckError("the flight up has \(flightPanels.count) panels, or one plays AppKit's window animation")
            }
            guard phase(three) == .goingUp || phase(three) == nil, byItself >= 0.9 else {
                throw CheckError("a 1 s keep sent the out sticky to \(String(describing: phase(three))) after \(format(byItself)) s")
            }
            try await waitGone(three, 3, "the panel of the out sticky that went up by itself to go")
            guard out.flights.checkMade == made + 1 else {
                throw CheckError("the out sticky went up with \(out.flights.checkMade - made) flights, not 1")
            }
            guard coordinator.checkBeadAnswers == answers + 1 else {
                throw CheckError("the bead answered \(coordinator.checkBeadAnswers - answers) times, not once, for an out sticky going up")
            }
            try await topAtRest("a sticky went up by itself")
            report("PASS a fresh out sticky goes up by itself after the keep (\(format(byItself)) s for 1 s): one flight, the bead answers once and is back at rest, its panel is gone")

            // 4. The pointer holds it.
            let four = try await outSave("the pointer hold of an out sticky", fixture)
            out.checkPointerOn(four)
            try await settle(2)
            guard phase(four) == .fresh else {
                throw CheckError("with the pointer on it, the out sticky went to \(String(describing: phase(four)))")
            }
            out.checkPointerOn(nil)
            let left = now
            try await wait(3, "the out sticky to go up after the pointer left") { self.phase(four) != .fresh }
            let afterLeaving = now - left
            guard afterLeaving >= Motion.dictationKeepGrace - 0.1 else {
                throw CheckError("the out sticky went up \(format(afterLeaving)) s after the pointer left, before the grace")
            }
            report("PASS a pointer on a fresh out sticky holds it (2 s past a 1 s keep); it goes up \(format(afterLeaving)) s after the pointer leaves")

            // 5. Back to work.
            try await waitGone(four, 3, "the held out sticky to go")
            try await topAtRest("the held sticky went up")
            try await setTimes(keep: nil, quiet: 0.5, "back to work")
            let five = try await outSave("back to work", fixture)
            saved = now
            try await until(saved + 0.2)
            outInput += 1
            out.checkInputCount = outInput
            try await until(saved + 0.7)
            outInput += 1
            out.checkInputCount = outInput
            try await until(saved + 1.0)
            guard phase(five) == .fresh else {
                throw CheckError("input inside the quiet time sent the out sticky to \(String(describing: phase(five))) by 1.0 s")
            }
            try await wait(3, "the out sticky to go up after input elsewhere") { self.phase(five) != .fresh }
            let backToWork = now - saved
            guard backToWork >= 1.6, backToWork <= 2.2 else {
                throw CheckError("after input elsewhere at 0.7 s the out sticky went up \(format(backToWork)) s after the save, not between 1.6 and 2.2 s")
            }
            try await waitGone(five, 3, "the out sticky sent up by input elsewhere to go")
            try await topAtRest("back to work")
            try await setTimes(keep: nil, quiet: nil, "a press")
            report("PASS input inside the quiet time leaves a fresh out sticky; input after it sends it up \(format(backToWork)) s after the save")

            // 6. A press keeps it.
            let six = try await outSave("a press on an out sticky", fixture)
            guard let panel6 = out.checkPanel(six) else { throw CheckError("the pressed out sticky has no panel") }
            out.checkPointerMoved(Self.centre(try paper(six, "hover before pressing the margin")))
            let pressAt = try margin(six, "a press")
            let beforePress = front()
            // The pointer monitor reports the pointer on the paper, so its panel takes the click.
            out.checkPointerMoved(pressAt)
            try send(.leftMouseDown, at: pressAt, to: panel6, "a press")
            try send(.leftMouseUp, at: pressAt, to: panel6, "a press")
            guard phase(six) == .staying else {
                throw CheckError("a made-up press left the out sticky \(String(describing: phase(six))), not staying")
            }
            out.checkPointerOn(nil)
            try await settle(Motion.dictationKeep + 1)
            guard phase(six) == .staying else {
                throw CheckError("a staying out sticky went to \(String(describing: phase(six))) after the keep")
            }
            guard out.checkTimerCount == 0 else {
                throw CheckError("a staying out sticky at rest runs \(out.checkTimerCount) timers, not none")
            }
            try sameFront(beforePress, "a press on an out sticky")
            report("PASS a press through the application keeps the out sticky: still there \(format(Motion.dictationKeep + 1)) s later, no timer running; the key window, the active app and the front app stay (a real press over another app is the owner's hand test: NSApp.sendEvent skips the window server)")

            // 7. Click-through.
            let paper7 = try paper(six, "click-through")
            out.checkPointerMoved(Self.centre(paper7))
            guard !panel6.ignoresMouseEvents else { throw CheckError("with the pointer on its paper, the out sticky lets clicks through") }
            out.checkPointerMoved(CGPoint(x: paper7.minX - 20, y: paper7.midY))
            guard panel6.ignoresMouseEvents else { throw CheckError("20 pt beside its paper, the out sticky takes clicks") }
            out.checkPointerOn(nil)
            report("PASS the out sticky takes clicks with the pointer on its paper and lets them through 20 pt beside it")

            // 8. The board and the peek.
            let frame8 = panel6.frame
            let eight = try await outSave("a fresh out sticky beside a staying one", fixture)
            guard phase(six) == .staying, phase(eight) == .fresh else {
                throw CheckError("a new dictation left the staying sticky \(String(describing: phase(six))) and the new one \(String(describing: phase(eight)))")
            }
            coordinator.toggleSpread()
            try await wait(5, "the board to open over the out stickies") { self.coordinator.phase == .spread }
            try await wait(2, "the fresh out sticky to go up when the board opened") { self.phase(eight) != .fresh }
            guard phase(six) == .staying else { throw CheckError("the board opening moved a staying out sticky") }
            coordinator.toggleSpread()
            try await wait(5, "the board to go over the staying out sticky") { self.coordinator.phase == .idle }
            try await waitGone(eight, 3, "the fresh out sticky sent up by the board to go")
            guard phase(six) == .staying, panel6.frame == frame8, panel6.isVisible else {
                throw CheckError("after the board closed the staying out sticky is \(String(describing: phase(six))) at \(panel6.frame), not staying at \(frame8)")
            }
            let peekOne = try await outSave("a fresh out sticky under the peek", fixture)
            coordinator.checkHover(hint: false)
            try await wait(2, "the fresh out sticky to go up when the peek opened") { self.phase(peekOne) != .fresh }
            coordinator.close()
            try await wait(5, "the peek to go") { self.coordinator.phase == .idle }
            try await waitGone(peekOne, 3, "the fresh out sticky sent up by the peek to go")
            guard phase(six) == .staying else { throw CheckError("the peek opening moved a staying out sticky") }
            report("PASS the board and the peek send a fresh out sticky up; a staying one stays where it was")

            // 9. Drag.
            let origin9 = panel6.frame.origin
            let grab9 = try margin(six, "the drag")
            out.checkPress(six, at: grab9)
            for step in 1...5 {
                let share = CGFloat(step) / 5
                out.checkDrag(six, to: CGPoint(x: grab9.x + 200 * share, y: grab9.y - 150 * share))
                guard case .carried(ready: false) = phase(six) else {
                    throw CheckError("during the drag the out sticky is \(String(describing: phase(six))), not carried")
                }
            }
            try leansToward(six, "during the drag")
            out.checkRelease(six)
            guard phase(six) == .staying else { throw CheckError("after the drag the out sticky is \(String(describing: phase(six))), not staying") }
            try leanIsZero("after the drag was put down outside the away zone")
            try await settle(Motion.seconds(Motion.values.settle.response) + 0.2)
            let moved = CGPoint(x: panel6.frame.minX - origin9.x, y: panel6.frame.minY - origin9.y)
            guard Self.near(moved.x, 200), Self.near(moved.y, -150) else {
                throw CheckError("a drag by (+200, -150) moved the out sticky by \(moved)")
            }
            // The slide back is a window-frame animation, and the window server does not run one while the
            // display sleeps (seen on a locked screen, Nov 18: the frame had not moved 10 s later). Then the
            // put-down goes the Reduce Motion way, which jumps to the same place.
            let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
            if asleep { MotionTuning.shared.reduceMotionOverride = true }
            let grabEdge = try margin(six, "the drag past the edge")
            out.checkPress(six, at: grabEdge)
            let dx = visible.maxX - 4 - grabEdge.x
            for step in 1...5 {
                out.checkDrag(six, to: CGPoint(x: grabEdge.x + dx * CGFloat(step) / 5, y: grabEdge.y))
            }
            // At the right edge, right of the top: the top leans right (Reduce Motion: never).
            if asleep { try leanIsZero("carried under Reduce Motion") } else { try leansToward(six, "carried to the right edge", side: 1) }
            out.checkRelease(six)
            MotionTuning.shared.reduceMotionOverride = false
            try leanIsZero("after the drag to the right edge was put down")
            do {
                try await wait(2, "the out sticky put down past the right edge to slide back inside") {
                    (try? self.paper(six, "")).map { Self.near($0.maxX, visible.maxX - 16) } ?? false
                }
            } catch {
                throw CheckError("\(error.localizedDescription): its paper's right edge is at \(String(describing: try? paper(six, "").maxX)), not \(visible.maxX - 16); it is \(String(describing: phase(six)))")
            }
            try await topAtRest("the drags were put down")
            report("PASS a drag carries the out sticky by exactly (+200, -150) and leaves it staying; put down past the right edge, it \(asleep ? "jumps (the display sleeps, so the Reduce Motion way)" : "slides") back to 16 pt inside")

            // 10. Carry to the top-centre.
            guard let note10 = sticky(six)?.note else { throw CheckError("the carried out sticky has no note") }
            let grabTop = try margin(six, "the carry to the top")
            let top = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - topInset - 40)
            out.checkPress(six, at: grabTop)
            // First to the left of the top, where the top leans left; then to the top-centre.
            let leftOfTop = CGPoint(x: visible.minX + 120, y: grabTop.y)
            for step in 1...5 {
                let share = CGFloat(step) / 5
                out.checkDrag(six, to: CGPoint(x: grabTop.x + (leftOfTop.x - grabTop.x) * share, y: grabTop.y))
            }
            try leansToward(six, "carried left of the top", side: -1)
            for step in 1...5 {
                let share = CGFloat(step) / 5
                out.checkDrag(six, to: CGPoint(x: leftOfTop.x + (top.x - leftOfTop.x) * share, y: leftOfTop.y + (top.y - leftOfTop.y) * share))
            }
            guard phase(six) == .carried(ready: true) else {
                throw CheckError("carried to the top-centre the out sticky is \(String(describing: phase(six))), not ready to go up")
            }
            guard coordinator.checkCarrySign(onScreen: screenID) == .open else {
                throw CheckError("carried to the top-centre the bead shows \(String(describing: coordinator.checkCarrySign(onScreen: screenID))), not open")
            }
            out.checkRelease(six)
            guard phase(six) == .goingUp else {
                throw CheckError("put down at the top-centre the out sticky is \(String(describing: phase(six))), not going up")
            }
            try await waitGone(six, 3, "the out sticky put down at the top-centre to go")
            guard store.notes[note10] != nil else { throw CheckError("putting an out sticky away removed its note") }
            try await wait(1, "the bead to rest after the carried sticky landed") {
                self.coordinator.checkCarrySign(onScreen: screenID) == .rest
            }
            try leanIsZero("after the carried sticky landed")
            try await topAtRest("the carried sticky landed")
            report("PASS carried to the top-centre the out sticky is ready and the bead opens; put down, it goes up, its note stays, the bead rests; carried left and right of the top it leans that way, and it is straight after each put-down and landing")

            // 10b. Let go at the top-centre, and the peek begins to gather during the flight (the pointer rests in
            // the hover zone at mouse-up): the landing's rest sign still ends the carry, so the next dictation buds.
            let gathered = try await outSave("a gather during the flight up", fixture)
            try keepOut(gathered, "a gather during the flight up")
            let grabGather = try margin(gathered, "a gather during the flight up")
            out.checkPress(gathered, at: grabGather)
            for step in 1...5 {
                let share = CGFloat(step) / 5
                out.checkDrag(gathered, to: CGPoint(x: grabGather.x + (top.x - grabGather.x) * share, y: grabGather.y + (top.y - grabGather.y) * share))
            }
            guard phase(gathered) == .carried(ready: true), coordinator.checkCarrySign(onScreen: screenID) == .open else {
                throw CheckError("carried to the top-centre for the gather step the sticky is \(String(describing: phase(gathered))) and the bead \(String(describing: coordinator.checkCarrySign(onScreen: screenID)))")
            }
            out.checkRelease(gathered)
            guard phase(gathered) == .goingUp else {
                throw CheckError("let go at the top-centre for the gather step the sticky is \(String(describing: phase(gathered))), not going up")
            }
            coordinator.checkHover(hint: false)
            guard water.stage != .rest, sticky(gathered) != nil else {
                throw CheckError("the peek did not begin while the sticky let go at the top-centre was still flying (peek \(water.stage))")
            }
            try await waitGone(gathered, 3, "the sticky let go during a gather to land")
            guard coordinator.checkCarrySign(onScreen: screenID) == .rest else {
                throw CheckError("after a landing during a gather the top's last carry sign is \(String(describing: coordinator.checkCarrySign(onScreen: screenID))), not rest")
            }
            coordinator.close()
            try await wait(5, "the peek opened during the flight to go") { self.coordinator.phase == .idle }
            try await wait(3, "the top to be still at rest after the peek went") { water.stage == .rest && !water.isAnimating }
            try await topAtRest("the peek opened during a flight went")
            coordinator.showDictationStart(on: screen)
            guard water.liquid == Theme.dropBud else {
                throw CheckError("after a landing during a gather a dictation's start shows \(water.liquid) at the top, not the bud")
            }
            try await topAtRest("the bud after a landing during a gather")
            report("PASS let go at the top-centre while the peek begins to gather, the sticky lands, the top's carry sign is rest, its water at rest, and the next dictation's start buds")

            // 10c. A fresh sticky goes up while another is carried: after its landing the top shows the carry
            // shape again, not the rest bar.
            // The carried one is born 300 pt right of the middle: two stickies born at one place lie over each
            // other, and a press there lands on the newer one.
            out.checkPointer = CGPoint(x: centre.x + 300, y: centre.y)
            let carried = try await outSave("the carried sticky while another goes up", fixture)
            out.checkPointer = centre
            try keepOut(carried, "the carried sticky while another goes up")
            let goer = try await outSave("a fresh sticky going up during a carry", fixture)
            let grabCarried = try margin(carried, "the carried sticky while another goes up")
            out.checkPress(carried, at: grabCarried)
            for step in 1...5 {
                out.checkDrag(carried, to: CGPoint(x: grabCarried.x + 30 * CGFloat(step), y: grabCarried.y - 20 * CGFloat(step)))
            }
            guard case .carried(ready: false) = phase(carried), coordinator.checkCarrySign(onScreen: screenID) == .swollen,
                  water.liquid == Theme.dropCarry else {
                throw CheckError("carried away from the top the sticky is \(String(describing: phase(carried))), the sign \(String(describing: coordinator.checkCarrySign(onScreen: screenID))), the water \(water.liquid)")
            }
            guard let goerActions = out.checkActions(goer) else { throw CheckError("the fresh sticky going up has no actions") }
            goerActions.putAway()
            guard phase(goer) == .goingUp else { throw CheckError("Put away left the fresh sticky \(String(describing: phase(goer)))") }
            try await waitGone(goer, 3, "the fresh sticky that went up during a carry to land")
            do {
                try await wait(2, "the top to show the carry shape again after the landing") { water.liquid == Theme.dropCarry }
            } catch {
                throw CheckError("\(error.localizedDescription): it shows \(water.liquid), leaning \(water.lean)")
            }
            out.checkRelease(carried)
            guard phase(carried) == .staying else { throw CheckError("put down after the carry the sticky is \(String(describing: phase(carried)))") }
            try await topAtRest("the carry during another sticky's flight was put down")
            out.checkActions(carried)?.putAway()
            try await waitGone(carried, 3, "the sticky carried during another's flight to go")
            try await topAtRest("the sticky carried during another's flight went up")
            report("PASS a fresh sticky going up while another is carried: after its landing the top shows the carry shape again; put down, the top rests")

            // 11. The drop, the foot, Done. This sticky is born 300 pt left of the middle, so as it goes up by
            // itself the top opens leaning left, by the rule's value (round 4), and is straight once it has landed.
            out.checkPointer = CGPoint(x: centre.x - 300, y: centre.y)
            let nine = try await outSave("a press on the drop", fixture)
            out.checkPointer = centre
            guard let drop = global(nine, { $0.drop }) else { throw CheckError("the fresh out sticky has no drop") }
            guard let lean9 = out.checkTopLean(nine, on: screen), lean9 < 0 else {
                throw CheckError("left of the top the rule gives the top a lean of \(String(describing: out.checkTopLean(nine, on: screen))), not one to the left")
            }
            out.checkPress(nine, at: Self.centre(drop))
            guard phase(nine) == .goingUp else { throw CheckError("a press on the drop left the out sticky \(String(describing: phase(nine)))") }
            let flightLean = coordinator.checkTopLean(onScreen: screenID) ?? 0
            let motionOn = !Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            guard motionOn ? abs(flightLean - lean9) < 1e-9 : flightLean == 0 else {
                throw CheckError("as the sticky left of the top goes up the top leans \(flightLean), not \(motionOn ? lean9 : 0)")
            }
            try await waitGone(nine, 3, "the out sticky sent up from its drop to go")
            try leanIsZero("after the sticky that went up from left of the top landed")
            let ten = try await outSave("a press on Put away", fixture)
            try keepOut(ten, "a press on Put away")
            out.checkPointerOn(ten)
            guard let model10 = out.checkModel(ten), model10.pointedAt, let putAway = global(ten, { $0.putAway }),
                  putAway.height > 0 else { throw CheckError("with the pointer on it, the out sticky shows no foot") }
            out.checkPress(ten, at: Self.centre(putAway))
            guard phase(ten) == .goingUp else { throw CheckError("a press on Put away left the out sticky \(String(describing: phase(ten)))") }
            out.checkPointerOn(nil)
            try await waitGone(ten, 3, "the out sticky put away from its foot to go")
            let eleven = try await outSave("the Mark Done action", fixture)
            try keepOut(eleven, "the Mark Done action")
            guard let note11 = sticky(eleven)?.note else { throw CheckError("the out sticky to mark Done has no note") }
            out.checkPointerOn(eleven)
            guard let markDone = out.checkActions(eleven)?.markDone else { throw CheckError("the out sticky has no Mark Done action") }
            markDone()
            guard phase(eleven) == .done, store.notes[note11]?.details.doneAt != nil else {
                throw CheckError("a press on Done left the out sticky \(String(describing: phase(eleven))) and its note not in Done")
            }
            guard let toast = global(eleven, { $0.toast }), toast.width > 0, out.checkPanel(eleven)?.isVisible == true else {
                throw CheckError("after Done no \"Done · Undo\" shows")
            }
            out.checkPress(eleven, at: Self.centre(toast))
            guard sticky(eleven) == nil, store.notes[note11]?.details.doneAt == nil else {
                throw CheckError("Undo did not restore the sticky to the board")
            }
            out.checkToast = 0.5
            defer { out.checkToast = nil }
            let timed = try await outSave("a timed Done toast", fixture)
            try keepOut(timed, "a timed Done toast")
            out.checkActions(timed)?.markDone()
            let completed = now
            guard phase(timed) == .done else { throw CheckError("Mark Done did not show the timed toast") }
            try await waitGone(timed, 2, "Done toast to end after 0.5 s")
            let toastTook = now - completed
            guard toastTook >= 0.4 else { throw CheckError("completed out sticky went after \(format(toastTook)) s, before its 0.5 s toast") }
            out.checkToast = nil
            out.checkPointerOn(nil)
            try await topAtRest("the drop, the foot and Done")
            report("PASS a press on the drop sends a fresh out sticky up, the top leaning toward it by the rule's value and straight once it has landed; Put away sends a staying one up; Done puts its note in Done with Undo, which brings it back; the toast ends after its time (\(format(toastTook)) s for 0.5 s)")

            // 12. Two out, then the menu.
            try await floatingPair(fixture, on: screen)
            try await topAtRest("Put Away Stickies")

            // 13. The note changes in the board.
            let fourteen = try await outSave("a note changed in the board", fixture)
            try keepOut(fourteen, "a note changed in the board")
            guard let note14 = sticky(fourteen)?.note, let current = store.notes[note14],
                  let model14 = out.checkModel(fourteen) else { throw CheckError("the out sticky's note is not in the store") }
            let newWords = "New words from the board"
            try store.save(Note(id: note14, rtfData: RTFCodec.encode(NSAttributedString(string: newWords)), details: current.details))
            try await wait(2, "the out sticky to show its note's new words") { model14.text == newWords }
            answers = coordinator.checkBeadAnswers
            coordinator.toggleSpread()
            try await wait(5, "the board to open with a staying out sticky") { self.coordinator.phase == .spread }
            guard phase(fourteen) == .staying else { throw CheckError("the board opening moved a staying out sticky") }
            coordinator.checkPerform(.markDone, on: note14.uuidString)
            try await wait(3, "the out sticky to go once its note was marked Done on the board") {
                self.sticky(fourteen) == nil && self.out.checkPanel(fourteen) == nil
            }
            coordinator.toggleSpread()
            try await wait(5, "the board to go after the note was marked Done") { self.coordinator.phase == .idle }
            guard sticky(fourteen) == nil, coordinator.checkBeadAnswers == answers else {
                throw CheckError("after its note was marked Done on the board, the out sticky went up to the bead")
            }
            report("PASS an out sticky shows its note's new words; marked Done on the board, it goes at once and the bead does not answer")

            // 14. Sleep.
            let fifteen = try await outSave("the staying sticky at sleep", fixture)
            try keepOut(fifteen, "the staying sticky at sleep")
            let sixteen = try await outSave("the fresh sticky at sleep", fixture)
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
            guard phase(sixteen) == .goingUp, phase(fifteen) == .staying else {
                throw CheckError("at sleep the fresh out sticky is \(String(describing: phase(sixteen))) and the staying one \(String(describing: phase(fifteen)))")
            }
            try await waitGone(sixteen, 3, "the fresh out sticky sent up at sleep to go")
            try await topAtRest("the sleep")
            report("PASS at sleep a fresh out sticky goes up and a staying one stays")

            // 15. A screen goes.
            let seventeen = try await outSave("a fresh sticky on a screen that goes", fixture)
            made = out.flights.checkMade
            answers = coordinator.checkBeadAnswers
            out.checkScreensChanged(present: [])
            guard out.checkStickies.isEmpty, out.checkPanel(fifteen) == nil, out.checkPanel(seventeen) == nil else {
                throw CheckError("with its screen gone, \(out.checkStickies.count) out stickies are left")
            }
            guard out.flights.checkMade == made, coordinator.checkBeadAnswers == answers else {
                throw CheckError("stickies whose screen went flew up to the bead")
            }
            report("PASS when their screen goes, a staying and a fresh out sticky are gone at once, with no flight")

            // 16. Reduce Motion.
            try await setTimes(keep: 1, quiet: nil, "Reduce Motion")
            MotionTuning.shared.reduceMotionOverride = true
            made = out.flights.checkMade
            answers = coordinator.checkBeadAnswers
            let reduced = try await outSave("an out sticky under Reduce Motion", fixture)
            try await wait(3, "the out sticky under Reduce Motion to go up by itself") { self.phase(reduced) != .fresh }
            try leanIsZero("an out sticky going up under Reduce Motion")
            try await waitGone(reduced, 2, "the out sticky under Reduce Motion to fade")
            try await topAtRest("an out sticky went up under Reduce Motion")
            MotionTuning.shared.reduceMotionOverride = false
            guard out.flights.checkMade == made else {
                throw CheckError("under Reduce Motion an out sticky made \(out.flights.checkMade - made) flights, not none")
            }
            guard coordinator.checkBeadAnswers == answers + 1 else {
                throw CheckError("under Reduce Motion the bead answered \(coordinator.checkBeadAnswers - answers) times, not once")
            }
            try await setTimes(keep: nil, quiet: nil, "VoiceOver's actions")
            report("PASS under Reduce Motion an out sticky comes and goes with no flight; the bead still answers once")

            // 17. VoiceOver's actions. While a menu session dictates, the sticky reads what the top's drop read and
            // offers only Cancel; Cancel, early, before the drop has landed, ends the drop's flight down too.
            do {
                let source = AudioFileSource(url: fixture, silenceAfter: 2)
                dictation.checkMakeSource = { source }
                let notesBefore = Set(store.notes.keys)
                dictation.menuAction()
                guard case .out(let listening17) = dictation.target, let model = out.checkModel(listening17),
                      let actions = out.checkActions(listening17) else {
                    throw CheckError("a menu dictation with the board closed made no out sticky")
                }
                guard model.voiceOverLabel == ListeningView.label(.listening, words: false) else {
                    throw CheckError("while dictating VoiceOver reads the out sticky as \"\(model.voiceOverLabel)\", not \"\(ListeningView.label(.listening, words: false))\"")
                }
                guard model.voiceOverActions == [.cancel] else {
                    throw CheckError("while a menu session dictates the out sticky offers \(model.voiceOverActions), not Cancel only")
                }
                guard !out.flights.checkPanels.isEmpty, !model.dropLanded else {
                    throw CheckError("the drop of the menu session had landed before the early Cancel: the step proves nothing")
                }
                actions.cancel()
                guard out.flights.checkPanels.isEmpty else {
                    throw CheckError("after an early Cancel \(out.flights.checkPanels.count) flight panels are still flying")
                }
                try await wait(5, "the session cancelled by VoiceOver to end") { !self.dictation.isDictating }
                try await waitGone(listening17, 2, "the out sticky cancelled by VoiceOver to go")
                try await settle(0.5)
                guard Set(store.notes.keys) == notesBefore else { throw CheckError("VoiceOver's Cancel saved a sticky") }
                try await topAtRest("VoiceOver's Cancel")
            }
            let spoken = try await outSave("VoiceOver's actions", fixture)
            guard let model17 = out.checkModel(spoken),
                  let actions = out.checkActions(spoken) else {
                throw CheckError("the out sticky gives VoiceOver no actions")
            }
            guard model17.voiceOverActions == [.putAway, .keep, .edit, .dictateMore, .markDone] else {
                throw CheckError("a fresh out sticky offers VoiceOver \(model17.voiceOverActions), expected Put away, Keep on screen, Edit text, Dictate more, Mark Done")
            }
            let firstLine = model17.text.prefix { !$0.isNewline }
            guard model17.accessibilityLabel == "Butter sticky, on screen. \(firstLine)" else {
                throw CheckError("VoiceOver reads the out sticky as \"\(model17.accessibilityLabel)\"")
            }
            actions.keep()
            guard phase(spoken) == .staying else { throw CheckError("VoiceOver's Keep on screen left the sticky \(String(describing: phase(spoken)))") }
            guard model17.voiceOverActions == [.putAway, .edit, .dictateMore, .markDone] else {
                throw CheckError("a staying out sticky offers VoiceOver \(model17.voiceOverActions), expected Put away, Edit text, Dictate more, Mark Done")
            }
            actions.putAway()
            guard phase(spoken) == .goingUp else { throw CheckError("VoiceOver's Put away left the sticky \(String(describing: phase(spoken)))") }
            try await waitGone(spoken, 3, "the sticky put away by VoiceOver to go")
            report("PASS while a menu session dictates, VoiceOver reads \"\(ListeningView.label(.listening, words: false))\" and offers only Cancel, which saves nothing and ends the drop's flight down at once; after the save it reads \"\(model17.accessibilityLabel)\", Keep on screen keeps the sticky and Put away sends it up, each offered only where it acts")

            // 17b. A save that fails (the check's made-up failure, in its own store): the paper keeps the words on
            // screen for the keep time, passive and out of the rules, then goes; sleep takes it at once.
            try await setTimes(keep: 1, quiet: nil, "a failed save")
            coordinator.checkSaveError = CheckError("a made-up failed save")
            defer { coordinator.checkSaveError = nil }
            let notesBeforeFailure = Set(store.notes.keys)
            let shownBefore = coordinator.checkSaveErrorsShown
            func failedSave(_ what: String) async throws -> OutStickyModel {
                let source = AudioFileSource(url: fixture)
                dictation.checkMakeSource = { source }
                dictation.menuAction()
                try await wait(10, "the fixture to be fed for \(what)") { source.isDone }
                dictation.menuAction()
                try await wait(5, "\(what) to end") { !self.dictation.isDictating }
                guard let model = out.checkLingering.last else {
                    throw CheckError("after \(what) no paper keeps the words on screen")
                }
                return model
            }
            let failedAt = now
            let lingering = try await failedSave("a failed save")
            guard Set(store.notes.keys) == notesBeforeFailure, coordinator.checkSaveErrorsShown == shownBefore + 1 else {
                throw CheckError("a failed save changed the notes or showed its error \(coordinator.checkSaveErrorsShown - shownBefore) times, not once")
            }
            guard out.checkStickies.isEmpty, !out.anyOut else {
                throw CheckError("after a failed save \(out.checkStickies.count) stickies are in the rules, not none")
            }
            try words(lingering.text, "the failed save's paper")
            guard let lingeringPanel = out.checkLingeringPanel(lingering), lingeringPanel.isVisible,
                  lingeringPanel.ignoresMouseEvents, !lingering.cancelling, lingering.voiceOverActions.isEmpty,
                  lingering.voiceOverLabel.contains(String(lingering.text.prefix { !$0.isNewline })) else {
                throw CheckError("the failed save's paper is not shown, passive and read with its words (actions \(lingering.voiceOverActions), label \"\(lingering.voiceOverLabel)\")")
            }
            guard let statusItem else { throw CheckError("the check has no menu bar menu") }
            guard !(statusItem.checkMenu().contains { $0.title == "Put Away Stickies" }) else {
                throw CheckError("with only a failed save's paper on screen the menu offers Put Away Stickies")
            }
            try await wait(3, "the failed save's paper to start going after the keep") { self.out.checkLingering.isEmpty }
            let lingered = now - failedAt
            guard lingered >= 0.9 else {
                throw CheckError("the failed save's paper went after \(format(lingered)) s, before its 1 s keep")
            }
            try await wait(1, "the failed save's panel to go after its retract") { !lingeringPanel.isVisible }
            _ = try await failedSave("a failed save at sleep")
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
            guard out.checkLingering.isEmpty else { throw CheckError("at sleep the failed save's paper stayed") }
            coordinator.checkSaveError = nil
            try await setTimes(keep: nil, quiet: nil, "the hint")
            report("PASS a failed save shows its error once and saves nothing; its paper keeps the words, passive and out of the rules, for the keep (\(format(lingered)) s for 1 s), then goes; at sleep it goes at once")

            // 18. The hint.
            Preferences.dictationHints = 0
            for count in 1...4 {
                let id = try await outSave("hint \(count)", fixture)
                guard out.checkModel(id)?.showsHint == (count <= Theme.outHintTimes) else {
                    throw CheckError("fresh out sticky \(count) \(count <= Theme.outHintTimes ? "has no" : "has the") hint")
                }
            }
            out.putAwayAll()
            try await wait(3, "every out sticky to be gone after the hints") { self.out.checkStickies.isEmpty }
            report("PASS the first \(Theme.outHintTimes) fresh out stickies show the hint; the next does not")

            // 19. Nothing stored.
            var settingsAfter = Self.settings()
            var settingsWere = settingsBefore
            settingsAfter["dictationHints"] = nil
            settingsWere["dictationHints"] = nil
            // Steps 8 and 10b open the peek once each, and the peek counts its openings for its own hint: those
            // counts are the peek's, not the out stickies'.
            let peeksBefore = Int(settingsWere["peekOpens"] ?? "0") ?? 0
            guard settingsAfter["peekOpens"] == "\(peeksBefore + peekOpenings)" else {
                throw CheckError("the peek's opening count went from \(settingsWere["peekOpens"] ?? "none") to \(settingsAfter["peekOpens"] ?? "none"), not up by the \(peekOpenings) openings of steps 8 and 10b")
            }
            settingsAfter["peekOpens"] = nil
            settingsWere["peekOpens"] = nil
            let changed = Set(settingsAfter.keys).union(settingsWere.keys).filter { settingsAfter[$0] != settingsWere[$0] }.sorted()
            guard changed.isEmpty else { throw CheckError("the out-sticky steps changed settings other than the hint count: \(changed)") }
            guard Set(outSaved).count == outSaved.count else { throw CheckError("two out saves made the same note") }
            var expectedFiles = Set<String>()
            for note in outSaved {
                expectedFiles.insert(relative(store.layout.rtf(note)))
                expectedFiles.insert(relative(store.layout.details(note)))
            }
            let newFiles = files().subtracting(filesBefore)
            guard newFiles == expectedFiles else {
                throw CheckError("the out-sticky steps left files \(newFiles.subtracting(expectedFiles).sorted()) and lack \(expectedFiles.subtracting(newFiles).sorted())")
            }
            report("PASS the out-sticky steps changed no key of the in-memory settings store (\(settingsWere.count) compared) but the hint count and the peek's openings, and the notes folder has one note for each of their \(outSaved.count) saves and nothing else new")

            // 20. The top's shapes: every path between them stays one clean cap.
            try DictationCheck.checkTopShapes()
            report("PASS each of the top's \(DictationCheck.topPaths.count) paths stays one round cap all the way: no waist, lump or second bulge (inward turn at most \(DictationCheck.capInwardTurn)°), and no point; the bud, carry, away and gulp shapes leaning ±\(Theme.dropLeanMax) (the whole sheared outline) stay within the same inward-turn limit")
            return "out stickies: 20 steps, \(outSaved.count) saves in \(format(now - start)) s"
        }

        /// Two kept stickies, the hold over the first, then the menu's Put Away Stickies.
        func floatingPair(_ fixture: URL, on screen: NSScreen) async throws {
            let visible = screen.visibleFrame
            let centre = Self.centre(screen.frame)
            out.checkPointer = CGPoint(x: visible.minX + visible.width * 0.25, y: visible.midY)
            let twelve = try await outSave("the first of two out stickies", fixture)
            try keepOut(twelve, "the first of two out stickies")
            out.checkPointer = CGPoint(x: visible.minX + visible.width * 0.75, y: visible.midY)
            // Over empty desktop the same Control hold still makes a new record.
            let source = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { source }
            _ = try await saving("the second sticky on empty desktop") {
                await tapThenHold()
                try await wait(10, "the empty-desktop fixture to finish") { source.isDone }
                letGo()
            }
            guard case .out(let thirteen) = dictation.target, let secondNote = sticky(thirteen)?.note,
                  let firstNote = sticky(twelve)?.note, firstNote != secondNote else {
                throw CheckError("the empty-desktop hold did not create its own floating sticky and note")
            }
            outSaved.append(secondNote)
            guard phase(twelve) == .staying, phase(thirteen) == .fresh else {
                throw CheckError("with two out, the first is \(String(describing: phase(twelve))) and the second \(String(describing: phase(thirteen)))")
            }
            try keepOut(thirteen, "the second of two out stickies")
            try await sayMore(twelve, beside: thirteen, fixture: fixture)
            let beforePutAway = try diskNotes()
            guard phase(twelve) == .staying, phase(thirteen) == .staying,
                  out.checkPanel(twelve)?.isVisible == true, out.checkPanel(thirteen)?.isVisible == true else {
                throw CheckError("before Put Away Stickies both saved papers must still be out: \(String(describing: phase(twelve))), \(String(describing: phase(thirteen)))")
            }
            out.checkPointer = centre
            guard let statusItem = self.statusItem else { throw CheckError("the check has no menu bar menu") }
            guard statusItem.checkMenu().contains(where: { $0.title == "Put Away Stickies" }),
                  statusItem.checkExpected().contains(where: { $0.title == "Put Away Stickies" }) else {
                throw CheckError("with two stickies out the menu has no Put Away Stickies: \(statusItem.checkMenu().map(\.title))")
            }
            // The menu line's own action method (its item is private to the menu).
            let putAwayAll = NSSelectorFromString("putAwayAllStickies")
            guard statusItem.responds(to: putAwayAll) else { throw CheckError("the menu has no Put Away Stickies action") }
            _ = statusItem.perform(putAwayAll)
            guard !statusItem.checkMenu().contains(where: { $0.title == "Put Away Stickies" }) else {
                throw CheckError("after Put Away Stickies the line is still in the menu")
            }
            try await waitGone(twelve, 3, "the first sticky put away from the menu to go")
            try await waitGone(thirteen, 3, "the second sticky put away from the menu to go")
            let afterPutAway = try diskNotes()
            guard let firstBytes = beforePutAway[firstNote]?.rtfData, let secondBytes = beforePutAway[secondNote]?.rtfData,
                  afterPutAway[firstNote]?.rtfData == firstBytes, afterPutAway[secondNote]?.rtfData == secondBytes,
                  Set(afterPutAway.keys) == Set(beforePutAway.keys) else {
                throw CheckError("putting away the floating pair changed the notes on disk")
            }
            report("PASS a hold on empty desktop makes its own sticky; Put Away Stickies closes both panels and a fresh disk read finds both notes intact")
        }

        /// Two real, passive windows awaiting user-interface input in this check's disposable notes store.
        func handsOnFixAWord(on screen: NSScreen) async throws {
            let originalIDs = Set(store.notes.keys)
            func keep(_ name: String, at fraction: CGFloat) throws -> (OutStickies.ID, UUID, NSPanel) {
                let frame = screen.visibleFrame
                let point = CGPoint(x: frame.minX + frame.width * fraction, y: frame.midY)
                let note = try store.create(text: name)
                let id = out.arrive(session: ListeningModel(), at: point)
                out.saved(id, note: note.id, text: name)
                guard let panel = out.checkPanel(id), let actions = out.checkActions(id) else {
                    throw CheckError("missing fixture panel for \(name)")
                }
                actions.keep()
                panel.title = name
                guard phase(id) == .staying, panel.isVisible, !panel.canBecomeKey else {
                    throw CheckError("the fixture could not keep \(name) passive and visible")
                }
                return (id, note.id, panel)
            }
            let (left, firstID, firstPanel) = try keep("First paper", at: 0.25)
            let (right, secondID, secondPanel) = try keep("Second paper", at: 0.75)
            // Keeping the second paper last brings it to the front. The normal global pointer tracker
            // stays enabled. The check observes edits and never manufactures a click or key.
            report("READY First paper window=\(firstPanel.windowNumber) Second paper window=\(secondPanel.windowNumber)")
            let readyAt = now
            var lastState: String?
            try await wait(240, "the two hands-on edits, Escape on the first paper, and Command-W on the second") {
                let active = self.out.activeEditingNote
                let state = active == firstID ? "first" : active == secondID ? "second" : "passive"
                if state != lastState {
                    report("STATE \(state) +\(Int((self.now - readyAt) * 1_000)) ms")
                    lastState = state
                }
                return self.phase(right) == nil && active == nil &&
                    self.store.notes[firstID]?.plainText == "First paper edited" &&
                    self.store.notes[secondID]?.plainText == "Second paper edited"
            }
            let saved = try diskNotes()
            guard phase(left) == .staying, firstPanel.isVisible, !secondPanel.isVisible,
                  Set(saved.keys) == originalIDs.union([firstID, secondID]),
                  saved[firstID]?.plainText == "First paper edited", saved[secondID]?.plainText == "Second paper edited" else {
                throw CheckError("the hands-on edit or put-away did not leave the expected two notes on disk")
            }
            report("PASS hands-on input edited both floating papers, put away only the second, and preserved both saved records")
        }

        /// This older check also runs immediately after the short floating-editor diagnostic.
        func checkPauses() async throws {
            try await sameKeyWindow("the pauses") {
                dictation.checkMakeSource = { AudioFileSource.silent() }
                // No step with the board open shows the slip, and the out-sticky steps put every sticky away:
                // nothing is on screen now.
                guard listening.stage == .hidden else {
                    throw CheckError("after the board and out-sticky steps the drop is \(listening.stage), not hidden")
                }
                guard !dictation.out.anyOut, dictation.out.checkStickies.isEmpty else {
                    throw CheckError("after the out-sticky steps \(dictation.out.checkStickies.count) out stickies are left, not none")
                }
                let pauses: [(String, (Bool?) -> Void)] = [
                    ("VoiceOver", { self.controlTap.checkVoiceOver = $0 }),
                    ("secure keyboard entry", { self.controlTap.checkSecureInput = $0 }),
                ]
                for (name, set) in pauses {
                    set(true)
                    await tapThenHold()
                    try await settle(0.3)
                    letGo()
                    set(false)
                    guard !dictation.isDictating, listening.stage == .hidden else {
                        throw CheckError("a hold started dictation with \(name) on")
                    }
                }
                let bare = DictationController(coordinator: nil, storeAvailable: false)
                bare.checkMicrophone = .granted
                var made = 0
                bare.checkMakeSource = { made += 1; return AudioFileSource.silent() }
                bare.menuAction()
                bare.hold(.holdBegan)
                try await settle(0.3)
                guard !bare.isDictating, made == 0, bare.listening.stage == .hidden else {
                    throw CheckError("with no notes folder, dictation opened its audio or started")
                }
                bare.hold(.holdEnded)
            }
            report("PASS paused while VoiceOver or secure keyboard entry is on; with no notes folder nothing opens; the key window stays")
        }

        /// A local delivery to the actual key window. Cross-app keyboard delivery is measured separately by the front witness.
        func floatingKey(_ text: String, code: UInt16, flags: NSEvent.ModifierFlags = [], to panel: NSWindow) throws {
            guard panel.isKeyWindow,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: now,
                                               windowNumber: panel.windowNumber, context: nil, characters: text,
                                               charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else {
                throw CheckError("the floating sticky could not receive a key")
            }
            NSApp.sendEvent(event)
        }

        /// The first press mounts the editor. Native selection drags are exercised in the hands-on check.
        func enterFloatingText(at point: CGPoint, in panel: NSWindow) throws {
            pointAtOut(point)
            try send(.leftMouseDown, at: point, to: panel, "click the preview text")
            try send(.leftMouseUp, at: point, to: panel, "release the preview text")
        }

        /// The guarded check's own words, through the floating panels, native editor, speech engine and store.
        func fixAWord(_ fixture: URL, on screen: NSScreen) async throws {
            let initialNotes = Set(try diskNotes().keys)
            let entryKey = NSApp.keyWindow
            let visible = screen.visibleFrame
            let previousPointer = out.checkPointer
            defer { out.checkPointer = previousPointer; dictation.checkPointer = nil }
            pointAtOut(CGPoint(x: visible.minX + visible.width * 0.75, y: visible.midY))
            let second = try await outSave("the second floating editor paper", fixture)
            try keepOut(second, "keep the second editor paper by its margin")
            pointAtOut(CGPoint(x: visible.minX + visible.width * 0.25, y: visible.midY))
            let first = try await outSave("the first floating editor paper", fixture)
            guard let firstID = sticky(first)?.note, let secondID = sticky(second)?.note,
                  let panel = out.checkPanel(first), let neighbour = out.checkPanel(second),
                  let firstNote = store.notes[firstID], let secondNote = store.notes[secondID] else {
                throw CheckError("the floating editor pair lacks its panels or records")
            }
            let width = Theme.outWidth - 2 * Theme.outPadding
            let letterWidth = ("M" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: Theme.outFont, weight: .semibold)]).width
            let title = String(repeating: "M", count: Int((width - 8) / letterWidth))
            let suffix = " meadow\n☐ paper\none\ntwo\nthree\nlast line"
            let original = title + " violet" + suffix
            out.checkModel(first)?.tilt = PaperTilt.maximumDegrees
            let rich = NSMutableAttributedString(string: original, attributes: [.font: NSFont.systemFont(ofSize: Theme.editorFont)])
            let selected = (original as NSString).range(of: "violet")
            rich.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: selected)
            try store.save(Note(id: firstID, rtfData: RTFCodec.encode(rich), details: firstNote.details))

            // An earlier build stored Cocoa's unnormalized default ink. Opening and closing without typing must leave those bytes alone.
            let legacy = NSAttributedString(string: "Easy to find", attributes: [.foregroundColor: Theme.editorInk(dark: true)])
            let legacyBytes = try legacy.data(from: NSRange(location: 0, length: legacy.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            try store.save(Note(id: secondID, rtfData: legacyBytes, details: secondNote.details))
            try await wait(3, "the wrapped words and the older note to appear") {
                self.out.checkModel(first)?.text == original && self.out.checkModel(second)?.text == legacy.string &&
                    (self.out.checkModel(first)?.paperHeight ?? 0) >= Theme.outLine * 7 + 2 * Theme.outPadding
            }

            func enter(_ id: OutStickies.ID, note: UUID, panel: NSWindow, line: Int = 0) async throws -> EditorTextView {
                // Land on a visible glyph after SwiftUI has turned and lifted the paper. Compute the
                // forward drawing transform here, independently of the production hit test's inverse.
                pointAtOut(Self.centre(try paper(id, "hover before the text click")))
                let rect = try paper(id, "the clicked text")
                let flat = CGPoint(x: rect.minX + Theme.outPadding + 1,
                                   y: rect.maxY - Theme.outPadding - (CGFloat(line) + 0.5) * Theme.outLine)
                let position = try drawnPoint(flat, on: id, "the clicked text")
                try enterFloatingText(at: position, in: panel)
                try await wait(3, "the clicked floating editor to receive the keyboard") {
                    self.out.activeEditingNote == note && panel.isKeyWindow &&
                        self.out.checkEditor.map { panel.firstResponder === $0 } == true
                }
                guard let editor = out.checkEditor else { throw CheckError("the clicked floating paper has no editor") }
                return editor
            }
            let lower = try await enter(first, note: firstID, panel: panel, line: 6)
            let lastLine = (original as NSString).range(of: "last line").location
            guard lower.selectedRange() == NSRange(location: lastLine, length: 0), phase(first) == .staying else {
                throw CheckError("the first click at the start of the tilted paper's last line selected \(lower.selectedRange()) instead of \(lastLine), or failed to keep it")
            }
            try floatingKey("\u{1b}", code: 53, to: panel)
            try await wait(3, "the tilted paper to leave editing") { self.out.activeEditingNote == nil }
            let editor = try await enter(first, note: firstID, panel: panel, line: 1)
            guard phase(first) == .staying, editor.selectedRange() == NSRange(location: selected.location, length: 0) else {
                throw CheckError("a click at the start of the wrapped line put the caret at \(editor.selectedRange()) instead of \(selected.location), or failed to keep the paper")
            }
            // Establish the editor's normal saved representation once, then compare the entire RTF after dictation Undo.
            try floatingKey("!", code: 18, to: panel)
            let typed = (original as NSString).replacingCharacters(in: NSRange(location: selected.location, length: 0), with: "!")
            try await wait(3, "the typed character in the correct place on disk") { (try? self.diskNotes()[firstID]?.plainText) == typed }
            try floatingKey("z", code: 6, flags: .command, to: panel)
            try await wait(3, "ordinary Cmd-Z to restore the original") { (try? self.diskNotes()[firstID]?.plainText) == original }
            guard let baseline = try diskNotes()[firstID]?.rtfData else { throw CheckError("the restored first note is missing") }
            report("PASS a click in the tilted bottom line keeps the fresh paper, a click in the wrapped second line places the caret at that word, and ordinary typing saves and undoes there")

            // The physical drag has its own hands-on fixture. Select through the native keyboard path
            // here so the unattended speech check never waits inside AppKit's mouse tracking loop.
            editor.setSelectedRange(NSRange(location: selected.location, length: 0))
            for _ in 0..<selected.length {
                try floatingKey("\u{f703}", code: 124, flags: .shift, to: panel)
            }
            guard editor.selectedRange() == selected else { throw CheckError("the floating editor did not select the six-letter word") }
            pointAtOut(Self.centre(try paper(second, "the pointer during floating caret dictation")))
            let voice = AudioFileSource(url: fixture, silenceAfter: 3)
            dictation.checkMakeSource = { voice }
            await tapThenHold()
            try await wait(5, "live words in the selection despite pointing at the other sticky") {
                editor.showsLiveWords && !(self.listening.confirmed + self.listening.provisional).isEmpty
            }
            guard dictation.target == .outCaret(note: firstID), try diskNotes()[firstID]?.rtfData == baseline else {
                throw CheckError("the floating caret missed its target or wrote provisional words")
            }
            try floatingKey("\u{1b}", code: 53, to: panel)
            try await wait(3, "the cancelled selection to return") { !self.dictation.isDictating && !editor.showsLiveWords }
            letGo()
            guard editor.selectedRange() == selected, editor.string == original, out.activeEditingNote == firstID,
                  try diskNotes()[firstID]?.rtfData == baseline else { throw CheckError("cancel lost the selected word, format, saved bytes or editor") }
            let source = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { source }
            await tapThenHold()
            try await wait(8, "the floating editor fixture to finish feeding") { source.isDone }
            letGo()
            try await wait(6, "the released floating edit to save") { !self.dictation.isDictating && !editor.showsLiveWords }
            let saved = try diskNotes()
            let prefix = title + " "
            guard let text = saved[firstID]?.plainText, text == editor.string, text.hasPrefix(prefix), text.hasSuffix(suffix),
                  saved[secondID]?.rtfData == legacyBytes, Set(saved.keys) == initialNotes.union([firstID, secondID]) else {
                throw CheckError("dictating over the floating selection changed the wrong region or record")
            }
            try words(String(text.dropFirst(prefix.count).dropLast(suffix.count)), "the floating selection replacement")
            try floatingKey("z", code: 6, flags: .command, to: panel)
            try await wait(3, "one Command-Z to restore exact rich text on disk") { (try? self.diskNotes()[firstID]?.rtfData) == baseline }
            let restored = try RTFCodec.decode(baseline)
            guard (restored.attribute(.underlineStyle, at: selected.location, effectiveRange: nil) as? NSNumber)?.intValue == NSUnderlineStyle.single.rawValue else {
                throw CheckError("the selected word lost its original underline")
            }
            report("PASS speech replaces the native keyboard selection in the active editor with the pointer over its neighbour, Escape cancels without writing, and a single Command-Z restores the saved rich text")

            // Switch windows before the ordinary edit's delayed save. No other window should be able to undo it.
            editor.setSelectedRange(NSRange(location: (original as NSString).length, length: 0))
            try floatingKey("x", code: 7, to: panel)
            let corrected = original + "x"
            let secondEditor = try await enter(second, note: secondID, panel: neighbour)
            guard !panel.isKeyWindow, secondEditor.string == legacy.string, secondEditor.undoManager?.canUndo == false,
                  try diskNotes()[firstID]?.plainText == corrected else { throw CheckError("switching papers lost the outgoing draft or shared its Undo stack") }
            try floatingKey("\u{1b}", code: 53, to: neighbour)
            try await wait(3, "Escape to return both papers to their passive state") {
                self.out.activeEditingNote == nil && !neighbour.isKeyWindow && !neighbour.canBecomeKey && !panel.canBecomeKey
            }
            guard try diskNotes()[secondID]?.rtfData == legacyBytes, neighbour.isVisible else {
                throw CheckError("escaping an untouched older note changed its bytes or put it away")
            }
            report("PASS switching directly between floating editors flushes the first and gives the second its own Undo; Escape leaves the older note visible with identical original bytes")

            // A passive window in another app does not take key. Only the existing mouse tracker reports this click.
            let outsidePoint = CGPoint(x: visible.minX + 16, y: visible.midY)
            let outsideEditor = try await enter(first, note: firstID, panel: panel)
            outsideEditor.setSelectedRange(NSRange(location: (original as NSString).length, length: 1))
            try floatingKey("j", code: 38, to: panel)
            guard outsideEditor.string == original + "j", panel.isKeyWindow,
                  let draft = out.checkEditorDocument, draft.holdsUnsavedText else {
                throw CheckError("the outside-click fixture has no dirty, key floating editor")
            }
            let expectedOutside = try RTFCodec.encode(outsideEditor.savedText)
            coordinator.checkMouseDown(at: outsidePoint, inOtherApp: true)
            let afterOutside = try diskNotes()
            guard out.activeEditingNote == nil, !panel.isKeyWindow, !panel.canBecomeKey, panel.isVisible,
                  afterOutside[firstID]?.rtfData == expectedOutside, afterOutside[secondID]?.rtfData == legacyBytes,
                  Set(afterOutside.keys) == initialNotes.union([firstID, secondID]) else {
                throw CheckError("a tracked click in a passive outside window failed to flush the edit and relinquish the keyboard")
            }
            report("PASS a mouse-down reported by the normal global tracker ends dirty floating editing even when the outside window does not take key; only the edited note changes on disk")

            // The board takes the keyboard in the same turn as release, before the engine can deliver final audio.
            // The edit still belongs to this paper. A new NoteStore must see its completed replacement.
            let outgoing = try await enter(first, note: firstID, panel: panel)
            outgoing.setSelectedRange(selected)
            pointAtOut(Self.centre(try paper(second, "the pointer while the focused paper resigns")))
            let finalAudio = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { finalAudio }
            await tapThenHold()
            try await wait(8, "audio through the resigning floating editor") { finalAudio.isDone }
            letGo()
            guard !coordinator.flushForTermination(), dictation.isDictating else {
                throw CheckError("quit was allowed before the floating speech had finished saving")
            }
            coordinator.toggleSpread()
            guard dictation.isDictating, !panel.isKeyWindow, coordinator.checkSpreadPanel?.isKeyWindow == true else {
                throw CheckError("the focus-loss check did not hand the keyboard to the board before final recognition")
            }
            try await wait(6, "the original floating note to receive the final audio after losing key") {
                !self.dictation.isDictating && self.out.activeEditingNote == nil
            }
            guard coordinator.flushForTermination() else { throw CheckError("quit remained blocked after floating speech had saved") }
            let transferred = try diskNotes()
            guard let afterRelease = transferred[firstID]?.plainText, afterRelease.hasPrefix(prefix), afterRelease.hasSuffix(suffix + "j"),
                  transferred[secondID]?.rtfData == legacyBytes, Set(transferred.keys) == initialNotes.union([firstID, secondID]) else {
                throw CheckError("the final words after losing key were lost or changed another note")
            }
            try words(String(afterRelease.dropFirst(prefix.count).dropLast(suffix.count + 1)), "the saved final words after losing key")
            coordinator.toggleSpread()
            try await wait(5, "the board to close after receiving the keyboard") { self.coordinator.phase == .idle }
            report("PASS the board takes the keyboard after release while the engine is finishing; final words still replace the selection in the original floating note on disk")

            let retryEditor = try await enter(first, note: firstID, panel: panel)
            guard let doc = out.checkEditorDocument else { throw CheckError("the active editor has no draft") }
            let normalEncode = doc.encode, normalError = doc.onError
            var reported = false
            doc.onError = { _ in reported = true }
            doc.encode = { _ in throw CheckError("disposable floating editor encode failure") }
            defer { doc.encode = normalEncode; doc.onError = normalError }
            retryEditor.setSelectedRange(NSRange(location: (afterRelease as NSString).length, length: 0))
            try floatingKey("y", code: 16, to: panel)
            try floatingKey("w", code: 13, flags: .command, to: panel)
            guard reported, doc.holdsUnsavedText, panel.isVisible, retryEditor.string == afterRelease + "y",
                  try diskNotes()[firstID]?.plainText == afterRelease else { throw CheckError("failed Command-W discarded or misreported the draft") }
            doc.encode = normalEncode
            try floatingKey("w", code: 13, flags: .command, to: panel)
            try await waitGone(first, 3, "Command-W to put away just the saved editor")
            let after = try diskNotes()
            guard after[firstID]?.plainText == afterRelease + "y", after[secondID]?.rtfData == legacyBytes,
                  Set(after.keys) == initialNotes.union([firstID, secondID]), neighbour.isVisible else {
                throw CheckError("retrying Command-W lost an edit, created a record or put the neighbour away")
            }
            coordinator.openSticky(firstID)
            try await wait(5, "the board to reopen the corrected floating note") {
                self.coordinator.checkSpreadModel?.focus?.document.id == firstID && self.coordinator.checkEditor?.string == afterRelease + "y"
            }
            coordinator.checkEscape()
            try await wait(5, "the board editor to close") { self.coordinator.phase == .spread }
            coordinator.toggleSpread()
            try await wait(5, "the board to close after the editor check") { self.coordinator.phase == .idle }
            report("PASS a failed Command-W retains the unsaved draft; retry saves and puts away only that sticky, and its corrected words reopen on the board")

            let sleeping = try await enter(second, note: secondID, panel: neighbour)
            sleeping.setSelectedRange((legacy.string as NSString).range(of: "to"))
            let interrupted = AudioFileSource(url: fixture, silenceAfter: 6)
            dictation.checkMakeSource = { interrupted }
            await tapThenHold()
            try await wait(6, "unconfirmed words showing in the floating editor before sleep") {
                sleeping.showsLiveWords && !self.listening.provisional.isEmpty
            }
            let shown = sleeping.string
            guard listening.confirmed.isEmpty, shown != legacy.string, try diskNotes()[secondID]?.rtfData == legacyBytes else {
                throw CheckError("the sleep fixture did not interrupt an unwritten provisional floating edit")
            }
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
            letGo()
            try await wait(3, "the interrupted words to reach their original note") { !self.dictation.isDictating }
            let slept = try diskNotes()
            guard slept[secondID]?.plainText == shown, slept[firstID]?.rtfData == after[firstID]?.rtfData,
                  Set(slept.keys) == Set(after.keys) else { throw CheckError("sleep lost the words shown in the editor or wrote to another record") }
            report("PASS sleep preserves provisional words in the floating selection; quit is refused until final recognition has saved its edit")
            let finalEditor = try await enter(second, note: secondID, panel: neighbour)
            finalEditor.setSelectedRange(NSRange(location: (shown as NSString).length, length: 0))
            let finalOutside = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { finalOutside }
            await tapThenHold()
            try await wait(8, "the tail fixture to finish feeding before the outside click") { finalOutside.isDone }
            letGo()
            coordinator.checkMouseDown(at: outsidePoint, inOtherApp: true)
            guard dictation.isDictating, !neighbour.isKeyWindow, out.activeEditingNote == nil else {
                throw CheckError("the released floating editor kept the keyboard or dropped final recognition on an outside click")
            }
            try await wait(6, "speech released before the outside click to finish saving") { !self.dictation.isDictating }
            let tail = try diskNotes()
            guard let finished = tail[secondID]?.plainText, finished.hasPrefix(shown),
                  tail[firstID]?.rtfData == slept[firstID]?.rtfData, Set(tail.keys) == Set(slept.keys) else {
                throw CheckError("an outside click after release lost the final addition or changed its neighbour")
            }
            try words(String(finished.dropFirst(shown.count)), "the sentence saved after an outside click")
            report("PASS an outside click immediately gives the keyboard back during final recognition; the completed sentence still saves to its original floating editor")
            out.putAwayAll()
            try await waitGone(second, 3, "the remaining disposable editor paper to go")
            // Removal from the controller and resignation at the window server can finish on different turns.
            // The next case measures whether disabled holds preserve the actual key window across three 0.3s waits.
            var stableSince: TimeInterval?
            var last: String?
            try await wait(3, "both editor panels and the board to close and the starting key window to stay restored") {
                let key = NSApp.keyWindow
                let state = self.checkWindowDescription(key)
                if state != last {
                    report("TRACE floating editor teardown key=\(state), expected=\(self.checkWindowDescription(entryKey))")
                    last = state
                }
                guard !panel.isVisible, !neighbour.isVisible, self.coordinator.checkSpreadPanel?.isVisible != true,
                      self.out.checkEditor == nil, self.coordinator.phase == .idle, key === entryKey else {
                    stableSince = nil
                    return false
                }
                if let stableSince { return self.now - stableSince >= 0.3 }
                stableSince = self.now
                return false
            }
        }

        /// An independent store reads the disposable folder, including the UUIDs of every live note.
        func diskNotes() throws -> [UUID: Note] {
            let reader = try NoteStore(layout: store.layout)
            try reader.load()
            guard reader.issues.isEmpty else { throw CheckError("the disposable notes could not all be read from disk") }
            return reader.notes
        }

        /// Move the simulated global pointer and deliver its movement to the normal out-panel hit-test.
        func pointAtOut(_ point: CGPoint) {
            dictation.checkPointer = point
            out.checkPointer = point
            out.checkPointerMoved(point)
        }

        func sayMore(_ first: OutStickies.ID, beside second: OutStickies.ID, fixture: URL) async throws {
            guard let firstID = sticky(first)?.note, let secondID = sticky(second)?.note,
                  let firstModel = out.checkModel(first), let secondModel = out.checkModel(second),
                  let panel = out.checkPanel(first), let neighbourPanel = out.checkPanel(second),
                  let secondActions = out.checkActions(second) else { throw CheckError("the floating pair is incomplete") }
            defer { dictation.checkPointer = nil }
            let checklist = "Supplies\n☐ paper"
            let caption = "A separate reminder"
            let rich = NSMutableAttributedString(string: checklist)
            rich.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 8))
            func replace(_ id: UUID, _ content: NSAttributedString) throws {
                guard let note = store.notes[id] else { throw CheckError("the fixture record is missing") }
                try store.save(Note(id: id, rtfData: RTFCodec.encode(content), details: note.details))
            }
            try replace(firstID, rich)
            try replace(secondID, NSAttributedString(string: caption))
            try await wait(2, "both panels to show their distinct saved text") {
                firstModel.text == checklist && secondModel.text == caption
            }
            let original = try diskNotes()
            guard let firstBytes = original[firstID]?.rtfData, let secondBytes = original[secondID]?.rtfData else {
                throw CheckError("the floating pair has no saved originals")
            }
            let frontBefore = front()
            firstModel.tilt = PaperTilt.maximumDegrees
            pointAtOut(Self.centre(try paper(first, "hover the tilted sticky before dragging")))
            let grab = try margin(first, "the two-sticky drag")
            pointAtOut(grab)
            // A real panel drag reads NSEvent.mouseLocation. Feed the global point at the controller entrance
            // so this test can drag the disposable sticky without moving the owner's physical mouse.
            out.checkPress(first, at: grab)
            out.checkDrag(first, to: CGPoint(x: grab.x, y: grab.y - 32))
            guard phase(first) == .carried(ready: false) else { throw CheckError("the first sticky did not drag") }
            out.checkRelease(first)
            guard phase(first) == .staying else { throw CheckError("the dragged sticky did not stay") }
            try sameFront(frontBefore, "dragging the saved floating sticky")

            let startPoint = Self.centre(try paper(first, "say more"))
            let neighbourAtStart = Self.centre(try paper(second, "the pointer during audio setup"))
            pointAtOut(startPoint)
            let played = try PlayedFileSource(url: fixture)
            dictation.checkMakeSource = {
                self.pointAtOut(neighbourAtStart)
                return played
            }
            await tapThenHold()
            guard dictation.isDictating, dictation.target == .outAddition(first, note: firstID),
                  Set(out.checkStickies.map(\.id)) == [first, second],
                  dictation.checkPointer == neighbourAtStart, firstModel.listens, !secondModel.listens else {
                throw CheckError("an Control hold on the first of two saved floating stickies did not listen on its existing paper")
            }
            pointAtOut(startPoint)
            try await wait(6, "the start of the spoken sentence on the first paper") {
                !self.listening.provisional.isEmpty || !self.listening.confirmed.isEmpty
            }
            guard !played.isDone else { throw CheckError("the spoken fixture ended before the mid-sentence pointer move") }
            pointAtOut(Self.centre(try paper(second, "moving mid-sentence")))
            try await wait(10, "the rest of the sentence after moving the pointer") { played.isDone }
            let shown = firstModel.shownWords
            let live = shown.confirmed + shown.provisional
            let prefix = checklist + "\n☐ "
            guard live.hasPrefix(prefix), !live.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !secondModel.listens,
                  secondModel.shownWords.confirmed == caption, secondModel.shownWords.provisional.isEmpty,
                  out.checkPanel(first) === panel, out.checkPanel(second) === neighbourPanel,
                  panel.isVisible, neighbourPanel.isVisible, !firstModel.pointedAt, secondModel.pointedAt,
                  firstModel.listens, dictation.target == .outAddition(first, note: firstID) else {
                throw CheckError("moving to the second paper redirected the session or misplaced its live list item")
            }
            let whileSpeaking = try diskNotes()
            guard whileSpeaking[firstID]?.rtfData == firstBytes, whileSpeaking[secondID]?.rtfData == secondBytes,
                  Set(whileSpeaking.keys) == Set(original.keys) else { throw CheckError("the hold wrote before release") }
            try sameFront(frontBefore, "speaking over the floating pair")
            let neighbourPoint = try margin(second, "a click just after release")
            letGo()
            // The engine still owes its final words. A click in this same turn is already after the hold.
            try send(.leftMouseDown, at: neighbourPoint, to: neighbourPanel, "a click just after release")
            try send(.leftMouseUp, at: neighbourPoint, to: neighbourPanel, "a click just after release")
            try await wait(5, "the first paper to save and offer Undo despite the click just after release") {
                !self.dictation.isDictating && firstModel.showsAdditionUndo
            }
            let savedAt = now
            let saved = try diskNotes()
            guard let added = saved[firstID], added.plainText.hasPrefix(prefix),
                  saved[secondID]?.rtfData == secondBytes, Set(saved.keys) == Set(original.keys),
                  !secondModel.showsAdditionUndo, !firstModel.pointedAt,
                  firstModel.text == added.plainText, secondModel.text == caption else {
                throw CheckError("the saved addition was not the first sticky's next checklist item alone")
            }
            try words(String(added.plainText.dropFirst(prefix.count)), "the saved floating checklist")
            let format = try RTFCodec.decode(added.rtfData)
            guard (format.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? NSNumber)?.intValue == NSUnderlineStyle.single.rawValue else {
                throw CheckError("appending to the floating checklist removed the original underline")
            }
            guard let undo = global(first, { $0.undo }), undo.width > 0, undo.height > 0 else {
                throw CheckError("the first paper has no Undo at its foot with the pointer elsewhere")
            }
            let button = Self.centre(undo)
            pointAtOut(button)
            guard now - savedAt < 6 else { throw CheckError("the test missed the six-second Undo window") }
            try send(.leftMouseDown, at: button, to: panel, "the addition's foot Undo")
            try send(.leftMouseUp, at: button, to: panel, "the addition's foot Undo")
            let restored = try diskNotes()
            guard !firstModel.showsAdditionUndo, firstModel.text == checklist,
                  restored[firstID]?.rtfData == firstBytes, restored[secondID]?.rtfData == secondBytes,
                  Set(restored.keys) == Set(original.keys) else {
                throw CheckError("the foot Undo did not restore the formatted checklist bytes and leave its neighbour intact")
            }
            try sameFront(frontBefore, "clicking Undo at the floating sticky's foot")
            report("PASS moving to a second floating sticky while speaking keeps live words on the first; it alone saves a new checklist item, foot Undo restores exact RTF on disk, and the hold, drag and click preserve the front app and key window")

            // A spoken hold cancelled by another input, followed by silence on the same target.
            pointAtOut(Self.centre(try paper(first, "cancel")))
            let cancel = AudioFileSource(url: fixture, silenceAfter: 4)
            dictation.checkMakeSource = { cancel }
            await tapThenHold()
            try await wait(5, "live words before cancelling the floating addition") {
                firstModel.listens && !(self.listening.confirmed + self.listening.provisional).isEmpty
            }
            input += 1
            clock += 0.5
            controlTap.checkTick(at: clock, otherInput: input)
            try await wait(2, "another input to cancel the addition") { !self.dictation.isDictating }
            letGo()
            let afterCancel = try diskNotes()
            guard firstModel.text == checklist, !firstModel.listens, !firstModel.showsAdditionUndo,
                  afterCancel[firstID]?.rtfData == firstBytes, afterCancel[secondID]?.rtfData == secondBytes,
                  Set(afterCancel.keys) == Set(original.keys) else { throw CheckError("cancelling changed a floating note") }
            let silent = AudioFileSource.silent(seconds: 2)
            dictation.checkMakeSource = { silent }
            await tapThenHold()
            guard dictation.target == .outAddition(first, note: firstID) else { throw CheckError("silence missed the first paper") }
            try await wait(5, "silence to finish on the floating sticky") { silent.isDone }
            letGo()
            try await wait(5, "the silent addition to end") { !self.dictation.isDictating }
            let afterSilence = try diskNotes()
            guard !firstModel.showsAdditionUndo, afterSilence[firstID]?.rtfData == firstBytes,
                  afterSilence[secondID]?.rtfData == secondBytes, Set(afterSilence.keys) == Set(original.keys) else {
                throw CheckError("silence created or changed a note")
            }
            report("PASS cancellation after live words and release after silence leave the floating pair's saved RTF intact")

            // A VoiceOver action retained from before Settings changed must honor the new preference too.
            do {
                let wasEnabled = Preferences.dictation
                let permission = AVCaptureDevice.authorizationStatus(for: .audio)
                var sources = 0
                dictation.checkMakeSource = {
                    sources += 1
                    return AudioFileSource.silent()
                }
                Preferences.dictation = false
                defer { Preferences.dictation = wasEnabled }
                let actionHidden = !secondModel.voiceOverActions.contains(.dictateMore)
                secondActions.dictateMore()
                guard actionHidden, !dictation.isDictating, !secondModel.listens, sources == 0,
                      MicrophoneCapture.inputNodeUses == 0, AVCaptureDevice.authorizationStatus(for: .audio) == permission else {
                    throw CheckError("with Dictation off, the VoiceOver action was still offered or started recording")
                }
            }
            guard secondModel.voiceOverActions.contains(.dictateMore) else {
                throw CheckError("re-enabling Dictation did not restore its VoiceOver action")
            }
            // Switching Dictation off releases the model. Test the action's destination once it can listen.
            try await wait(90, "Parakeet to be ready after re-enabling Dictation") {
                self.dictation.checkReadiness == .ready
            }

            // VoiceOver targets the named second paper while the pointer remains on the first.
            func voiceOverAddition() async throws -> Data {
                let source = AudioFileSource(url: fixture, atOnce: true)
                dictation.checkMakeSource = { source }
                secondActions.dictateMore()
                guard dictation.isDictating else { throw CheckError("VoiceOver's Dictate more did not start a session") }
                guard dictation.target == .outAddition(second, note: secondID), secondModel.listens, !firstModel.listens else {
                    throw CheckError("VoiceOver's Dictate more followed the pointer to the wrong sticky")
                }
                try await wait(5, "the second paper's VoiceOver fixture to finish") { source.isDone }
                dictation.menuAction()
                try await wait(5, "the second paper to offer its own Undo") { !self.dictation.isDictating && secondModel.showsAdditionUndo }
                guard let result = try diskNotes()[secondID], result.plainText.hasPrefix(caption + "\n") else {
                    throw CheckError("VoiceOver did not save a new paragraph on the second paper")
                }
                return result.rtfData
            }
            let kept = try await voiceOverAddition()
            let offeredAt = now

            // While the second paper's Undo clock runs, fail a write on the first. The spoken line
            // remains readable briefly without replacing the saved checklist or offering a false Undo.
            let errorsBefore = coordinator.checkSaveErrorsShown
            do {
                coordinator.checkSaveError = CheckError("a made-up failed floating addition")
                defer { coordinator.checkSaveError = nil }
                let source = AudioFileSource(url: fixture, atOnce: true)
                dictation.checkMakeSource = { source }
                pointAtOut(Self.centre(try paper(first, "an addition that cannot be saved")))
                await tapThenHold()
                guard dictation.target == .outAddition(first, note: firstID) else { throw CheckError("the failed-save hold missed its paper") }
                try await wait(5, "the failed floating addition to finish feeding") { source.isDone }
                letGo()
                try await wait(5, "the failed floating addition to finish") { !self.dictation.isDictating }
            }
            let failedWords = firstModel.shownWords.confirmed + firstModel.shownWords.provisional
            let afterFailure = try diskNotes()
            guard coordinator.checkSaveErrorsShown == errorsBefore + 1, panel.isVisible, phase(first) == .staying,
                  failedWords.hasPrefix(prefix), !firstModel.showsAdditionUndo, Set(out.checkStickies.map(\.id)) == [first, second],
                  afterFailure[firstID]?.rtfData == firstBytes, afterFailure[secondID]?.rtfData == kept,
                  Set(afterFailure.keys) == Set(original.keys) else {
                throw CheckError("the failed addition lost the spoken line, offered Undo, changed a record or reported the error incorrectly")
            }
            try words(String(failedWords.dropFirst(prefix.count)), "the failed floating addition's readable words")
            try await until(offeredAt + 5)
            guard secondModel.showsAdditionUndo, !secondModel.pointedAt else {
                throw CheckError("the second paper lost its six-second Undo early")
            }
            try await wait(2, "the six-second floating Undo to expire") { !secondModel.showsAdditionUndo }
            secondActions.undoAddition()
            guard try diskNotes()[secondID]?.rtfData == kept else { throw CheckError("an expired foot Undo changed the note") }
            try await wait(8, "the failed addition's preview to return to the saved checklist") {
                firstModel.shownWords.confirmed == checklist && firstModel.shownWords.provisional.isEmpty && !firstModel.showsAdditionUndo
            }
            report("PASS a failed floating write reports one error and briefly keeps the spoken line readable; the original checklist returns, with its saved bytes intact and no new Undo")

            let latest = try await voiceOverAddition()
            do {
                coordinator.checkSaveError = CheckError("the next addition to the same paper cannot be saved")
                defer { coordinator.checkSaveError = nil }
                let source = AudioFileSource(url: fixture, atOnce: true)
                dictation.checkMakeSource = { source }
                secondActions.dictateMore()
                try await wait(5, "speech for the failed retry on the second paper") { source.isDone }
                dictation.menuAction()
                try await wait(5, "the failed retry to finish") { !self.dictation.isDictating }
                guard secondModel.showsAdditionUndo, try diskNotes()[secondID]?.rtfData == latest else {
                    throw CheckError("the failed retry consumed the earlier successful addition's Undo")
                }
            }
            secondActions.undoAddition()
            guard try diskNotes()[secondID]?.rtfData == kept, secondModel.failedAddition == nil else {
                throw CheckError("Undo after the failed retry did not restore the previous saved words")
            }
            report("PASS an unsuccessful retry on the same paper preserves the earlier addition's Undo and its original deadline")

            _ = try await voiceOverAddition()
            let edited = NSAttributedString(string: "Changed after the addition")
            try replace(secondID, edited)
            secondActions.undoAddition()
            let afterEdit = try diskNotes()
            guard afterEdit[secondID]?.plainText == edited.string, afterEdit[firstID]?.rtfData == firstBytes,
                  Set(afterEdit.keys) == Set(original.keys) else { throw CheckError("an old Undo overwrote a later edit") }
            report("PASS VoiceOver dictates into the named floating sticky with the pointer elsewhere; Undo stays available at five seconds, expires by seven, and protects a later edit")

            // Show the board before the written addition arrives. The active search should keep its one
            // matching card, and its text must pick up the final words without reopening the board.
            pointAtOut(Self.centre(try paper(second, "opening the board just after release")))
            let boardSource = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { boardSource }
            await tapThenHold()
            guard dictation.target == .outAddition(second, note: secondID) else { throw CheckError("the board-transition hold missed its paper") }
            try await wait(5, "the board-transition fixture to finish feeding") { boardSource.isDone }
            letGo()
            coordinator.toggleSpread()
            let query = "Changed after"
            coordinator.checkSearchField?.stringValue = query
            coordinator.checkFind(.query(query))
            guard let board = coordinator.checkSpreadModel, board.filtered, board.cards.map(\.id) == [secondID.uuidString],
                  board.cards.first?.text == "" else { throw CheckError("the board did not show the filtered original before the save") }
            try await wait(5, "the released floating addition to finish with the board open") { !self.dictation.isDictating }
            guard let final = try diskNotes()[secondID], final.plainText.hasPrefix(edited.string + "\n") else {
                throw CheckError("opening the board lost the floating addition")
            }
            let sentence = String(final.plainText.dropFirst(edited.string.count + 1))
            try words(sentence, "the floating addition saved with the board open")
            try await wait(2, "the filtered card to show the same sentence as the saved note") {
                board.filtered && board.cards.count == 1 && board.cards.first?.id == secondID.uuidString &&
                    board.cards.first?.title == edited.string && board.cards.first?.text == sentence
            }
            coordinator.toggleSpread()
            try await wait(5, "the board to close after the floating addition") { self.coordinator.phase == .idle }
            report("PASS opening the board just after releasing Control keeps the search and refreshes its matching card with the saved addition")
        }

        /// Logs a sampling window for `ps -o rss= -p PID` in the host shell. Uses only in-memory preferences.
        func tenMinuteIdle(_ fixture: URL) async throws {
            guard Preferences.isolated else { throw CheckError("idle check needs isolated preferences") }
            Preferences.dictation = false
            try await wait(10, "the model to be absent at baseline") { !self.parakeet.isLoaded }
            report("RSS baseline pid \(ProcessInfo.processInfo.processIdentifier)")
            try await settle(5)
            dictation.checkWarmsUp = true
            Preferences.dictation = true
            try await wait(90, "the selected model to be ready") {
                self.parakeet.isLoaded && self.dictation.checkReadiness == .ready
            }
            let loads = parakeet.checkLoadCount
            report("selected model ready; starting ten idle minutes")
            try await Task.sleep(for: .seconds(600))
            guard parakeet.isLoaded, parakeet.checkLoadCount == loads else {
                throw CheckError("the selected model was released or reloaded while idle")
            }
            report("RSS ten-minute pid \(ProcessInfo.processInfo.processIdentifier)")
            try await settle(5)
            let saved = try await quickSave("the short dictation after ten idle minutes", fixture)
            try words(saved, "the short dictation after ten idle minutes")
            guard parakeet.checkLoadCount == loads else { throw CheckError("the short dictation reloaded the model") }
        }

        /// One sticky from the fixture through the menu, fed from the file. `began` runs just after the start.
        func quickSave(_ step: String, _ fixture: URL, began: () -> Void = {}) async throws -> String {
            let source = AudioFileSource(url: fixture)
            dictation.checkMakeSource = { source }
            return try await saving(step) {
                dictation.menuAction()
                began()
                try await wait(10, "the fixture to be fed for \(step)") { source.isDone }
                dictation.menuAction()
            }
        }

        // MARK: The made-up modifier keys

        func tapThenHold(_ modifier: DictateWith.Modifier = .control) async {
            clock += 2
            controlTap.checkModifiers(control: modifier == .control, option: modifier == .option, other: false,
                                      at: clock, otherInput: input)
            controlTap.checkModifiers(other: false, at: clock + 0.1, otherInput: input)
            clock += 0.2
            controlTap.checkModifiers(control: modifier == .control, option: modifier == .option, other: false,
                                      at: clock, otherInput: input)
            let holdDelay = max(Motion.dictationHoldDelay, Motion.controlTapMaximumPress)
            // Give a cancelled preview the same time to retire that it has during a physical hold.
            try? await Task.sleep(for: .seconds(holdDelay))
            clock += holdDelay
            controlTap.checkTick(at: clock, otherInput: input)
        }

        func letGo() {
            clock += 1
            controlTap.checkModifiers(other: false, at: clock, otherInput: input)
        }

        func doubleTap() {
            clock += 2
            for (down, offset) in [(true, 0.0), (false, 0.08), (true, 0.16), (false, 0.24)] {
                controlTap.checkModifiers(control: down, other: false, at: clock + offset, otherInput: input)
            }
        }

        // MARK: Helpers

        /// Runs `body`, then waits for one new sticky and returns its text.
        /// - sentUp: the session ends at sleep. Its out sticky is saved fresh and the same sleep sends it up
        ///   (`OutStickies.sleptOrLocked`), so the bead answers once and no sticky is left out.
        func saving(_ step: String, within seconds: TimeInterval = 5, id: (String) -> Void = { _ in },
                    sentUp: Bool = false, _ body: () async throws -> Void) async throws -> String {
            let before = Set(store.notes.keys)
            // The board decides the path once, at the start of the session (planner's call 2).
            let boardOpen = coordinator.isBoardOpen
            let answers = coordinator.checkBeadAnswers
            try await body()
            do {
                try await wait(seconds, "the sticky of \(step) to be saved") {
                    !self.dictation.isDictating && Set(self.store.notes.keys).count == before.count + 1
                }
            } catch {
                let state = dictation.out.checkStickies.map { "\($0.id) \($0.phase)" }
                throw CheckError("\(error.localizedDescription) (dictating: \(dictation.isDictating); \(store.notes.count - before.count) new notes; slip \(listening.stage); chip \(String(describing: listening.visibleChip)); out stickies \(state); target \(String(describing: dictation.target)))")
            }
            guard let new = Set(store.notes.keys).subtracting(before).first, let note = store.notes[new] else {
                throw CheckError("\(step) saved no sticky")
            }
            id(new.uuidString)
            if !boardOpen, sentUp {
                try await wait(1, "the out sticky of \(step) to go up at the sleep") {
                    !self.dictation.out.anyOut && self.coordinator.checkBeadAnswers == answers + 1
                }
                guard listening.stage == .hidden, listening.place == .pointer else {
                    throw CheckError("after \(step) with the board closed the slip is \(listening.stage) at \(listening.place), not hidden at the pointer")
                }
            } else if !boardOpen {
                // The board closed: one out sticky, fresh, shows the saved note's words; the slip at the top is
                // hidden. A chip ("Dictation stopped.") does not send it up (planner's call 21).
                do {
                    try await wait(1, "the out sticky of \(step) to be fresh with the saved words") {
                        let fresh = self.dictation.out.checkStickies.filter { $0.phase == .fresh }
                        guard fresh.count == 1, let sticky = fresh.first, sticky.note == new,
                              let model = self.dictation.out.checkModel(sticky.id) else { return false }
                        return model.text == note.plainText
                    }
                } catch {
                    let state = dictation.out.checkStickies.map { "\($0.id) \($0.phase) \($0.note == new ? "this note" : "another note")" }
                    throw CheckError("\(error.localizedDescription) (out stickies: \(state); target \(String(describing: dictation.target)); the bead answered \(coordinator.checkBeadAnswers - answers) times)")
                }
                guard listening.stage == .hidden, listening.place == .pointer else {
                    throw CheckError("after \(step) with the board closed the slip is \(listening.stage) at \(listening.place), not hidden at the pointer")
                }
            }
            return note.plainText
        }

        /// The start and the end of the sentence are both there: no word lost at either end.
        func words(_ text: String, _ step: String) throws {
            let lower = text.lowercased()
            for word in ["buy", "milk", "eggs", "home"] where !lower.contains(word) {
                throw CheckError("\(step) lost \"\(word)\": the sticky says \"\(text)\"")
            }
        }

        func checkWindowDescription(_ window: NSWindow?) -> String {
            guard let window else { return "none" }
            return "\(type(of: window))#\(window.windowNumber) visible=\(window.isVisible)"
        }

        func sameKeyWindow(_ step: String, _ body: () async throws -> Void) async throws {
            let key = NSApp.keyWindow
            try await body()
            guard NSApp.keyWindow === key else {
                throw CheckError("\(step) moved the key window from \(checkWindowDescription(key)) to \(checkWindowDescription(NSApp.keyWindow)) (board \(coordinator.phase))")
            }
        }

        func wait(_ seconds: TimeInterval, _ what: String, _ condition: @escaping @MainActor () -> Bool) async throws {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while !condition() {
                guard ProcessInfo.processInfo.systemUptime < end else { throw CheckError("waited \(Int(seconds)) s for \(what)") }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        func settle(_ seconds: TimeInterval) async throws { try? await Task.sleep(for: .seconds(seconds)) }
    }

    // MARK: The top's shapes (step 20)

    /// The most the outline may turn inward, in degrees, summed down one side: a clean cap turns only outward.
    static let capInwardTurn: Double = 2
    /// Single turns smaller than this, in degrees, are the outline's own sampling, not a dent.
    static let capTurnNoise: Double = 0.15
    /// Two points above the bottom, the outline must be at least this share of a round cap's width there.
    static let capTipShare: CGFloat = 0.5

    /// The top's paths: from, to, and whether a spring carries them (it overshoots to 1.15).
    @MainActor static var topPaths: [(name: String, from: Liquid, to: Liquid, spring: Bool)] {
        let rest = Liquid.rest(depth: Theme.beadHeight)
        return [("rest to bud", rest, Theme.dropBud, false), ("bud to rest", Theme.dropBud, rest, true),
                ("rest to carry", rest, Theme.dropCarry, false), ("carry to open", Theme.dropCarry, Theme.dropAway, true),
                ("open to carry", Theme.dropAway, Theme.dropCarry, true), ("carry to rest", Theme.dropCarry, rest, true),
                ("open to gulp", Theme.dropAway, Theme.dropGulp, false), ("gulp to rest", Theme.dropGulp, rest, true),
                ("rest to open", rest, Theme.dropAway, false), ("rest to gulp", rest, Theme.dropGulp, false)]
    }

    /// Each path sampled at t = 0.02 ... 0.98 (springs on to 1.15), the six numbers in a straight line: the
    /// outline never turns inward by more than `capInwardTurn` and never ends in a point.
    @MainActor static func checkTopShapes() throws {
        for path in topPaths {
            var times = stride(from: 0.02, through: 0.98, by: 0.02).map { $0 }
            if path.spring { times += stride(from: 1.0, through: 1.15, by: 0.02).map { $0 } }
            for t in times {
                let water = mix(path.from, path.to, CGFloat(t))
                let (inward, tip) = capMeasure(water, restDepth: Theme.beadHeight)
                guard inward <= capInwardTurn else {
                    throw CheckError("the top's path \(path.name) turns inward by \(String(format: "%.1f", inward))° at t = \(String(format: "%.2f", t)): a waist, a lump or a second bulge")
                }
                guard tip >= capTipShare else {
                    throw CheckError("the top's path \(path.name) ends in a point at t = \(String(format: "%.2f", t)): 2 pt above its bottom it is \(String(format: "%.2f", Double(tip))) of a round cap's width")
                }
            }
        }
        // The lean (round 4) is a shear: the whole outline, both sides shifted as `LiquidShape.path(in:)` draws it,
        // at the most lean either way. The pointed-end limit on the profile above already covers its end.
        let leaning: [(String, Liquid)] = [("bud", Theme.dropBud), ("carry", Theme.dropCarry), ("away", Theme.dropAway),
                                           ("gulp", Theme.dropGulp)]
        for (name, water) in leaning {
            for lean in [Theme.dropLeanMax, -Theme.dropLeanMax] {
                let inward = shearedInward(water, lean: lean, restDepth: Theme.beadHeight)
                guard inward <= capInwardTurn else {
                    throw CheckError("the top's \(name) shape leaning \(lean) turns inward by \(String(format: "%.1f", inward))°: the lean dents it")
                }
            }
        }
    }

    /// The outline as `LiquidShape.path(in:)` draws it with `lean`: down the left side, round the bottom, up the
    /// right, each row shifted by `lean` × its depth; the degrees it turns against its own way round, in all.
    @MainActor static func shearedInward(_ water: Liquid, lean: CGFloat, restDepth: CGFloat) -> Double {
        let profile = LiquidShape.profile(water, restDepth: restDepth, style: .standard)
        let left = profile.map { CGPoint(x: -$0.half + lean * $0.y, y: $0.y) }
        let right = profile.reversed().map { CGPoint(x: $0.half + lean * $0.y, y: $0.y) }
        let turns = turnsAlong(evenSteps(left + right.dropFirst()))
        let way: Double = turns.reduce(0, +) >= 0 ? 1 : -1
        return turns.filter { $0 * way < -capTurnNoise }.reduce(0) { $0 + abs($1) }
    }

    /// The points again at even 0.5 pt steps along the line, so each turn is measured over the same length.
    static func evenSteps(_ points: [CGPoint]) -> [CGPoint] {
        let step: CGFloat = 0.5
        var even = [points[0]]
        var need = step
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            var position: CGFloat = 0
            while length - position >= need, length > 0 {
                position += need
                let t = position / length
                even.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                need = step
            }
            need -= length - position
        }
        even.append(points[points.count - 1])
        return even
    }

    /// The signed turn, in degrees, at each inner point of the line.
    static func turnsAlong(_ even: [CGPoint]) -> [Double] {
        guard even.count > 2 else { return [] }
        return (0..<(even.count - 2)).map { index in
            let (a, b, c) = (even[index], even[index + 1], even[index + 2])
            let first = atan2(Double(b.y - a.y), Double(b.x - a.x)), second = atan2(Double(c.y - b.y), Double(c.x - b.x))
            var turn = (second - first + .pi).truncatingRemainder(dividingBy: 2 * .pi)
            if turn < 0 { turn += 2 * .pi }
            return (turn - .pi) * 180 / .pi
        }
    }

    static func mix(_ a: Liquid, _ b: Liquid, _ t: CGFloat) -> Liquid {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        return Liquid(baseHalf: m(a.baseHalf, b.baseHalf), baseDepth: m(a.baseDepth, b.baseDepth),
                      bulbDrop: m(a.bulbDrop, b.bulbDrop), bulbRadius: m(a.bulbRadius, b.bulbRadius),
                      neckHalf: m(a.neckHalf, b.neckHalf), tail: m(a.tail, b.tail))
    }

    /// One side of the outline walked from the edge down, at even 0.5 pt steps along it: the degrees it turns
    /// inward in all, and its width 2 pt above the bottom as a share of a round cap's (the half-ellipse from its
    /// widest point to its bottom).
    @MainActor static func capMeasure(_ water: Liquid, restDepth: CGFloat) -> (inward: Double, tip: CGFloat) {
        let profile = LiquidShape.profile(water, restDepth: restDepth, style: .standard)
        let points = profile.map { CGPoint(x: $0.half, y: $0.y) }
        var inward = 0.0
        // Walking down the right side, a convex outline turns toward the middle; an inward dent turns away.
        for turn in turnsAlong(evenSteps(points)) where turn < -capTurnNoise { inward += -turn }
        let bottom = profile[profile.count - 1].y
        guard let widest = profile.indices.max(by: { profile[$0].half < profile[$1].half }) else { return (inward, 1) }
        let reach = bottom - profile[widest].y
        guard reach > 2 else { return (inward, 1) }
        let y = bottom - 2
        var half = profile[profile.count - 1].half
        for index in 1..<profile.count where profile[index].y >= y {
            let (a, b) = (profile[index - 1], profile[index])
            half = a.half + (b.half - a.half) * (y - a.y) / max(b.y - a.y, 1e-9)
            break
        }
        let share = (y - profile[widest].y) / reach
        let round = profile[widest].half * max(0, 1 - share * share).squareRoot()
        return (inward, round > 0 ? half / round : 1)
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesDictationCheck \(line)\n".utf8)) }
}

#endif
