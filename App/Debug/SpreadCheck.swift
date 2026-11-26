#if DEBUG
import AppKit
import os
import ZtickiesCore

/// An isolated M5 done check. Never opens the owner's development or release notes.
/// Launch with `-ZtickiesSpreadCheck 12` or `90`; quit and launch normally to return.
@MainActor
enum SpreadCheck {
    private static let log = Logger(subsystem: "org.ztickies.app.dev", category: "spread-check")

    private static var count: Int { UserDefaults.standard.integer(forKey: "ZtickiesSpreadCheck") }
    static var isRequested: Bool { count == 12 || count == 90 }
    private static var fixture: NoteStore?

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        // An argument-domain override lasts only for this test process. The shipped default stays 0.75.
        if UserDefaults.standard.double(forKey: "ZtickiesSpreadCheckSpeed") == 1 {
            MotionTuning.shared.spreadSpeed = 1
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M5-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        fixture = store
        // The film opens the first card in Focus; there it shows every kind of list, one of them wrapping.
        if UserDefaults.standard.bool(forKey: "ZtickiesFilmStills") {
            try fillForStills(store)
            return store
        }
        let lists = "Sample lists\n☑ milk\n☐ eggs, the large ones from the market stall by the old bridge, two boxes\n• bread\n• butter\n1. first\n2. second"
        for index in 1...count {
            let filmed = index == count && UserDefaults.standard.bool(forKey: "ZtickiesFilm")
            _ = try store.create(text: filmed ? lists : "Sample sticky \(index)\nThis is sample note \(index) from the isolated spread check.",
                                 color: NoteColor.allCases[(index - 1) % NoteColor.allCases.count])
        }
        log.notice("M5 isolated fixture: \(store.notes.count) notes; existing notes untouched")
        return store
    }

