#if DEBUG
import AppKit
import ZtickiesCore

/// Uses the real board and floating panels, with notes and preferences that belong only to this check.
@MainActor
enum KeepOnScreenCheck {
    private static var mode: String? { UserDefaults.standard.string(forKey: "ZtickiesKeepOnScreenCheck") }
    private static var requested: Bool { ["YES", "spaces", "restart", "question"].contains(mode ?? "") }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard requested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KeepOnScreen-\(UUID())")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        _ = try store.create(text: "First sample", color: .mint)
        _ = try store.create(text: "Second sample", color: .sky)
        return store
    }

    static func runIfRequested(_ board: OverlayCoordinator, store: NoteStore?, out: OutStickyController) {
        guard requested, let store else { return }
        Task { @MainActor in
            do {
                switch mode {
                case "spaces": try await spaces(board, store: store, out: out)
                case "restart": try await restart(board, store: store, out: out)
                case "question": try await question()
                default: try await boardActions(board, store: store, out: out)
                }
            } catch {
                print("ZtickiesKeepOnScreenCheck FAIL \(error.localizedDescription)")
            }
            NSApp.terminate(nil)
        }
    }

    private static func restart(_ board: OverlayCoordinator, store: NoteStore, out: OutStickyController) async throws {
        let first = try requireNote(in: store, named: "First sample")
        let second = try requireNote(in: store, named: "Second sample")
        try await open(board)
        board.checkPerform(.keepOnScreen, on: first.id.uuidString)
        board.checkPerform(.keepOnScreen, on: second.id.uuidString)
        try await close(board)
        let beforeDrag = Preferences.keptStickyPlacements
        try expect(beforeDrag.map(\.note) == [second.id, first.id], "both positions are saved in front-to-back order")
        guard let firstBeforeDrag = beforeDrag.last else { throw Failure("the initial positions are missing") }
        let sticky = try requireSticky(first.id, in: out)
        let paper = firstBeforeDrag.frame
        let handle = CGPoint(x: paper.midX, y: paper.maxY - Theme.outPadding / 2)
        out.checkPress(sticky.id, at: handle)
        out.checkDrag(sticky.id, to: CGPoint(x: handle.x + paper.width / 4, y: handle.y - paper.height / 2))
        out.checkRelease(sticky.id)
        try await wait("the drag records the new position and front-to-back order") {
            let positions = Preferences.keptStickyPlacements
            return positions.map(\.note) == [first.id, second.id] && positions.first?.frame != paper
        }
        let saved = Preferences.keptStickyPlacements
        guard let example = saved.first else { throw Failure("the saved positions are missing") }
        let gone = try store.create(text: "Deleted sample", color: .mint)
        try NoteDrafts(store: store, autosaver: Autosaver(store: store)).markDone(gone.id)
        _ = store.purgeExpiredDone(.sevenDays, now: Date().addingTimeInterval(8 * 86_400))
        Preferences.keptStickyPlacements += [gone.id, UUID()].map { id in
            KeptStickyPlacement(note: id, frame: example.frame, display: example.display,
                                displayVisibleFrame: example.displayVisibleFrame, growth: example.growth)
        }
        out.checkEndForRestart()

        let restored = OutStickyController(coordinator: board)
        var counts: [Int] = []
        restored.offerKeptStickies { counts.append($0); return true }
        try expect(counts == [2], "only the two live notes are offered")
        try await wait("Bring Back restores both frames and their order") { Preferences.keptStickyPlacements == saved }
        try expect(restored.checkStickies.map(\.note) == [second.id, first.id], "the windows reopen back to front")
        try expect(restored.checkStickies.allSatisfy { restored.checkPanel($0.id)?.isOnActiveSpace == true },
                   "the windows are on the current desktop")
        print("ZtickiesKeepOnScreenCheck PASS Bring Back restores both live notes at their updated frames and in order")
        restored.checkEndForRestart()

        let leftOnBoard = OutStickyController(coordinator: board)
        leftOnBoard.offerKeptStickies { counts.append($0); return false }
        try expect(counts == [2, 2] && Preferences.keptStickyPlacements.isEmpty, "Leave on Board clears the saved question")
        let nextLaunch = OutStickyController(coordinator: board)
        nextLaunch.offerKeptStickies { counts.append($0); return true }
        try expect(counts == [2, 2] && nextLaunch.checkStickies.isEmpty, "the next launch asks nothing and keeps notes on the board")
        try expect(store.notes[first.id] != nil && store.notes[second.id] != nil, "both notes are still on the board")
        print("ZtickiesKeepOnScreenCheck PASS Leave on Board clears the record and the following launch asks nothing")
    }

    private static func boardActions(_ board: OverlayCoordinator, store: NoteStore, out: OutStickyController) async throws {
        let note = try requireNote(in: store, named: "First sample")
        try await open(board)
        board.checkPerform(.keepOnScreen, on: note.id.uuidString)
        let sticky = try requireSticky(note.id, in: out)
        try expect(board.checkSpreadModel?.notesOut == [note.id.uuidString], "the card has its mark")
        try await close(board)
        try await wait("staying sticky visible on the desktop") {
            guard let panel = out.checkPanel(sticky.id) else { return false }
            return panel.isVisible && panel.isOnActiveSpace && panel.collectionBehavior == [.ignoresCycle, .fullScreenAuxiliary]
        }
        print("ZtickiesKeepOnScreenCheck PASS Keep on Screen makes one staying sticky and marks its card")
        try await floatingFootHover(sticky.id, in: out)

        guard let actions = out.checkActions(sticky.id) else { throw Failure("missing floating actions") }
        actions.edit()
        try await wait("floating editor and format bar ready") { out.checkEditor != nil && out.checkFormatBar(sticky.id)?.isVisible == true }
        guard let editor = out.checkEditor, let panel = out.checkPanel(sticky.id), let bar = out.checkFormatBar(sticky.id),
              let capsule = out.checkFormatBarFrame(sticky.id) else {
            throw Failure("the floating editor's format bar did not attach")
        }
        try expect(bar.parent === panel && !bar.canBecomeKey && panel.firstResponder === editor,
                   "the same format bar is beside the sticky and keeps the editor's keyboard")
        try expect(capsule.width > Theme.outWidth && abs(capsule.height - Theme.formatBarHeight) <= 1
                   && panel.screen?.visibleFrame.insetBy(dx: -1, dy: -1).contains(capsule) == true,
                   "the format bar's controls fit on screen at their existing size: \(capsule)")
        // The capsule's size is measured where it is drawn; its panel must be drawn larger by the room on every side.
        let drawn = bar.contentView?.fittingSize ?? .zero
        try expect(abs(drawn.width - capsule.width - 2 * Theme.formatBarRoom) <= 1
                   && abs(drawn.height - capsule.height - 2 * Theme.formatBarRoom) <= 1
                   && abs(bar.frame.width - drawn.width) <= 1 && abs(bar.frame.height - drawn.height) <= 1,
                   "the bar's panel leaves room for its shadow on every side: drawn \(drawn), panel \(bar.frame)")
        // The room is over the paper's foot and over whatever is beside the bar: it must take no click.
        out.checkPointerMoved(CGPoint(x: capsule.midX, y: capsule.midY))
        try expect(!bar.ignoresMouseEvents, "the format bar takes clicks while the pointer is on it")
        out.checkPointerMoved(CGPoint(x: capsule.minX - Theme.formatBarRoom / 2, y: capsule.midY))
        try expect(bar.ignoresMouseEvents && bar.frame.contains(CGPoint(x: capsule.minX - Theme.formatBarRoom / 2, y: capsule.midY)),
                   "the room around the format bar lets a click through")
        editor.insertText("Edited ", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: "Edited".count))
        try floatingKey("b", code: 11, modifiers: .command, to: panel)
        try await wait("the shared format state sees the rich selection") { out.checkEditorDocument?.format.bold == true }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertText("\n[]", replacementRange: editor.selectedRange())
        editor.insertText(" ", replacementRange: editor.selectedRange())
        editor.insertText("checklist", replacementRange: editor.selectedRange())
        try expect(editor.currentList == .checkbox, "the floating editor recognizes a typed checklist")
        try floatingKey("u", code: 32, modifiers: [.command, .shift], to: panel)
        let expected = "Edited First sample\n☑ checklist"
        try expect(editor.string == expected, "the floating keyboard shortcut ticks a checkbox")
        try await open(board)
        try expect(out.checkFormatBar(sticky.id) == nil && !bar.isVisible, "collecting the edit dismisses the child bar")
        let saved = try RTFCodec.decode(store.notes[note.id]?.rtfData ?? Data())
        let font = saved.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        try expect(font.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true && saved.string == expected,
                   "the floating editor saved the rich text and list")
        print("ZtickiesKeepOnScreenCheck PASS the floating format bar keeps the native editor key, and formatting and typed checkboxes survive a reopen")
        try expect(board.checkSpreadModel?.cards.first { $0.id == note.id.uuidString }?.title == "Edited First sample",
                   "the board shows the edit")
        try await close(board)
        print("ZtickiesKeepOnScreenCheck PASS editing the floating sticky updates the board card")

        actions.markDone()
        try expect(store.notes[note.id]?.details.doneAt != nil && out.checkModel(sticky.id)?.phase == .done,
                   "the floating foot marks Done")
        actions.undo()
        try expect(store.notes[note.id]?.details.doneAt == nil && out.checkPanel(sticky.id) == nil,
                   "Undo restores the note to the board")
        try await open(board)
        board.checkPerform(.keepOnScreen, on: note.id.uuidString)
        let placedAgain = try requireSticky(note.id, in: out)
        try await close(board)
        out.checkActions(placedAgain.id)?.putAway()
        try await wait("put away removes the window") { out.checkPanel(placedAgain.id) == nil }
        try expect(store.notes[note.id]?.plainText == expected, "put away preserves the note")
        try await open(board)
        try expect(board.checkSpreadModel?.notesOut.isEmpty == true, "put away clears the mark")
        board.checkPerform(.keepOnScreen, on: note.id.uuidString)
        let reopened = try requireSticky(note.id, in: out)
        board.checkPerform(.markDone, on: note.id.uuidString)
        try expect(out.checkPanel(reopened.id) == nil, "marking Done on the board removes the floating sticky immediately")
        try await close(board)
        print("ZtickiesKeepOnScreenCheck PASS floating Done, Undo and Put away, and immediate removal when marked Done on the board")
    }

    private static func floatingFootHover(_ id: OutStickies.ID, in out: OutStickyController) async throws {
        guard let panel = out.checkPanel(id), let model = out.checkModel(id) else { throw Failure("missing floating paper") }
        let savedMotion = MotionTuning.shared.reduceMotionOverride
        MotionTuning.shared.reduceMotionOverride = true
        out.checkHoldsPointer = true
        defer {
            out.checkHoldsPointer = false
            MotionTuning.shared.reduceMotionOverride = savedMotion
        }
        func move(to rect: CGRect) async throws {
            out.checkPointerMoved(CGPoint(x: panel.frame.minX + rect.midX, y: panel.frame.maxY - rect.midY))
            // Capture the installed view after it gets a display turn for the pointer change.
            try await Task.sleep(for: .milliseconds(140))
        }
        func pixels() throws -> Data {
            guard let data = out.checkPicture(id)?.tiffRepresentation else {
                throw Failure("could not render the floating paper")
            }
            return data
        }
        try await move(to: model.layout.paper)
        try expect(model.pointedAt && model.showsFoot, "pointing at the floating paper reveals its foot")
        // The paper's Reduce Motion edge fades in when the foot first opens. Compare settled pixels.
        try await Task.sleep(for: .seconds(Motion.seconds(Motion.dictationReducedFade)))
        let idle = try pixels()
        var pictures = Set([idle])
        for (part, rect) in [(OutStickyWindowController.Part.putAway, model.layout.putAway), (.done, model.layout.done)] {
            try await move(to: rect)
            try expect(model.pointedPart == part, "the pointer did not reach the floating \(part) control")
            try expect(pictures.insert(try pixels()).inserted, "the floating \(part) control did not draw its own highlight")
        }
        try await move(to: model.layout.paper)
        try expect(model.pointedPart == .paper, "the pointer did not return to the paper")
        try expect(try pixels() == idle, "the floating foot did not return to its resting appearance")
        print("ZtickiesKeepOnScreenCheck PASS the pointer highlights Put away and Done separately on the floating paper")
    }

    private static func floatingKey(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags, to panel: NSPanel) throws {
        guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                        context: nil, characters: text, charactersIgnoringModifiers: text,
                                        isARepeat: false, keyCode: code) else { throw Failure("could not create the floating editor key") }
        panel.sendEvent(key)
    }

    private static func spaces(_ board: OverlayCoordinator, store: NoteStore, out: OutStickyController) async throws {
        let desktopNote = try requireNote(in: store, named: "First sample")
        let fullScreenNote = try requireNote(in: store, named: "Second sample")
        try await open(board)
        board.checkPerform(.keepOnScreen, on: desktopNote.id.uuidString)
        try await close(board)
        let desktop = try requireSticky(desktopNote.id, in: out)
        guard let desktopPanel = out.checkPanel(desktop.id), let screen = desktopPanel.screen else {
            throw Failure("desktop sticky has no screen")
        }
        try expect(desktopPanel.isOnActiveSpace, "the desktop sticky starts in the current Space")

        // A separate process enters full screen. Use AppKit's completion callback as evidence of the transition.
        let token = UUID()
        let signal = spaceSignal(for: token)
        let host = Process()
        host.executableURL = Bundle.main.executableURL
        host.arguments = ["-ZtickiesKeepOnScreenCheck", "spaces-host", "-ZtickiesKeepOnScreenToken", token.uuidString,
                          "-ZtickiesKeepOnScreenDisplay", String(ScreenResolver.id(of: screen))]
        try host.run()
        defer {
            if host.isRunning { host.terminate() }
            try? FileManager.default.removeItem(at: signal)
        }
        // Longer than the fixture's own two waits, so its reason is read when it cannot enter full screen.
        try await wait("the separate fixture reports a full-screen result", tries: 360) {
            FileManager.default.fileExists(atPath: signal.path)
        }
        let result = try String(contentsOf: signal, encoding: .utf8)
        try expect(result == "entered", "the fixture enters native full screen (\(result))")
        try await wait("the desktop sticky stays behind after the Space changes") {
            !desktopPanel.isOnActiveSpace
        }
        try await open(board)
        board.checkPerform(.keepOnScreen, on: fullScreenNote.id.uuidString)
        try await close(board)
        let fullScreen = try requireSticky(fullScreenNote.id, in: out)
        try await wait("the newly kept sticky is in the full-screen Space") {
            out.checkPanel(fullScreen.id)?.isOnActiveSpace == true
        }
        print("ZtickiesKeepOnScreenCheck PASS a kept sticky opens in a full-screen Space while the desktop sticky stays behind")

        try await open(board)
        board.checkPerform(.keepOnScreen, on: desktopNote.id.uuidString)
        try await close(board)
        try await wait("Keep on Screen moves the original sticky into the current Space") {
            out.checkPanel(desktop.id)?.isOnActiveSpace == true
        }
        try expect(out.checkStickies.filter { $0.note == desktopNote.id }.count == 1, "moving keeps one sticky")
        print("ZtickiesKeepOnScreenCheck PASS the desktop sticky moves into the active Space with no duplicate")
    }

    /// The check's disposable second process owns no notes or preferences. It exits if its parent goes away.
    static func runSpaceHostIfRequested() -> Bool {
        guard mode == "spaces-host" else { return false }
        let defaults = UserDefaults.standard
        guard let token = defaults.string(forKey: "ZtickiesKeepOnScreenToken").flatMap(UUID.init(uuidString:)),
              let id = defaults.string(forKey: "ZtickiesKeepOnScreenDisplay").flatMap(UInt32.init),
              let screen = NSScreen.screens.first(where: { ScreenResolver.id(of: $0) == id }) else {
            NSApp.terminate(nil)
            return true
        }
        let signal = spaceSignal(for: token)
        Task { @MainActor in
            let parent = getppid()
            let area = screen.visibleFrame
            let window = NSWindow(contentRect: area.insetBy(dx: area.width / 4, dy: area.height / 4),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            let state = SpaceHostState()
            window.delegate = state
            window.title = "Ztickies full-screen check"
            window.collectionBehavior = .fullScreenPrimary // Only the disposable host creates the test Space.
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            do {
                // macOS can decline a background helper's activation request. A visible window can
                // still request full screen. The delegate and the desktop sticky prove the Space switch.
                try await wait("the fixture window is visible") { window.isVisible }
                window.toggleFullScreen(nil)
                try await wait("AppKit finishes entering full screen") { state.result != nil }
                try state.result?.write(to: signal, atomically: true, encoding: .utf8)
                while getppid() == parent { try await Task.sleep(for: .milliseconds(250)) }
            } catch {
                try? "\(error.localizedDescription), key=\(window.isKeyWindow), appActive=\(NSApp.isActive), fullScreen=\(window.styleMask.contains(.fullScreen)), onActiveSpace=\(window.isOnActiveSpace)"
                    .write(to: signal, atomically: true, encoding: .utf8)
            }
            NSApp.terminate(nil)
        }
        return true
    }

    private static func spaceSignal(for token: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("KeepOnScreen-Space-\(token)")
    }

    private final class SpaceHostState: NSObject, NSWindowDelegate {
        var result: String?
        func windowDidEnterFullScreen(_ notification: Notification) { result = "entered" }
        func windowDidFailToEnterFullScreen(_ window: NSWindow) { result = "AppKit rejected the transition" }
    }

    // MARK: The launch question (`-ZtickiesKeepOnScreenCheck question`)

    /// The real launch question, `KeptStickiesQuestion.ask(3)`, answered four times as a person would: Return,
    /// Escape, a click on "Bring back" and a click on "Leave on board". Made-up counts only: no note is offered,
    /// read or changed. Each answer comes from a run-loop timer started before `ask`; the same timer ends the
    /// question with a FAIL line if no answer lands in 5 s.
    private static func question() async throws {
        let singular = KeptStickiesQuestion.line(1)
        var failures = report(singular == "1 sticky was out on your screen.",
                              "question: the singular line reads \(singular.debugDescription)") ? 0 : 1
        let steps: [(String, QuestionAnswer, Bool)] = [
            ("Return", .key(36, "\r"), true),
            ("Escape", .key(53, "\u{1B}"), false),
            ("a click on Bring back", .click(KeptQuestionCapsule.bringBackTitle), true),
            ("a click on Leave on board", .click(KeptQuestionCapsule.leaveTitle), false),
        ]
        for (name, answer, expected) in steps {
            failures += await askOnce(name, answer, expected: expected)
            try await Task.sleep(for: .milliseconds(300)) // the last capsule finishes leaving
        }
        try expect(failures == 0, "question: \(failures) of the launch question's assertions failed")
        print("ZtickiesKeepOnScreenCheck PASS the real launch question answers Return, Escape and both chips, and leaves nothing behind")
    }

    private enum QuestionAnswer {
        case key(UInt16, String)
        case click(String)
    }

    /// One question's state, shared by the answering timer and the waiting check.
    @MainActor private final class QuestionStep {
        var shownAt: CFTimeInterval?
        var answeredAt: CFTimeInterval?
        var timedOut = false
        var failures = 0
    }

    /// Prints one PASS or FAIL line, and says whether it passed.
    @discardableResult private static func report(_ passed: Bool, _ message: String) -> Bool {
        print("ZtickiesKeepOnScreenCheck \(passed ? "PASS" : "FAIL") \(message)")
        return passed
    }

    /// Asks once and answers with `answer`. Returns the number of failed assertions.
    /// The person's side runs on a run-loop timer, not in a task. `ask` waits inside this main-actor job, and the
    /// main queue, where tasks run, is not served again until the job ends: on Nov 24 a task started before `ask`
    /// ran only after the question was over. The app asks from a task as well (`offerKeptStickiesWhenReady`), so
    /// the check is in the app's own situation.
    private static func askOnce(_ name: String, _ answer: QuestionAnswer, expected: Bool) async -> Int {
        let wasActive = NSApp.isActive
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let step = QuestionStep()
        KeptStickiesQuestion.checkCurrent = nil
        KeptStickiesQuestion.checkChipFrames = [:]
        let started = CACurrentMediaTime()
        let person = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !step.timedOut, let question = KeptStickiesQuestion.checkCurrent, question.panel.isVisible else { return }
                let now = CACurrentMediaTime()
                // Nobody answered, or the answer's events did nothing: the question ends, with a FAIL line below.
                if now - started > 5 {
                    step.timedOut = true
                    question.checkStop()
                    return
                }
                guard step.answeredAt == nil else { return }
                let shownAt = step.shownAt ?? now
                step.shownAt = shownAt
                guard now - shownAt >= 0.7 else { return } // the drop-in settles on the lift spring
                if !answerQuestion(name, answer, front: front, step: step, question: question) {
                    step.timedOut = true
                    question.checkStop()
                }
            }
        }
        RunLoop.main.add(person, forMode: .common)
        let result = KeptStickiesQuestion.ask(3)
        let returned = CACurrentMediaTime()
        person.invalidate()
        let panel = KeptStickiesQuestion.checkCurrent?.panel
        var failures = step.failures
        func check(_ passed: Bool, _ message: String) { if !report(passed, "question, \(name): \(message)") { failures += 1 } }
        check(step.shownAt != nil, "the question showed and the check's timer ran while it waited")
        check(!step.timedOut, "the answer landed within 5 s")
        if step.timedOut { return failures }
        check(result == expected, "ask returned \(result), expected \(expected)")
        let delay = step.answeredAt.map { returned - $0 } ?? .infinity
        check(delay < 2, String(format: "ask returned %.3f s after the event", delay))
        var gone = false
        for _ in 0..<20 where !gone {
            gone = panel?.isVisible == false
            if !gone { try? await Task.sleep(for: .milliseconds(50)) }
        }
        check(panel != nil && gone, "the panel is ordered out within 1 s")
        var settled = false
        for _ in 0..<20 where !settled {
            settled = (!NSApp.isActive || wasActive) && NSWorkspace.shared.frontmostApplication?.processIdentifier == front
            if !settled { try? await Task.sleep(for: .milliseconds(50)) }
        }
        check(!NSApp.isActive || wasActive, "the question left Ztickies inactive (NSApp.isActive \(NSApp.isActive); before it, \(wasActive))")
        check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
              "the frontmost app is the one before the question (pid \(front.map(String.init) ?? "none"))")
        return failures
    }

    /// The person's side: checks the capsule as it stands, then answers through the event queue. False: no answer
    /// could be sent.
    private static func answerQuestion(_ name: String, _ answer: QuestionAnswer, front: pid_t?, step: QuestionStep,
                                       question: KeptStickiesQuestion) -> Bool {
        func check(_ passed: Bool, _ message: String) { if !report(passed, "question, \(name): \(message)") { step.failures += 1 } }
        let panel = question.panel
        let layout = question.checkLayout
        let main = NSScreen.screens.first
        check(panel.isVisible, "the panel is visible")
        check(panel.screen.map(ScreenResolver.id(of:)) == main.map(ScreenResolver.id(of:)), "the panel is on the main display")
        // Within a point: the window server puts a window on whole pixels.
        let frame = panel.frame, expected = layout.window
        check(abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1
              && abs(frame.width - expected.width) <= 1 && abs(frame.height - expected.height) <= 1,
              "the panel's frame \(frame) is the layout's \(expected)")
        check(panel.level.rawValue > NSWindow.Level.statusBar.rawValue, "the panel's level \(panel.level.rawValue) is above .statusBar")
        check(panel.isKeyWindow, "the panel is the key window (a locked screen keeps it from that)")
        check(question.checkLine == "3 stickies were out on your screen.", "the line reads \(question.checkLine.debugDescription)")
        // The panel holds the keyboard, so AppKit calls Ztickies active while it waits; what a person sees is which
        // app is in front, with its menu bar. That must not change.
        let inFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
        check(inFront == front, "the app in front while the question waits (pid \(inFront.map(String.init) ?? "none")) is the one before it (pid \(front.map(String.init) ?? "none"))")
        // Drawn, not only laid out: a picture of the window's own view has the filled chip's colour in it.
        let frames = KeptStickiesQuestion.checkChipFrames
        if let view = panel.contentView, let chip = frames[KeptQuestionCapsule.bringBackTitle],
           let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / max(1, view.bounds.width)
            let alpha = picture.colorAt(x: Int((chip.minX + 5) * scale), y: Int(chip.midY * scale))?.alphaComponent ?? 0
            check(alpha > 0.5, String(format: "the capsule is drawn: the Bring back chip's fill has alpha %.2f", alpha))
        } else {
            check(false, "the capsule is drawn: the Bring back chip was laid out (\(frames.keys.sorted()))")
        }
        let event: [NSEvent]
        switch answer {
        case let .key(code, characters):
            event = [NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                      context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                      isARepeat: false, keyCode: code)].compactMap { $0 }
        case let .click(title):
            guard let chip = frames[title], let height = panel.contentView?.bounds.height else {
                check(false, "the \(title.debugDescription) chip was not drawn")
                return false
            }
            check(layout.local.insetBy(dx: -1, dy: -1).contains(chip),
                  "the \(title.debugDescription) chip \(chip) is inside the capsule \(layout.local)")
            // SwiftUI reports top-left coordinates; a window event's location is bottom-left.
            let point = CGPoint(x: chip.midX, y: height - chip.midY)
            event = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            }
        }
        guard !event.isEmpty else {
            check(false, "the answer's events could not be made")
            return false
        }
        // Through the application's event queue, which the question's wait reads, as the keyboard and mouse deliver them.
        step.answeredAt = CACurrentMediaTime()
        for item in event { NSApp.postEvent(item, atStart: false) }
        return true
    }

    private static func open(_ board: OverlayCoordinator) async throws {
        board.toggleSpread()
        try await wait("the board opens") { board.phase == .spread }
    }

    private static func close(_ board: OverlayCoordinator) async throws {
        board.checkEscape()
        try await wait("the board closes") { board.phase == .idle }
    }

    private static func requireNote(in store: NoteStore, named text: String) throws -> Note {
        guard let note = store.notes.values.first(where: { $0.plainText == text }) else { throw Failure("missing fixture \(text)") }
        return note
    }

    private static func requireSticky(_ note: UUID, in out: OutStickyController) throws -> OutStickies.Sticky {
        guard let sticky = out.checkStickies.first(where: { $0.note == note && $0.phase == .staying }) else {
            throw Failure("no staying sticky for the card")
        }
        return sticky
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message) }
    }

    private static func wait(_ message: String, tries: Int = 150, until ready: () -> Bool) async throws {
        for _ in 0..<tries {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(message)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
#endif