    /// Twelve made-up stickies that show what the design must handle: a title alone, long text that
    /// overflows, each kind of list, tags, a pinned sticky, and a right-to-left line. For the still pictures.
    private static func fillForStills(_ store: NoteStore) throws {
        let texts = [
            "Renew library card",
            "Trip to the coast\nFerry leaves 9:40, platform 2.\nPack: charger, rain jacket, the blue thermos.\n#travel",
            "Standup\n• API review moved to Thursday\n• Ship the export fix\n• Ask Dana about the icons\n#work",
            "Book list\nThe Overstory\nPiranesi\nA Gentleman in Moscow\n#reading",
            "Lentil soup\n1. Fry one onion and two carrots until soft.\n2. Add cumin, a spoon of tomato paste and 250 g red lentils.\n3. Pour in a litre of stock and simmer for 25 minutes.\n4. Blend half of it, add lemon, and salt to taste.\n5. Serve with bread and a little yoghurt on top.\n#food",
            "قائمة السوق\nحليب وخبز وزيتون",
            "Plumber\nTuesday after 3. Ask about the kitchen tap and the boiler service.\n#home",
            "Ideas for Sam's birthday\nA plant for the new flat, or the cooking class downtown.",
            "Talk outline\n1. Why notes get lost\n2. One place for small things\n3. Demo\n#work",
            "Garden\n☑ water the tomatoes\n☐ repot the basil\n☐ fix the gate latch\n#home",
            "Remember\nThe best ideas arrive in the shower; write them down before breakfast.",
            "Groceries\n☑ milk\n☑ eggs\n☐ olive oil, the large bottle\n☐ coffee beans\n• ask about the cheese\n#home",
        ]
        // Words set in each way a sticky can set them, so the pictures show them all.
        let set: [(String, [NSAttributedString.Key: Any])] = [
            ("9:40", [.font: PasteNormalizer.font(bold: true, italic: false)]),
            ("the blue thermos", [.font: PasteNormalizer.font(bold: false, italic: true)]),
            ("before breakfast", [.backgroundColor: NSColor.black]),
            ("the cooking class downtown", [.link: "https://example.com/class", .underlineStyle: NSUnderlineStyle.single.rawValue]),
            ("Thursday", [.underlineStyle: NSUnderlineStyle.single.rawValue]),
            ("the boiler service", [.strikethroughStyle: NSUnderlineStyle.single.rawValue]),
        ]
        for (index, text) in texts.enumerated() {
            let note = try store.create(text: text, color: NoteColor.allCases[index % NoteColor.allCases.count])
            let rich = NSMutableAttributedString(attributedString: try RTFCodec.decode(note.rtfData))
            var changed = false
            for (words, attributes) in set {
                let range = (rich.string as NSString).range(of: words)
                if range.location != NSNotFound { rich.addAttributes(attributes, range: range); changed = true }
            }
            if changed { try store.save(note.replacingRTF(RTFCodec.encode(PasteNormalizer.normalize(rich, dark: false)))) }
        }
        // The newest sticky is first in My order; pin the third one so the pin glyph shows.
        if let note = store.orderedNotes.dropFirst(2).first {
            var details = note.details
            details.pinned = true
            try store.saveDetails(id: note.id, details: details)
        }
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator) {
        guard isRequested, !UserDefaults.standard.bool(forKey: "ZtickiesFilm") else { return }
        FrameMeter.shared.onReport = { report in reportLine(report.text); reportLine("gaps: " + report.gaps) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            await measureOpening(coordinator)
            if UserDefaults.standard.bool(forKey: "ZtickiesSpreadCheckSwitch") {
                await checkScreenSwitch(coordinator)
                NSApp.terminate(nil)
                return
            }
            if UserDefaults.standard.bool(forKey: "ZtickiesSpreadCheckReopen") {
                for cycle in 1...3 {
                    guard let view = spreadView(coordinator), let scroll = scrollView(in: view),
                          let document = scroll.documentView else { reportLine("FAIL: no native scroll view"); break }
                    let bottom = max(0, document.bounds.height - scroll.contentView.bounds.height)
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try? await Task.sleep(for: .milliseconds(200))
                    reportLine("cycle \(cycle) before close: native=\(scroll.contentView.bounds.minY), model=\(coordinator.checkSpreadModel?.scrollOffset ?? -1)")
                    coordinator.toggleSpread()
                    guard await wait(coordinator, for: .idle) else { break }
                    await measureOpening(coordinator)
                    guard let reopenedView = spreadView(coordinator), let reopened = scrollView(in: reopenedView),
                          let model = coordinator.checkSpreadModel else { reportLine("FAIL: no reopened spread"); break }
                    let top = reopened.contentView.bounds.minY
                    let passed = abs(top) < 1 && abs(model.scrollOffset) < 1 && model.renderedIndices.first == 0
                    reportLine("\(passed ? "PASS" : "FAIL") reopen \(cycle): native=\(top), model=\(model.scrollOffset), first rendered=\(model.renderedIndices.first ?? -1)")
                    guard passed else { break }
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// `-ZtickiesSpreadCheck 12 -ZtickiesSpreadCheckSwitch YES`: the spread moves to another screen. This Mac
    /// may have one screen, so two parts of it stand in for two screens, each with its own window (see
    /// `SpreadWindowController.checkFrame`). What a second monitor adds (its own scale, notch and position)
    /// is not covered.
    private static func checkScreenSwitch(_ coordinator: OverlayCoordinator) async {
        guard let store = fixture, let screen = NSScreen.main, let first = coordinator.checkSpreadPanel,
              let card = coordinator.checkSpreadModel?.cards.first else { reportLine("FAIL: switch check has no spread"); return }
        var failed = false
        func check(_ passed: Bool, _ what: String) {
            if !passed { failed = true }
            reportLine("\(passed ? "PASS" : "FAIL") switch: \(what)")
        }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func disk() -> String {
            guard let fresh = try? NoteStore(layout: store.layout), (try? fresh.load()) != nil,
                  let id = UUID(uuidString: card.id) else { return "" }
            return fresh.notes[id]?.plainText ?? ""
        }
        let fade = Motion.seconds(Motion.values.screenSwitchFade)
        let whole = screen.frame
        let left = CGRect(x: whole.minX, y: whole.minY, width: (whole.width / 2).rounded(), height: whole.height)
        let right = CGRect(x: left.maxX, y: whole.minY, width: whole.width - left.width, height: whole.height)

        // 1. Words typed in Focus, then the spread moves: the words are saved and the old window fades.
        coordinator.checkFocus(0)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let focus = coordinator.checkSpreadModel?.focus, !focus.isAnimating,
               let editor = coordinator.checkEditor, editor.window?.firstResponder === editor { break }
            await pause(0.01)
        }
        guard let editor = coordinator.checkEditor else { reportLine("FAIL: switch: no editor"); return }
        let typed = "Typed before the move. "
        editor.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
        let start = ProcessInfo.processInfo.systemUptime
        coordinator.checkMoveSpread(to: left)
        let took = ProcessInfo.processInfo.systemUptime - start
        guard let second = coordinator.checkSpreadPanel else { reportLine("FAIL: switch: no new window"); return }
        check(second !== first && second.isVisible && second.isKeyWindow,
              String(format: "the new screen's window is shown and has the keyboard at once (%.3f s for the call)", took))
        check(first.isVisible, "the old window is still on screen as the fade starts")
        check(disk().hasPrefix(typed), "the words typed before the move are on disk")
        // The old window's opacity, read every 20 ms until it is gone.
        var alphas: [CGFloat] = []
        let fadeEnd = ProcessInfo.processInfo.systemUptime + fade + 0.15
        while ProcessInfo.processInfo.systemUptime < fadeEnd {
            alphas.append(first.isVisible ? first.alphaValue : -1)
            await pause(0.02)
        }
        reportLine("switch: old window opacity every 20 ms (-1: gone): " + alphas.map { String(format: "%.2f", $0) }.joined(separator: " "))
        check(alphas.contains { $0 > 0 && $0 < 1 }, "the old window fades through partial opacity, not a cut")
        check(!first.isVisible, "the old window is gone after the fade")
        check(coordinator.checkVisibleSpreadWindows.map(ObjectIdentifier.init) == [ObjectIdentifier(second)],
              "exactly one spread window is on screen")

        // 2. A second move during the fade, back to the window that is fading.
        coordinator.checkMoveSpread(to: right)
        guard let third = coordinator.checkSpreadPanel else { return }
        await pause(fade / 3)
        coordinator.checkMoveSpread(to: left)
        check(coordinator.checkSpreadPanel === second, "going back reuses that screen's window, not a new one")
        await pause(fade + 0.15)
        let shown = coordinator.checkVisibleSpreadWindows
        check(shown.count == 1 && shown.first === second && second.alphaValue == 1 && !second.ignoresMouseEvents,
              "back during the fade: one window, fully shown, taking clicks (seen \(shown.count), alpha \(second.alphaValue))")
        check(!third.isVisible, "the window left during the fade is gone")

        // 3. A second move during the fade, on to a third screen.
        coordinator.checkMoveSpread(to: right)
        await pause(fade / 3)
        coordinator.checkMoveSpread(to: nil)
        await pause(fade + 0.15)
        let last = coordinator.checkVisibleSpreadWindows
        check(last.count == 1 && last.first === first && first.alphaValue == 1,
              "on to a third screen during the fade: only that screen's window is on screen (seen \(last.count))")
        coordinator.close()
        reportLine(failed ? "FAIL screen switch" : "PASS screen switch")
    }

    private static func measureOpening(_ coordinator: OverlayCoordinator) async {
        let start = ProcessInfo.processInfo.systemUptime
        coordinator.toggleSpread()
        guard await wait(coordinator, for: .spread) else { return }
        let seconds = ProcessInfo.processInfo.systemUptime - start
        reportLine(String(format: "opening complete: %d notes, speed %.2f, %.3f s", count,
                          MotionTuning.shared.spreadSpeed, seconds))
    }

    private static func wait(_ coordinator: OverlayCoordinator, for phase: PanelState.Phase) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while coordinator.phase != phase && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let passed = coordinator.phase == phase
        if !passed { reportLine("FAIL: timed out waiting for \(phase)") }
        return passed
    }

    private static func spreadView(_ coordinator: OverlayCoordinator) -> NSView? {
        coordinator.filmWindows.first { $0.title == "Ztickies Spread" }?.contentView
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private static func reportLine(_ line: String) {
        log.notice("M5 \(line, privacy: .public)")
        FileHandle.standardError.write(Data("ZtickiesSpreadCheck \(line)\n".utf8))
    }
}
#endif
