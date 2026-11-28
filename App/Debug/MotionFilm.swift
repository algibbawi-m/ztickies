#if DEBUG
import AppKit
import QuartzCore
import SwiftUI
import ZtickiesCore

/// Debug-only motion film, started with the launch option `-ZtickiesFilm YES` (scripts/film.sh).
///
/// Each animation plays slowed down (`-ZtickiesFilmSlowdown`, default 6) in invisible windows. The film
/// photographs the windows' own views as often as it can, then writes, per scene, into `ZtickiesFilm` in the
/// app's temporary folder (the sandbox allows no other place; scripts/film.sh copies it out):
/// - `<scene>-sheet.png`: frames at fixed steps of design time, as a contact sheet;
/// - `<scene>-graph.png`: position, size and opacity measured from the frames' pixels;
/// - `<scene>.csv`: the same measurements;
/// - with `-ZtickiesFilmFrames YES`, `<scene>-frames/`: each tile of the sheet as its own picture, and `frames.json`.
/// `-ZtickiesFilmGroups <list>` films only the named groups (`FilmGroup`).
/// Liquid Glass and the behind-window blur are drawn by the window server, so a view photograph cannot hold
/// them: the film uses the plain surface. Shapes, positions, sizes, opacities and timing are the real ones.
@MainActor
enum MotionFilm {
    static func runIfRequested(_ coordinator: OverlayCoordinator, dictation: DictationController) {
        guard UserDefaults.standard.bool(forKey: "ZtickiesFilm") else { return }
        let slowdown = UserDefaults.standard.double(forKey: "ZtickiesFilmSlowdown")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("ZtickiesFilm", isDirectory: true)
        Task { @MainActor in
            try? FileManager.default.removeItem(at: out)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            Director.report("folder \(out.path)")
            await Director(coordinator: coordinator, dictation: dictation, out: out,
                           slowdown: slowdown > 0 ? slowdown : 6).run()
            NSApp.terminate(nil)
        }
    }
}

@MainActor
private struct Director {
    let coordinator: OverlayCoordinator
    let dictation: DictationController
    let out: URL
    let slowdown: Double

    func run() async {
        let tuning = MotionTuning.shared
        tuning.surface = .plain
        // `-ZtickiesFilmNearFirst YES` films the deal the older way, row by row from the nearest card.
        if UserDefaults.standard.bool(forKey: "ZtickiesFilmNearFirst") { tuning.dealFarFirst = false }
        // `-ZtickiesFilmReduced YES` films everything as Reduce Motion shows it: no travel, only fades.
        if UserDefaults.standard.bool(forKey: "ZtickiesFilmReduced") { tuning.reduceMotionOverride = true }
        // Light appearance: the sheets read better, and the plain colours stay apart for the measurements.
        NSApp.appearance = NSAppearance(named: .aqua)
        coordinator.filmBegin()
        coordinator.prewarmSpread()
        try? await Task.sleep(for: .seconds(1))
        coordinator.filmBegin()
        // The out stickies' panels and flights are drawn but transparent, like every other window of the film.
        dictation.out.filming = true
        // `-ZtickiesFilmStills YES -ZtickiesSpreadCheck 12`: still pictures of each surface, light and dark, at
        // full size, in place of the film. This is how the look is judged without a person at the screen.
        if UserDefaults.standard.bool(forKey: "ZtickiesFilmStills") {
            await stills()
            coordinator.filmEnd()
            dictation.out.filming = false
            return
        }
        // `-ZtickiesFilmGroups basics,keep`: only the named groups, still in the film's own order. With no option
        // every group runs, as before. A name the film does not know stops the film before anything is filmed.
        let chosen: Set<FilmGroup>?
        if let list = UserDefaults.standard.string(forKey: "ZtickiesFilmGroups") {
            var named = Set<FilmGroup>()
            for name in list.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !name.isEmpty {
                guard let group = FilmGroup(rawValue: name) else {
                    Self.report("unknown group \(name)")
                    coordinator.filmEnd()
                    dictation.out.filming = false
                    return
                }
                named.insert(group)
            }
            chosen = named
        } else {
            chosen = nil
        }
        // A group chosen alone gets the state it needs at its start (`prepare`); in the whole film it starts from
        // where the group before it left off, as it always has.
        let alone = chosen != nil
        func wants(_ group: FilmGroup) -> Bool {
            guard chosen?.contains(group) ?? true else { return false }
            if group.needsStoredNotes, !SpreadCheck.isRequested {
                if alone { Self.report("group \(group.rawValue) needs -ZtickiesSpreadCheck 12") }
                return false
            }
            return true
        }
        tuning.filmSlowdown = slowdown
        if wants(.basics) { await basicsScenes() }
        if wants(.dictation) {
            if alone { await prepare(open: false) }
            await dictationScenes()
        }
        if wants(.out) {
            if alone { await prepare(open: false) }
            await outScenes()
        }
        // 6 to 10. Starts from the board as the out scenes leave it (closed); alone, from the open board.
        // Leaves the board open, out of Focus, with the first card deleted and the last pinned.
        if wants(.focus) {
            if alone { await prepare(open: true) }
            await focusScenes()
        }
        // 11 and 12. Needs the open board with eight cards or more, out of Focus. Leaves it open, light.
        if wants(.drag) {
            if alone { await prepare(open: true) }
            await dragScenes()
        }
        // 13. Closes the board itself and opens the peek. Leaves the open board with the third sticky in Focus.
        if wants(.peek) { await peekScenes() }
        // 17. Needs the open board with four cards or more; closes Focus itself. Leaves the board open.
        if wants(.board) {
            if alone { await prepare(open: true) }
            await boardScenes()
        }
        // 18 to 24: each closes the board and makes its own stickies and boards at its start, and leaves the board
        // closed.
        if wants(.workspace) { await workspaceScenes() }
        if wants(.reminder) { await reminderScenes() }
        if wants(.done) { await doneScenes() }
        if wants(.keep) { await keepScenes() }
        // 25. The tutorial's More to try: its own card in its own invisible window; the board is not used.
        if wants(.tutorial) { await tutorialScenes() }
        tuning.filmSlowdown = 1
        coordinator.filmEnd()
        dictation.out.filming = false
    }

    /// A group chosen alone: Focus left, the board closed and settled at normal speed, light appearance; then, with
    /// `open`, the board opened from the shortcut and its deal ended.
    private func prepare(open: Bool) async {
        let tuning = MotionTuning.shared
        tuning.filmSlowdown = 1
        NSApp.appearance = NSAppearance(named: .aqua)
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        if open {
            coordinator.filmShortcut()
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        tuning.filmSlowdown = slowdown
    }

    /// 1 to 5. Starts from the closed board (the film's start) and leaves it closed.
    private func basicsScenes() async {
        let v = Motion.values
        let hover = Motion.hoverDelay

        // 1. The drop: the hover swell, then the drip and bloom into the shelf.
        await film(FilmScene(name: "1-drop", region: .peek, duration: hover + 0.75, step: 0.025,
                         actions: [(0, coordinator.filmGather), (hover, coordinator.filmTrigger)],
                         markers: [(0, "hover"), (hover, "drop starts"),
                                   (hover + v.gravityDuration, "drip ends")]))
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        // 1a. The same drop, close up and four times larger: the swell, the neck, the break and the stub.
        await film(FilmScene(name: "1a-drop-close", region: .drop, duration: hover + 0.34, step: 0.0125,
                         actions: [(0, coordinator.filmGather), (hover, coordinator.filmTrigger)],
                         markers: [(0, "hover"), (hover, "wait ends")], sheetOnly: true))
        // 1b. The pointer leaves before the drop lets go: the water goes back to the bead.
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        await film(FilmScene(name: "1b-drop-cancel", region: .drop, duration: hover + 0.3, step: 0.025,
                         actions: [(0, coordinator.filmGather), (hover * 0.9, coordinator.filmLeave)],
                         markers: [(0, "hover"), (hover * 0.9, "pointer leaves")], sheetOnly: true))
        await openPeekInstantly()
        // 2. The rise: the pointer leaves and the shelf goes back up into the edge.
        await film(FilmScene(name: "2-rise", region: .peek, duration: 0.5, step: 0.02,
                         actions: [(0, coordinator.filmEscape)], markers: [(0, "pointer leaves")]))
        // 3a. The hand-over, close up: the peek's shelf must turn into the spread's shoe without a jump.
        await openPeekInstantly()
        await film(FilmScene(name: "3a-hand-over", region: .peek, duration: 0.16, step: 0.01,
                         actions: [(0, coordinator.filmClickPeek)], markers: [(0, "click")]))
        // 3. The deal from the peek: the shelf becomes the shoe and the cards fly out.
        await openPeekInstantly()
        await film(FilmScene(name: "3-deal", region: .screen, duration: 1.3, step: 0.05,
                         actions: [(0, coordinator.filmClickPeek)], markers: [(0, "click")]))
        // 4. The collect: the cards fly back, the shoe rises into the edge.
        await film(FilmScene(name: "4-collect", region: .screen, duration: 0.8, step: 0.04,
                         actions: [(0, coordinator.filmEscape)], markers: [(0, "Escape")]))
        // 4a and 5a. Close up at the edge: the shortcut's drop leaves, and the collect's drop returns.
        await film(FilmScene(name: "5a-shortcut-close", region: .drop, duration: 0.4, step: 0.0125,
                         actions: [(0, coordinator.filmShortcut)], markers: [(0, "shortcut")], sheetOnly: true))
        coordinator.filmFinishNow()
        await film(FilmScene(name: "4a-collect-close", region: .drop, duration: 0.9, step: 0.025,
                         actions: [(0, coordinator.filmEscape)], markers: [(0, "Escape")], sheetOnly: true, settles: true))
        // 5. The deal from the shortcut: the bulb falls straight into the shoe.
        await film(FilmScene(name: "5-shortcut-deal", region: .screen, duration: 1.3, step: 0.05,
                         actions: [(0, coordinator.filmShortcut)], markers: [(0, "shortcut")]))
        coordinator.filmFinishNow()
        coordinator.filmEscape()
        coordinator.filmFinishNow()
    }

    /// 6 to 10. Focus needs stored notes (the fake deck has no text to edit): pass -ZtickiesSpreadCheck 12.
    /// The card's picture grows to the editor's place and cross-fades to the live text view, then goes back.
    private func focusScenes() async {
        await film(FilmScene(name: "6-focus", region: .screen, duration: 0.6, step: 0.03,
                         actions: [(0, { coordinator.checkFocus(0) })], markers: [(0, "click")], sheetOnly: true))
        // 6a. Ctrl-Tab: the open sticky slides aside and fades, the next comes in from the other side.
        await film(FilmScene(name: "6a-next-sticky", region: .screen, duration: 0.36, step: 0.02,
                         actions: [(0, coordinator.checkStep)], markers: [(0, "Ctrl-Tab")], sheetOnly: true))
        await film(FilmScene(name: "7-focus-return", region: .screen, duration: 0.5, step: 0.03,
                         actions: [(0, coordinator.checkEscape)], markers: [(0, "Escape")], sheetOnly: true))
        // 8 to 10. Card actions: a new sticky comes out of the shoe into Focus; a pinned card moves to the
        // front while the others make room; a deleted card goes and "Done · Undo" shows.
        await film(FilmScene(name: "8-new-sticky", region: .screen, duration: 0.6, step: 0.03,
                         actions: [(0, coordinator.checkNewCard)], markers: [(0, "+")], sheetOnly: true))
        coordinator.checkEscape() // left empty, so it is discarded
        await film(FilmScene(name: "9-pin", region: .screen, duration: 0.5, step: 0.03,
                         actions: [(0, {
                             if let last = coordinator.checkSpreadModel?.cards.last { coordinator.checkPerform(.togglePin, on: last.id) }
                         })], markers: [(0, "pin the last card")], sheetOnly: true))
        await film(FilmScene(name: "10-delete", region: .screen, duration: 0.4, step: 0.03,
                         actions: [(0, {
                             if let first = coordinator.checkSpreadModel?.cards.first { coordinator.checkPerform(.markDone, on: first.id) }
                         })], markers: [(0, "delete the first card")], sheetOnly: true))
    }

    /// 13. From the peek: a click on a mini opens the spread with that sticky going straight into Focus while the
    /// others are dealt.
    private func peekScenes() async {
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        await openPeekInstantly()
        await film(FilmScene(name: "13-mini-to-focus", region: .screen, duration: 1.4, step: 0.07,
                         actions: [(0, {
                             guard let peek = coordinator.checkPeek, peek.model.cards.count > 2 else { return }
                             peek.onOpenSpread?(.card(peek.model.cards[2].id))
                         })], markers: [(0, "click the third mini")], sheetOnly: true))
    }

    /// The film's groups, in the film's order (`-ZtickiesFilmGroups`). 17 is a dictation on the open board, 18
    /// switching workspaces, 19 Remind Me…, 20 and 21 Done, 22 to 24 Keep on Screen.
    private enum FilmGroup: String {
        case basics, dictation, out, focus, drag, peek, board, workspace, reminder, done, keep, tutorial

        /// The groups from Focus on film stored notes: they run only with `-ZtickiesSpreadCheck 12`.
        var needsStoredNotes: Bool {
            switch self {
            case .basics, .dictation, .out, .tutorial: return false
            default: return true
            }
        }
    }

    private func stills() async {
        // `-ZtickiesFilmStillsOnly <group>`: only one block's stills, for a quick look at that block.
        // Groups: `keep` (Keep on Screen), `search` (search marks) and `tutorial` (the tutorial's More to try).
        // Only alone, not in the run of all stills: `appearance` (Settings' Appearance tab), `tutorialbackdrop`
        // (the tutorial's make step with its backdrop controls), `overlap` (stickies placed freely on the board) and
        // `formatbar` (a floating sticky's editor and its format bar at five places on the screen).
        switch UserDefaults.standard.string(forKey: "ZtickiesFilmStillsOnly") {
        case "keep": await keepStills(); return
        case "search": await searchStills(); return
        case "tutorial": await tutorialStills(); return
        case "appearance": await appearanceStills(); return
        case "tutorialbackdrop": await tutorialBackdropStills(); return
        case "overlap": await overlapStills(); return
        case "formatbar": await formatBarStills(); return
        case let other?: Self.report("stills: no group named \(other)"); return
        case nil: break
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            still("peek-\(name)", region: .peek, scale: 2)
            coordinator.filmClickPeek()
            // The spread's model exists a moment after the click; finishing before then would do nothing.
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
            still("spread-\(name)", region: .screen, scale: 1)
            if let model = coordinator.checkSpreadModel, !model.cards.isEmpty {
                model.hoveredID = model.cards[min(1, model.cards.count - 1)].id
                try? await Task.sleep(for: .seconds(0.5))
                still("hover-\(name)", region: .screen, scale: 1)
                model.hoveredID = nil
                // The card the arrow keys chose, with its ring (DESIGN.md 7.5).
                model.selectedID = model.cards[min(2, model.cards.count - 1)].id
                try? await Task.sleep(for: .seconds(0.3))
                still("selected-\(name)", region: .screen, scale: 1)
                model.selectedID = nil
            }
            coordinator.checkFocus(min(1, (coordinator.checkSpreadModel?.cards.count ?? 1) - 1))
            try? await Task.sleep(for: .seconds(1.2))
            still("focus-\(name)", region: .screen, scale: 1)
            coordinator.checkEscape()
            try? await Task.sleep(for: .seconds(0.8))
            if let first = coordinator.checkSpreadModel?.cards.first {
                coordinator.checkPerform(.markDone, on: first.id)
                try? await Task.sleep(for: .seconds(0.8))
                still("toast-\(name)", region: .screen, scale: 1)
                _ = coordinator.checkUndoToast()
            }
            try? await Task.sleep(for: .seconds(0.5))
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
            await outStills(name)
        }
        await boardStills()
        await reminderStills()
        await doneStills()
        await keepStills()
        await searchStills()
        await tutorialStills()
    }

    // MARK: The tutorial's More to try (visual pass block 7)

    /// A tutorial card as the first launch (or a replay) shows it, with dictation taught, after `events`.
    private func tutorialModel(replay: Bool = false, microphone: DictationFlow.Microphone = .granted,
                               _ events: [TutorialGuide.Event]) -> TutorialModel {
        let model = TutorialModel(replay: replay, hover: true, shortcut: "⌃⌥Z", doubleTap: true, loginItem: false,
                                  dictation: .hold(.control), microphone: microphone)
        events.forEach { model.guide.handle($0) }
        model.madePractice = events.contains(.focusBegan(new: true))
        model.shown = true
        return model
    }

    /// The six steps, as a person does them; the shortcut opens the board again.
    private static let tutorialSix: [TutorialGuide.Event] = [.surface(.spread), .focusBegan(new: true),
                                                             .focusEnded(wrote: true), .surface(.none), .dictated,
                                                             .shortcutUsed, .surface(.spread)]

    /// The card at twice size on the film's backdrop colour, and its own height in points.
    private func tutorialStill(_ name: String, _ model: TutorialModel, dark: Bool) {
        let scheme: ColorScheme = dark ? .dark : .light
        let card = TutorialCard(model: model)
            .padding(Theme.tutorialMargin)
            .background(dark ? Color(white: 0.16) : Color(white: 0.82))
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            Self.report("still \(name): could not draw the card")
            return
        }
        try? png.write(to: out.appendingPathComponent("\(name).png"))
        let height = CGFloat(image.height) / 2 - 2 * Theme.tutorialMargin
        Self.report(String(format: "still %@: card %.0f × %.0f pt", name, Theme.tutorialWidth, height))
    }

    /// The tutorial's More to try, light, dark and with Increase Contrast: the third step on screen; the six steps
    /// just done (folded into "The basics", the five rows open, the login switch); Boards at its second stage with
    /// Done ticked; all five ticked; the board closed with a row still to try; and a replay just started, the five
    /// rows under the six steps. Then the part of Settings that holds Replay Tutorial. Drawn from the card's own view.
    private func tutorialStills() async {
        let six = Self.tutorialSix
        let note = UUID()
        let all: [TutorialGuide.Event] = [.boardMade, .boardOpened, .tagWritten, .tagFiltered, .markedDone,
                                          .pinnedToScreen(note), .putAwayFromScreen(note), .surface(.none),
                                          .newStickyAtPointer(note), .floatingStickyTyped(note), .surface(.spread)]
        let pictures: [(String, Bool, [TutorialGuide.Event])] = [
            ("tutorial-core", false, [.surface(.spread), .focusBegan(new: true)]),
            ("tutorial-done", false, six),
            ("tutorial-more", false, six + [.boardMade, .markedDone]),
            ("tutorial-all", false, six + all),
            ("tutorial-closed", false, six + [.markedDone, .surface(.none)]),
            ("tutorial-replay", true, []),
            // The replay's tallest moments: the dictation step with its longest hint and Skip this step, and the
            // last step with its switch. The card's window must hold them (`Theme.tutorialHeightRoom`).
            ("tutorial-replay-dictate", true, Array(six.prefix(4))),
            ("tutorial-replay-shortcut", true, Array(six.prefix(5))),
            // The tallest card of all: the last page with the Mac's refusal of the login item under the switch.
            ("tutorial-done-refused", false, six + all),
            ("tutorial-replay-done-refused", true, six + all),
        ]
        // Increase Contrast is read from the launch options (`Theme.increasedContrast`): set in memory only.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        for (look, dark, contrast) in [("light", false, false), ("dark", true, false), ("contrast-light", false, true)] {
            var withContrast = arguments
            withContrast["ZtickiesFilmContrast"] = contrast
            UserDefaults.standard.setVolatileDomain(withContrast, forName: UserDefaults.argumentDomain)
            for (name, replay, events) in pictures where !contrast || name == "tutorial-more" || name == "tutorial-replay" {
                let microphone: DictationFlow.Microphone = name.hasSuffix("dictate") ? .notAsked : .granted
                let model = tutorialModel(replay: replay, microphone: microphone, events)
                if name.hasSuffix("refused") {
                    model.login.set(false)
                    model.loginNote = LoginItem.approvalNote
                }
                tutorialStill("\(name)-\(look)", model, dark: dark)
            }
        }
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        await settingsReplayStills()
    }

    /// The Settings view that holds Replay Tutorial, light and dark, in an invisible window of its own. Settings is
    /// only drawn: its actions do nothing here.
    private func settingsReplayStills() async {
        guard let screen = NSScreen.main else { return }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            let host = NSHostingController(rootView: SettingsView(model: SettingsModel(), actions: SettingsActions()))
            host.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled]
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.setFrameOrigin(CGPoint(x: screen.frame.midX - window.frame.width / 2,
                                          y: screen.frame.midY - window.frame.height / 2))
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(0.6))
            still("settings-replay-\(name)", region: .crop(window.contentRect(forFrameRect: window.frame)), scale: 2,
                  windows: [window])
            window.close()
        }
        NSApp.appearance = NSAppearance(named: .aqua)
    }

    /// Settings with "Show advanced settings" on, open on Appearance, light and dark, in an invisible window of its
    /// own (the slider and the colour well are native controls: only a window draws them). Then the same with a
    /// custom tint and the frosting at full. The film keeps every choice in memory (`Preferences.isolated`); the
    /// earlier values are put back afterwards.
    private func appearanceStills() async {
        guard let screen = NSScreen.main else { return }
        let advanced = Preferences.advancedSettings
        let tint = Preferences.backdropTint
        let frosting = Preferences.backdropFrosting
        defer {
            Preferences.advancedSettings = advanced
            Preferences.backdropTint = tint
            Preferences.backdropFrosting = frosting
            NSApp.appearance = NSAppearance(named: .aqua)
        }
        Preferences.advancedSettings = true
        for (variant, custom) in [("appearance", false), ("appearance-tinted", true)] {
            Preferences.backdropTint = custom ? 0x4F7FD9 : tint
            Preferences.backdropFrosting = custom ? 1 : frosting
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                let host = NSHostingController(rootView: SettingsView(model: SettingsModel(), actions: SettingsActions(),
                                                                      page: .appearance))
                host.sizingOptions = .preferredContentSize
                let window = NSWindow(contentViewController: host)
                window.styleMask = [.titled]
                window.isReleasedWhenClosed = false
                window.alphaValue = 0
                window.ignoresMouseEvents = true
                window.setFrameOrigin(CGPoint(x: screen.frame.midX - window.frame.width / 2,
                                              y: screen.frame.midY - window.frame.height / 2))
                window.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(0.8))
                let content = window.contentRect(forFrameRect: window.frame)
                still("\(variant)-\(name)", region: .crop(content), scale: 2, windows: [window])
                Self.report(String(format: "still %@-%@: content %.0f × %.0f pt, screen %.0f × %.0f pt", variant, name,
                                   content.width, content.height, screen.frame.width, screen.frame.height))
                window.close()
            }
        }
    }

    /// The tutorial card at its second step (make) with the board open and its backdrop controls showing, light and
    /// dark, in an invisible panel of its own (the slider and the colour well are native controls). Nothing is
    /// previewed on a board: the card's `onBackdropChange` stays empty.
    private func tutorialBackdropStills() async {
        guard let screen = NSScreen.main else { return }
        for (name, dark) in [("light", false), ("dark", true)] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let model = tutorialModel([.surface(.spread)])
            model.showsBackdropControls = true
            if model.guide.current != .make { Self.report("tutorial-backdrop-\(name): the card is not at its make step") }
            let card = TutorialCard(model: model)
                .padding(Theme.tutorialMargin)
                .background(dark ? Color(white: 0.16) : Color(white: 0.82))
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: card)
            let size = host.fittingSize
            let frame = CGRect(x: screen.visibleFrame.maxX - size.width, y: screen.visibleFrame.minY,
                               width: size.width, height: size.height)
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                                defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.contentView = host
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(0.8))
            still("tutorial-backdrop-\(name)", region: .crop(panel.frame), scale: 2, windows: [panel])
            Self.report(String(format: "still tutorial-backdrop-%@: card %.0f × %.0f pt", name,
                               size.width - 2 * Theme.tutorialMargin, size.height - 2 * Theme.tutorialMargin))
            panel.close()
        }
        NSApp.appearance = NSAppearance(named: .aqua)
    }

    /// The open board (Main, My Order, the twelve made-up stickies) with its first three stickies given saved free
    /// places so that they partly overlap, layers 1 to 3: light, dark, and light with the pointer on the lowest. Each
    /// as the whole screen and, at twice size, the three stickies close up. The saved places are put back exactly.
    private func overlapStills() async {
        guard let screen = NSScreen.main else { return }
        let saved = Preferences.boardPositions
        defer { Preferences.boardPositions = saved }
        let main = NoteBoard.mainID
        func open() async {
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            coordinator.checkBoardCommand(.select(main))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        func close() async {
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        await open()
        guard let model = coordinator.checkSpreadModel, model.cards.count >= 3 else {
            Self.report("overlap stills: fewer than three stickies on the board")
            await close()
            return
        }
        // A placed sticky leaves its grid place empty. The three are the stickies of the second-last row that stand
        // over the last row's empty places: their own places and the empty ones under them make a block two rows
        // tall, and the three overlap inside it, clear of the grid's other stickies.
        let layout = model.layout, side = layout.side, columns = layout.columns, count = model.cards.count
        let lastRow = count % columns
        guard count > columns, lastRow > 0, columns - lastRow >= 3 else {
            Self.report("overlap stills: no free block of three places under the grid (\(count) stickies, \(columns) columns)")
            await close()
            return
        }
        let first = count - columns
        let ids = (first..<first + 3).compactMap { UUID(uuidString: model.cards[$0].id) }
        guard ids.count == 3 else {
            Self.report("overlap stills: the stickies have no ids")
            await close()
            return
        }
        let left = layout.slots[first], right = layout.slots[count - lastRow - 1]
        let pitch = layout.slots[columns].minY - layout.slots[0].minY
        let block = CGRect(x: left.minX, y: left.minY, width: right.maxX - left.minX, height: pitch + side)
        // The three span 1.05 sides right of A and 0.5 left; 1.3 sides under A and 0.5 above.
        let a = CGPoint(x: block.midX - side * 1.55 / 2 + side * 0.5, y: block.midY - side * 1.8 / 2 + side * 0.5)
        let b = CGPoint(x: a.x + side * 0.55, y: a.y + side * 0.35)
        let c = CGPoint(x: b.x - side * 0.5, y: b.y + side * 0.45)
        await close()
        var positions = saved
        for (layer, (id, center)) in zip(ids, [a, b, c]).enumerated() {
            positions[main, default: [:]][id] = BoardPosition(center: center, canvasWidth: model.screenSize.width,
                                                              layer: layer + 1)
        }
        Preferences.boardPositions = positions
        Self.report(String(format: "overlap: side %.0f pt, centres A (%.0f, %.0f) B (%.0f, %.0f) C (%.0f, %.0f)",
                           side, a.x, a.y, b.x, b.y, c.x, c.y))
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await open()
            guard let model = coordinator.checkSpreadModel else {
                Self.report("overlap-\(name): the board did not open")
                return
            }
            let indices = ids.compactMap { id in model.cards.firstIndex { $0.id == id.uuidString } }
            guard indices.count == 3, indices.allSatisfy({ model.cards[$0].boardPosition != nil }) else {
                Self.report("overlap-\(name): the three stickies are not at their saved places")
                await close()
                return
            }
            let union = indices.map { model.layout.slots[$0] }.reduce(CGRect.null) { $0.union($1) }
                .insetBy(dx: -60, dy: -60)
            let top = union.minY - model.scrollOffset
            let crop = CGRect(x: screen.frame.minX + union.minX, y: screen.frame.maxY - top - union.height,
                              width: union.width, height: union.height).intersection(screen.frame).integral
            var shots = [("overlap-\(name)", nil as String?)]
            if name == "light" { shots.append(("overlap-hover-\(name)", model.cards[indices[0]].id)) }
            for (picture, hovered) in shots {
                model.hoveredID = hovered
                try? await Task.sleep(for: .seconds(0.6))
                still(picture, region: .screen, scale: 1)
                still("\(picture)-close", region: .crop(crop), scale: 2)
            }
            model.hoveredID = nil
            await close()
        }
        NSApp.appearance = NSAppearance(named: .aqua)
    }

    /// One floating sticky (Keep on Screen from the board) in its editor with its format bar, at five places on the
    /// main screen: light at each, dark at the middle and the bottom, and the plain surface (what Reduce Transparency
    /// shows) at the middle and the bottom. The sticky is carried by its top margin, as a hand would, and the editor
    /// opened from its actions; while filming the editor takes no keyboard and every panel is transparent. Nothing
    /// is typed. The sticky is put away at the end.
    private func formatBarStills() async {
        guard let screen = NSScreen.main else { return }
        let tuning = MotionTuning.shared
        let surface = tuning.surface
        let stage = OutStage(dictation: dictation, coordinator: coordinator, screen: screen, slowdown: 1)
        let out = dictation.out
        stage.begin()
        NSApp.appearance = NSAppearance(named: .aqua)
        coordinator.filmBegin()
        coordinator.prewarmSpread()
        try? await Task.sleep(for: .seconds(0.8))
        await openPeekInstantly()
        coordinator.filmClickPeek()
        try? await Task.sleep(for: .seconds(0.3))
        coordinator.filmFinishNow()
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.8))
        guard let card = coordinator.checkSpreadModel?.cards.first, let note = UUID(uuidString: card.id) else {
            Self.report("formatbar stills: no sticky on the board")
            await stage.end()
            return
        }
        let textBefore = coordinator.dictatedNote(note)?.plainText
        coordinator.checkPerform(.keepOnScreen, on: card.id)
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.8))
        out.finishFlights()
        guard let id = out.checkStickies.first(where: { $0.note == note })?.id else {
            Self.report("formatbar stills: Keep on Screen made no sticky")
            await stage.end()
            return
        }
        let visible = screen.visibleFrame
        func paper() -> CGRect? { stage.part(id) { $0.paper } }
        /// Carries the sticky by its top margin so that its paper's frame moves by `by(paper)`, then lets go: a
        /// staying sticky settles inside the screen's margin, as on release.
        func carry(_ by: (CGRect) -> CGVector) async {
            guard let start = paper() else { return }
            let delta = by(start)
            let from = CGPoint(x: start.midX, y: start.maxY - Theme.outPadding / 2)
            out.checkPress(id, at: from)
            for step in 1...12 {
                let share = CGFloat(step) / 12
                out.checkDrag(id, to: CGPoint(x: from.x + delta.dx * share, y: from.y + delta.dy * share))
                try? await Task.sleep(for: .milliseconds(20))
            }
            // A pause before the release, so the carry ends at rest and is not thrown.
            try? await Task.sleep(for: .seconds(0.3))
            out.checkDrag(id, to: CGPoint(x: from.x + delta.dx, y: from.y + delta.dy))
            out.checkRelease(id)
            try? await Task.sleep(for: .seconds(1.0))
            out.finishFlights()
        }
        let middle: (CGRect) -> CGVector = { CGVector(dx: visible.midX - $0.midX, dy: visible.midY - $0.midY) }
        let places: [(String, (CGRect) -> CGVector)] = [
            ("middle", middle),
            ("bottom", { CGVector(dx: visible.midX - $0.midX, dy: visible.minY + 10 - $0.minY) }),
            ("right", { CGVector(dx: visible.maxX - 2 - $0.maxX, dy: visible.midY - $0.midY) }),
            ("left", { CGVector(dx: visible.minX + 2 - $0.minX, dy: visible.midY - $0.midY) }),
            ("topright", { CGVector(dx: visible.maxX - 2 - $0.maxX, dy: visible.maxY - 2 - $0.maxY) }),
        ]
        // (place, picture name, dark, plain surface)
        var shots: [(String, String, Bool, Bool)] = []
        for (place, _) in places {
            shots.append((place, "formatbar-\(place)", false, false))
            if place == "middle" || place == "bottom" {
                shots.append((place, "formatbar-plain-\(place)", false, true))
                shots.append((place, "formatbar-\(place)-dark", true, false))
            }
        }
        let format = { (r: CGRect) in String(format: "(%.0f, %.0f, %.0f × %.0f)", r.minX, r.minY, r.width, r.height) }
        for (place, name, dark, plain) in shots {
            guard let by = places.first(where: { $0.0 == place })?.1 else { continue }
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            tuning.surface = plain ? .plain : .automatic
            // The carry's press also closes the editor of the picture before, so each picture opens its own.
            await carry(by)
            out.checkActions(id)?.edit()
            try? await Task.sleep(for: .seconds(0.8))
            guard let panel = out.checkPanel(id), let bar = out.checkFormatBar(id),
                  let capsule = out.checkFormatBarFrame(id), let paper = paper() else {
                Self.report("\(name): the format bar did not show")
                continue
            }
            let side = capsule.minY >= paper.maxY ? "above" : capsule.maxY <= paper.minY ? "below" : "overlapping"
            let crop = panel.frame.union(bar.frame).insetBy(dx: -24, dy: -24).integral
            still(name, region: .crop(crop), scale: 2, windows: [panel, bar])
            Self.report("\(name): panel \(format(panel.frame)) paper \(format(paper)) bar \(format(capsule)) "
                        + "visible \(format(visible)); bar \(side) the paper; key \(panel.isKeyWindow), "
                        + "panel alpha \(panel.alphaValue), bar alpha \(bar.alphaValue)")
        }
        tuning.surface = surface
        NSApp.appearance = NSAppearance(named: .aqua)
        await stage.end()
        try? await Task.sleep(for: .seconds(0.5))
        let textAfter = coordinator.dictatedNote(note)?.plainText
        Self.report("formatbar stills: sticky put away \(out.checkStickies.isEmpty); note text unchanged "
                    + "\(textBefore != nil && textBefore == textAfter)")
    }

    /// 25. The tutorial's More to try: the sixth tick, the six rows folding into "The basics" and the five rows
    /// arriving with the login switch; then Done ticks. Then the same under Reduce Motion: the rows are replaced
    /// with no motion. The card is drawn in an invisible window of its own, in the screen's corner as the real one.
    private func tutorialScenes() async {
        guard let screen = NSScreen.main else { return }
        let tuning = MotionTuning.shared
        for suffix in ["", "-reduced"] {
            tuning.filmSlowdown = 1
            let before = tuning.reduceMotionOverride
            if !suffix.isEmpty { tuning.reduceMotionOverride = true }
            let model = tutorialModel(Array(Self.tutorialSix.prefix(5)))
            let width = Theme.tutorialWidth + 2 * Theme.tutorialMargin
            let frame = CGRect(x: screen.visibleFrame.maxX - width, y: screen.visibleFrame.minY, width: width,
                               height: min(Theme.tutorialHeightRoom, screen.visibleFrame.height))
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                                defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            panel.contentView = NSHostingView(rootView: TutorialCard(model: model)
                .padding([.trailing, .bottom], Theme.tutorialMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing))
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(0.8))
            tuning.filmSlowdown = slowdown
            let tick = 0.9
            let actions: [(Double, @MainActor () -> Void)] = [(0, { [model] in
                // The shortcut and the board it opens reach the tutorial in the same turn, as in the app.
                model.guide.handle(.shortcutUsed)
                model.guide.handle(.surface(.spread))
            }),
                                                               (tick, { [model] in model.guide.handle(.markedDone) })]
            var scene = FilmScene(name: "25-tutorial-more\(suffix)", region: .crop(frame), duration: tick + 0.6,
                                  step: 0.05, actions: actions,
                                  markers: [(0, "the sixth step: the basics fold, the five rows arrive"),
                                            (tick, "a sticky marked Done: its row ticks")],
                                  sheetOnly: true, scaleOverride: 1.5)
            scene.extraWindows = [panel]
            scene.withoutOut = true
            await film(scene)
            tuning.filmSlowdown = 1
            panel.close()
            tuning.reduceMotionOverride = before
        }
        tuning.filmSlowdown = slowdown
    }

    /// Search marks (visual pass block 6), light and dark, from made-up stickies on three made-up boards: a typed word
    /// with matches on the open board, on two other boards and one done match; the pointer on another board's match,
    /// its foot showing; a word with no match; and the toolbar alone at twice size with the word typed and with the
    /// field empty. Last of the stills.
    private func searchStills() async {
        let word = "tomato"
        guard let club = coordinator.checkCreateBoard("Book club"),
              coordinator.saveDictated("The tomato novel\nChapter four for Thursday") != nil,
              coordinator.saveDictated("Snacks for the meeting\nCheese and crackers") != nil,
              let done = coordinator.saveDictated("Tomato chutney for the host\nThe jar in the pantry"),
              coordinator.checkCreateBoard("Neighbourhood allotment society") != nil,
              coordinator.saveDictated("Tomato stakes\nSix of them, two metres long") != nil,
              coordinator.saveDictated("Water butt\nCheck the tap") != nil else {
            Self.report("search stills: could not make the stickies")
            return
        }
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        guard coordinator.saveDictated("Tomato soup\nRoast them first") != nil else {
            Self.report("search stills: could not make the stickies")
            return
        }
        func open(on board: UUID) async {
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            coordinator.checkBoardCommand(.select(board))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        func close() async {
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
        }
        func search(_ text: String) async {
            coordinator.checkSearchField?.stringValue = text
            coordinator.checkFind(.query(text))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        func shoe(_ name: String) {
            guard let panel = coordinator.checkSpreadPanel, let model = coordinator.checkSpreadModel else { return }
            let frame = model.shoeFinal.frame.insetBy(dx: -16, dy: -16)
            let crop = CGRect(x: panel.frame.minX + frame.minX, y: panel.frame.maxY - frame.maxY,
                              width: frame.width, height: frame.height).integral
            still(name, region: .crop(crop), scale: 2)
        }
        // The done match lives on Book club: marked Done there, as a person would.
        await open(on: club.id)
        coordinator.checkPerform(.markDone, on: done.uuidString)
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        await close()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await open(on: NoteBoard.mainID)
            shoe("search-bar-empty-\(name)")
            await search(word)
            still("search-marks-\(name)", region: .screen, scale: 1)
            shoe("search-bar-\(name)")
            if let model = coordinator.checkSpreadModel,
               let other = model.cards.first(where: { $0.boardName != nil && !$0.isDone }) {
                model.hoveredID = other.id
                try? await Task.sleep(for: .seconds(0.5))
                still("search-hover-\(name)", region: .screen, scale: 1)
                if let doneMatch = model.cards.first(where: { $0.isDone }) {
                    model.hoveredID = doneMatch.id
                    try? await Task.sleep(for: .seconds(0.5))
                    still("search-hover-done-\(name)", region: .screen, scale: 1)
                }
                model.hoveredID = nil
            } else {
                Self.report("search-hover-\(name): no other board's match on the board")
            }
            await search("xylophone")
            still("search-none-\(name)", region: .screen, scale: 1)
            await search("")
            await close()
        }
    }

    /// The Done pile (visual pass block 4), light and dark: the toolbar with its Done control (three times size), the
    /// pile with three cards, one pinned, the pile's card under the pointer with "Done just now" in its foot, and the
    /// Delete now confirmation under the toolbar. Last of the stills: its three stickies stay done.
    private func doneStills() async {
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        guard let paid = coordinator.saveDictated("Pay the gas bill\nBefore the 20th"),
              let books = coordinator.saveDictated("Return the library books\nTwo are late"),
              let card = coordinator.saveDictated("Send the birthday card\nStamps in the drawer") else {
            Self.report("done stills: could not make the stickies")
            return
        }
        func open() async {
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            coordinator.checkBoardCommand(.select(NoteBoard.mainID))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        func shoe(_ name: String, with extra: CGRect = .null) {
            guard let panel = coordinator.checkSpreadPanel, let model = coordinator.checkSpreadModel else { return }
            let frame = model.shoeFinal.frame.union(extra).insetBy(dx: -16, dy: -16)
            let crop = CGRect(x: panel.frame.minX + frame.minX, y: panel.frame.maxY - frame.maxY,
                              width: frame.width, height: frame.height).integral
            still(name, region: .crop(crop), scale: 3)
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await open()
            if name == "light" {
                coordinator.checkPerform(.togglePin, on: books.uuidString)
                for id in [paid, books, card] { coordinator.checkPerform(.markDone, on: id.uuidString) }
                coordinator.filmFinishNow()
                try? await Task.sleep(for: .seconds(0.6))
            }
            shoe("done-control-\(name)")
            coordinator.checkFind(.showDone)
            try? await Task.sleep(for: .seconds(0.8))
            still("done-pile-\(name)", region: .screen, scale: 1)
            if let model = coordinator.checkSpreadModel, let first = model.cards.first {
                model.hoveredID = first.id
                try? await Task.sleep(for: .seconds(0.5))
                still("done-hover-\(name)", region: .screen, scale: 1)
                model.hoveredID = nil
            }
            if let first = coordinator.checkSpreadModel?.cards.first { coordinator.checkPerform(.deleteDone, on: first.id) }
            try? await Task.sleep(for: .seconds(0.5))
            shoe("done-delete-\(name)", with: coordinator.checkSpreadModel?.deleteDoneFrame ?? .null)
            coordinator.checkEscape() // cancels the question only
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.checkEscape() // back to the board
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
        }
    }

    /// The board's area around a card and the Remind Me bar, in screen coordinates (bottom-left origin).
    private func reminderArea(_ model: SpreadModel, card id: UUID, pad: CGFloat = 28) -> CGRect? {
        guard let index = model.cards.firstIndex(where: { $0.id == id.uuidString }),
              model.layout.slots.indices.contains(model.place(of: index)) else { return nil }
        let screen = NSScreen.main!.frame
        let slot = model.layout.slots[model.place(of: index)].offsetBy(dx: 0, dy: -model.scrollOffset)
        let bar = model.reminderFrame
        let area = (bar.isNull ? slot : slot.union(bar)).insetBy(dx: -pad, dy: -pad)
        return CGRect(x: screen.minX + area.minX, y: screen.maxY - area.maxY, width: area.width, height: area.height)
            .intersection(screen).integral
    }

    /// Remind Me… (visual pass block 2: Reminders), light and dark, twice size: the bar under a card whose text holds a
    /// date, with the privacy line (no access yet); the same bar grown to its date picker; the bar for a sticky with no
    /// date, with access granted, so no privacy line; then the card pinned and with its bell. The reminders go to a
    /// writer that keeps nothing; EventKit is never reached.
    private func reminderStills() async {
        let writer = FilmReminderWriter()
        coordinator.checkUseReminderWriter(writer)
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        guard let dated = coordinator.saveDictated("Call the dentist Friday at 10 AM\nAsk about the crown"),
              let plain = coordinator.saveDictated("Water the plants\nThe fern by the window") else {
            Self.report("reminder stills: could not make the stickies")
            return
        }
        func shot(_ name: String, _ id: UUID) {
            guard let model = coordinator.checkSpreadModel, let area = reminderArea(model, card: id) else {
                Self.report("\(name): the card was not on the board")
                return
            }
            still(name, region: .crop(area), scale: 2)
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
            writer.hasAccess = false
            coordinator.checkPerform(.remind(nil), on: dated.uuidString)
            try? await Task.sleep(for: .seconds(0.6))
            shot("reminder-bar-\(name)", dated)
            coordinator.checkReminderForm?.choice = .other
            try? await Task.sleep(for: .seconds(0.8))
            shot("reminder-bar-other-\(name)", dated)
            coordinator.checkCloseReminder()
            try? await Task.sleep(for: .seconds(0.4))
            writer.hasAccess = true
            coordinator.checkPerform(.remind(nil), on: plain.uuidString)
            try? await Task.sleep(for: .seconds(0.6))
            shot("reminder-bar-plain-\(name)", plain)
            coordinator.checkCloseReminder()
            try? await Task.sleep(for: .seconds(0.4))
            if coordinator.checkSpreadModel?.cards.first(where: { $0.id == dated.uuidString })?.pinned == false {
                coordinator.checkPerform(.togglePin, on: dated.uuidString)
                try? await Task.sleep(for: .seconds(0.6))
            }
            coordinator.checkPerform(.remind(nil), on: dated.uuidString)
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.checkAddReminder(to: dated)
            try? await Task.sleep(for: .seconds(1.0))
            shot("reminder-bell-\(name)", dated)
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
        }
    }

    /// The board bubbles (visual pass block 1), light and dark, from made-up boards in the stills' own store:
    /// three boards with Shopping open (plain, with Command held, with All boards open, and on the peek), then
    /// eight boards with the seventh open, so More shows. The toolbar pictures are the shoe, at three times size.
    private func boardStills() async {
        guard let shopping = coordinator.checkCreateBoard("Shopping") else { return }
        coordinator.saveDictated("Groceries\nMilk, eggs and bread")
        coordinator.saveDictated("Hardware store\nPicture hooks")
        guard coordinator.checkCreateBoard("Work") != nil else { return }
        coordinator.saveDictated("Standup\nShip the export fix")
        func openSpread(on board: UUID?) async {
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            coordinator.checkBoardCommand(.select(board))
            // A switch with the spread open gathers and deals the cards (switching workspaces): ended at once.
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        func shoe(_ name: String) {
            guard let panel = coordinator.checkSpreadPanel, let model = coordinator.checkSpreadModel else { return }
            let frame = model.shoeFinal.frame.insetBy(dx: -16, dy: -16)
            let crop = CGRect(x: panel.frame.minX + frame.minX, y: panel.frame.maxY - frame.maxY,
                              width: frame.width, height: frame.height).integral
            still(name, region: .crop(crop), scale: 3)
        }
        func close() async {
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
        }
        // Switching workspaces: the twelve stickies on Main, in each board colour, with Shopping and Work there so
        // the board's tint washes the backdrop (half strength: the stills use the plain surface); then All boards.
        let main = NoteBoard.mainID
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await openSpread(on: main)
            for color in NoteColor.allCases {
                coordinator.checkColourBoard(main, color)
                try? await Task.sleep(for: .seconds(0.6))
                still("tint-\(color.rawValue)-\(name)", region: .screen, scale: 1)
            }
            coordinator.checkBoardCommand(.select(nil))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
            still("tint-all-\(name)", region: .screen, scale: 1)
            await close()
        }
        coordinator.checkColourBoard(main, .butter)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            // Chosen before the peek opens: the shelf is sized for the open board's stickies when it opens.
            coordinator.checkBoardCommand(.select(shopping.id))
            await openPeekInstantly()
            try? await Task.sleep(for: .seconds(0.5))
            still("peek-boards-\(name)", region: .peek, scale: 2)
            await close()
            await openSpread(on: shopping.id)
            shoe("boards-\(name)")
            coordinator.checkSpreadModel?.commandHeld = true
            try? await Task.sleep(for: .seconds(0.4))
            shoe("boards-command-\(name)")
            coordinator.checkSpreadModel?.commandHeld = false
            coordinator.checkBoardCommand(.select(nil))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
            shoe("boards-all-\(name)")
            await close()
        }
        await makingBoardStills(shopping: shopping.id)
        var seventh: UUID?
        for board in ["Home", "Travel", "Reading", "Garden", "Ideas"] {
            let made = coordinator.checkCreateBoard(board)
            if board == "Garden" { seventh = made?.id }
        }
        guard let seventh else { return }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await openSpread(on: seventh)
            shoe("boards-many-\(name)")
            await close()
        }
    }

    /// Making and editing boards (visual pass block 1), light and dark: the board with New Board's name bar open and
    /// "Recipes" typed, then the Edit Boards window's content with four boards in different tints. The store is put
    /// back as it was afterwards (Recipes taken away, the tints restored), so the pictures after these do not change.
    private func makingBoardStills(shopping: UUID) async {
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            coordinator.checkBoardCommand(.select(shopping))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
            coordinator.checkBoardCommand(.new)
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.checkTypeBoardName("Recipes")
            try? await Task.sleep(for: .seconds(0.4))
            still("board-name-\(name)", region: .screen, scale: 1)
            coordinator.checkEscape() // cancels the bar only
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
        }
        let colours = Dictionary(uniqueKeysWithValues: coordinator.checkBoards.map { ($0.id, $0.color) })
        guard let recipes = coordinator.checkCreateBoard("Recipes") else { return }
        let tints: [String: NoteColor] = ["Shopping": .sky, "Work": .mint, "Recipes": .rose]
        for board in coordinator.checkBoards {
            if let tint = tints[board.name] { coordinator.checkColourBoard(board.id, tint) }
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            guard let window = coordinator.checkBoardEditorStill() else { return }
            try? await Task.sleep(for: .seconds(0.6))
            still("edit-boards-\(name)", region: .crop(window.contentRect(forFrameRect: window.frame)), scale: 2,
                  windows: [window])
            coordinator.checkEndBoardEditorStill()
        }
        coordinator.checkRemoveBoard(recipes.id)
        for (id, color) in colours { coordinator.checkColourBoard(id, color) }
    }

    /// The out sticky stills, with the board closed, at three times size: one still dictating (confirmed and
    /// provisional words, the bars, the countdown ring), a fresh one with its first-run hint, then a staying one
    /// with the pointer on it and its foot (plan 2026-11-18, section 6). The dictation is made up: nothing is
    /// written to the store.
    private func outStills(_ name: String) async {
        guard let screen = NSScreen.main else { return }
        let stage = OutStage(dictation: dictation, coordinator: coordinator, screen: screen, slowdown: 1)
        stage.begin()
        let (_, session) = await stage.dictatingNow("Buy milk and eggs.", "On the way home call the garage")
        stage.hear(session, loudness: 0.6)
        session.secondsLeft = 12
        try? await Task.sleep(for: .seconds(0.5))
        still("out-dictating-\(name)", region: .crop(stage.window), scale: 3)
        await stage.clear()
        Preferences.dictationHints = 0
        let fresh = await stage.freshNow("Buy milk and eggs. On the way home, call the garage about the brakes.")
        try? await Task.sleep(for: .seconds(0.5))
        still("out-fresh-\(name)", region: .crop(stage.window), scale: 3)
        stage.keep(fresh)
        stage.out.checkPointerOn(fresh)
        try? await Task.sleep(for: .seconds(0.8))
        still("out-pointed-\(name)", region: .crop(stage.window), scale: 3)
        await stage.end()
    }

    /// `windows`: only these, in place of the film's own windows.
    private func still(_ name: String, region: FilmScene.Region, scale: CGFloat, windows: [NSWindow]? = nil) {
        var scene = FilmScene(name: name, region: region, duration: 0, step: 1, actions: [], markers: [])
        scene.scaleOverride = scale
        coordinator.hideForFilm()
        Darkroom(scene: scene, frames: [Frame(t: 0, shots: photograph(scene, windows: windows))], slowdown: 1, out: out)
            .writeStill()
        Self.report("still \(name)")
    }

    /// 11 and 12. Drag to rearrange (SPATIAL.md 4.5). Each carry is quick (the board holds still), then rests:
    /// over a gap the others make room and the drop slides the card in; over the middle of a card that card gets
    /// ready to trade, the landing mark shows at home, and the drop swaps the two in the same instant.
    private func dragScenes() async {
        guard let model = coordinator.checkSpreadModel, model.cards.count >= 8 else { return }
        let rest = 1.1, pick = 0.3
        await film(FilmScene(name: "11-drag", region: .screen, duration: 1.6, step: 0.08,
                             actions: carry(from: 1, to: { Self.gap(after: 3, in: $0) }, carry: pick, drop: rest),
                             markers: [(0, "pick up"), (pick, "rests over a gap"), (rest, "drop")], sheetOnly: true))
        // The card traded with: on the next row, some places away.
        let other = min(model.cards.count - 2, model.layout.columns + 2)
        let middle: @MainActor (SpreadModel) -> CGPoint = { CGPoint(x: $0.layout.slots[other].midX, y: $0.layout.slots[other].midY) }
        await film(FilmScene(name: "12-swap", region: .screen, duration: 1.7, step: 0.085,
                             actions: carry(from: 1, to: middle, carry: pick, drop: rest),
                             markers: [(0, "pick up"), (pick, "rests on a card's middle"), (rest, "drop")], sheetOnly: true))
        // 12a. The same, close up and twice as large as the sheets above: the ready card, the mark and its glyph.
        // The trade is put back first, so the same two cards are shown.
        // At normal speed, so the undo has ended before the first frame.
        let tuning = MotionTuning.shared
        tuning.filmSlowdown = 1
        _ = coordinator.checkUndo()
        try? await Task.sleep(for: .seconds(0.8))
        tuning.filmSlowdown = slowdown
        await film(FilmScene(name: "12a-swap-close", region: .crop(closeUp(model, 1, other)), duration: 1.7, step: 0.1,
                             actions: carry(from: 1, to: middle, carry: pick, drop: rest),
                             markers: [(0, "pick up"), (rest, "drop")], sheetOnly: true))
        // 12c. The ready pose close up in dark mode: the mark, its glyph and the badge on a dark board.
        // The drop is 60 ms before the last photo, which shows the badge already gone (`tradeBadgeDropFade`).
        tuning.filmSlowdown = 1
        _ = coordinator.checkUndo()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try? await Task.sleep(for: .seconds(0.8))
        tuning.filmSlowdown = slowdown
        await film(FilmScene(name: "12c-swap-dark-close", region: .crop(closeUp(model, 1, other)), duration: 1.0, step: 0.1,
                             actions: carry(from: 1, to: middle, carry: pick, drop: 0.94),
                             markers: [(0, "pick up"), (0.94, "drop")], sheetOnly: true))
        NSApp.appearance = NSAppearance(named: .aqua)
        // 12b. Reduce Motion: no slide, lift or lean; an edge stroke, the mark fading in, and a cross-fade on the drop.
        // The spread reads Reduce Motion when it opens, so it is opened again.
        tuning.filmSlowdown = 1
        _ = coordinator.checkUndo()
        let before = tuning.reduceMotionOverride
        tuning.reduceMotionOverride = true
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        coordinator.filmShortcut()
        try? await Task.sleep(for: .seconds(0.4))
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        tuning.filmSlowdown = slowdown
        if let reduced = coordinator.checkSpreadModel, reduced.reduced {
            await film(FilmScene(name: "12b-swap-reduced", region: .crop(closeUp(reduced, 1, other)), duration: 1.5, step: 0.1,
                                 actions: carry(from: 1, to: middle, carry: pick, drop: rest),
                                 markers: [(0, "pick up"), (rest, "drop")], sheetOnly: true))
        } else {
            Self.report("12b-swap-reduced: the spread did not reopen with Reduce Motion")
        }
        tuning.reduceMotionOverride = before
    }

    /// 15c. The dictation chips in the listening window, set straight on the listening model; no microphone, no
    /// engine. The board's own session replaced the drop and slip at the top (open-board plan R19), so the chips are
    /// this window's only scene. `-ZtickiesFilmReduced YES` films the Reduce Motion forms.
    private func dictationScenes() async {
        guard let window = dictation.window, let screen = NSScreen.main else {
            Self.report("15c-chips: no listening window")
            return
        }
        window.filmBegin(on: screen)
        let model = window.model
        let area = window.geometry.windowFrame
        func reset() {
            model.stage = .hidden
            model.confirmed = ""
            model.provisional = ""
            model.loudness = 0
            model.heardSound = false
            model.secondsLeft = nil
            model.chip = nil
            model.processing = false
        }
        reset()
        await film(FilmScene(name: "15c-chips", region: .crop(area), duration: 1.2, step: 0.3,
                             actions: [(0, { model.chip = .microphoneOff }), (0.3, { model.chip = .ready }),
                                       (0.6, { model.chip = .modelUnavailable }), (0.9, { model.chip = .stopped })],
                             markers: [(0, "microphone off"), (0.3, "ready"), (0.6, "no model"), (0.9, "stopped")],
                             sheetOnly: true, listening: true, scaleOverride: 1.5))
        reset()
        // 15d. The one dictation indicator (visual pass block 3): listening, where the bars follow the voice, then
        // processing, where the same bars move by themselves until the words are in.
        func hear(_ loudness: Double) -> @MainActor () -> Void {
            { model.stage = .listening; model.place = .top; model.heardSound = true; model.loudness = loudness }
        }
        let wave = 2 * Motion.dictationWaveBeat
        await film(FilmScene(name: "15d-processing", region: .crop(area), duration: 0.6 + 2 * wave + 0.3, step: 0.07,
                             actions: [(0, hear(0.3)), (0.15, hear(0.85)), (0.3, hear(0.4)), (0.45, hear(0.95)),
                                       (0.6, { model.loudness = 0; model.processing = true })],
                             markers: [(0, "listening: the bars follow the voice"),
                                       (0.6, "processing: the same bars move by themselves")],
                             sheetOnly: true, listening: true, scaleOverride: 3))
        MotionTuning.shared.filmSlowdown = slowdown
        reset()
    }

    /// 16. A dictated sticky that stays, with the board closed (plan 2026-11-18, section 6): the drop flies down
    /// to the pointer, the paper fills, the save, and each way it goes up, stays, is carried or deleted. Driven
    /// straight on the out-sticky controller's check hooks with made-up words and loudness; no microphone, no
    /// engine, and no note is written: the saves name a made-up note, and the delete is shown on the model.
    /// `-ZtickiesFilmReduced YES` films the Reduce Motion forms.
    private func outScenes() async {
        guard let screen = NSScreen.main else {
            Self.report("16-arrive: no screen")
            return
        }
        let tuning = MotionTuning.shared
        let stage = OutStage(dictation: dictation, coordinator: coordinator, screen: screen, slowdown: slowdown)
        let out = stage.out
        stage.begin()
        Preferences.dictationHints = Theme.outHintTimes
        // The rest of the dictation, a clause at a time, so the paper grows a line or so at a time.
        let clauses = ["and then call the garage about the brakes,", "book the dentist for next week,",
                       "pick up the parcel from the post office", "before it closes at six,",
                       "and water the plants on the balcony"]
        let long = clauses.joined(separator: " ")
        let saved = "Buy milk and eggs. On the way home call the garage about the brakes."
        func scene(_ name: String, _ duration: Double, _ step: Double, area: CGRect? = nil,
                   _ actions: [(Double, @MainActor () -> Void)], _ markers: [(Double, String)]) -> FilmScene {
            FilmScene(name: name, region: .crop(area ?? stage.area), duration: duration, step: step, actions: actions,
                      markers: markers, sheetOnly: true, scaleOverride: 1.5)
        }
        /// The words a session hears, from the first sound to the last confirmed line, after the drop lands.
        func words(_ session: ListeningModel, from start: Double) -> [(Double, @MainActor () -> Void)] {
            func set(_ loudness: Double, _ confirmed: String? = nil, _ provisional: String? = nil) -> @MainActor () -> Void {
                { stage.hear(session, loudness: loudness, confirmed: confirmed, provisional: provisional) }
            }
            return [(start, set(0.03)), (start + 0.15, set(0.3)), (start + 0.25, set(0.6, nil, "Buy")),
                    (start + 0.4, set(0.8, nil, "Buy milk")), (start + 0.55, set(0.4, nil, "Buy milk and")),
                    (start + 0.7, set(0.9, "Buy milk and eggs.", "")), (start + 0.9, set(0.5, nil, "On the way home"))]
                + clauses.indices.map { count in
                    (start + 1.0 + 0.1 * Double(count),
                     set(count.isMultiple(of: 2) ? 0.7 : 0.4, nil,
                         "On the way home " + clauses[...count].joined(separator: " ")))
                }
                + [(start + 1.6, set(0.2, "Buy milk and eggs. On the way home " + long, ""))]
        }

        // 16-arrive. The drop leaves the top, which buds (32 × 10) and springs back to rest; the drop lands under the
        // pointer; the paper grows a line at a time, with provisional words in lighter ink, then confirmed. A photo
        // every 0.05 s, so the bud's quarter of a second shows.
        let arriving = stage.session()
        await film(scene("16-arrive", 2.4, 0.05, [(0, { _ = stage.arrive(arriving) } as @MainActor () -> Void)] + words(arriving, from: 0.6),
                         [(0, "hold starts: the drop leaves the top, the top buds"), (0.6, "first sound"), (1.3, "first words confirmed")]))
        await stage.clear()
        // 16a-saved. The bars become a tick, the words go to full ink, and the first-run hint shows.
        Preferences.dictationHints = 0
        let (toSave, _) = await stage.dictatingNow("Buy milk and eggs.", "On the way home call the garage about the brakes.")
        await film(scene("16a-saved", 0.8, 0.05, [(0, { stage.save(toSave, saved) })], [(0, "saved")]))
        await stage.clear()
        Preferences.dictationHints = Theme.outHintTimes
        // 16b-goes-up. A fresh sticky goes up by itself: as its flight starts the top opens into the half-ball
        // (44 × 22), leaning toward the sticky and straightening ease-in over the flight, the picture flies up into it, and as it lands the top gulps (48 × 28) and springs back to rest.
        // The keep runs in real time, not the film's, so the film sends it up where the keep would end (the same
        // `.goUp`).
        _ = await stage.freshNow(saved)
        await film(scene("16b-goes-up", Motion.dictationDrawUp + 0.5, 0.03, [(0, out.putAwayAll)],
                         [(0, "the keep ends: it goes up, the top opens"), (Motion.dictationDrawUp, "it lands: the top gulps")]))
        await stage.clear()
        // 16c-stays. A press on a fresh sticky, with the pointer on it as a real click has: the paper gives a
        // little, the drop shrinks away, the shadow goes to resting, and the foot comes up.
        let pressed = await stage.freshNow(saved)
        await film(scene("16c-stays", 1.0, 0.04,
                         [(0, { out.checkPointerOn(pressed); stage.press(pressed) }), (0.08, { out.checkRelease(pressed) })],
                         [(0, "pointer on it: press"), (0.08, "release")]))
        await stage.clear()
        // 16d-pointed. The pointer on a staying sticky: it lifts and its foot shows.
        let pointed = await stage.stayingNow(saved)
        await film(scene("16d-pointed", 0.6, 0.04, [(0, { out.checkPointerOn(pointed) })], [(0, "pointer on it")]))
        await stage.clear()
        // 16e-carry. A quick carry to the left, a rest, the release: the scale, the swing, and the top swelling into
        // the carry shape (40 × 10) and leaning toward the sticky, then back to rest, straight, at the release.
        let carried = await stage.stayingNow(saved)
        await film(scene("16e-carry", 1.2, 0.05, stage.carry(carried, by: CGVector(dx: -150, dy: 40), over: 0.24, release: 0.8),
                         [(0, "press"), (0.24, "rests"), (0.8, "release")]))
        await stage.clear()
        // 16f-away. A carry into the away zone at the top-centre: the top swells into the carry shape and leans toward
        // the sticky, then opens into the half-ball, and the sticky gets ready at 0.92; let go, it flies up into the
        // open top, which straightens over the flight, gulps as it lands and springs back to rest.
        let away = await stage.stayingNow(saved)
        await film(scene("16f-away", 0.9 + Motion.dictationDrawUp + 0.4, 0.05,
                         stage.carry(away, to: stage.awayPoint, over: 0.4, release: 0.9),
                         [(0, "press: the top swells"), (0.4 / 12, "the top leans to the sticky"),
                          (0.4, "in the away zone: the top opens"), (0.9, "release"),
                          (0.9 + Motion.dictationDrawUp, "it lands: the top gulps")]))
        await stage.clear()
        // 16g-near-bottom. Born near the bottom of the screen: the sticky hangs above the pointer and grows up.
        let low = CGPoint(x: stage.tip.x, y: screen.visibleFrame.minY + 100)
        let lowArea = stage.area(tip: low, withBead: false)
        let rising = stage.session()
        await film(scene("16g-near-bottom", 2.4, 0.1, area: lowArea,
                         [(0, { _ = stage.arrive(rising, at: low) } as @MainActor () -> Void)] + words(rising, from: 0.6),
                         [(0, "hold starts"), (0.6, "first sound"), (1.3, "first words confirmed")]))
        await stage.clear()
        // 16h-done. Mark Done: "Done · Undo" in the paper's place. Shown on the model: the film's sticky has
        // no note in the store to mark Done.
        let deleted = await stage.stayingNow(saved)
        out.checkPointerOn(deleted)
        try? await Task.sleep(for: .seconds(0.4))
        // The toast shows for 0.5 s, then Undo: the toast goes and the paper comes back in place.
        let toastShown = Motion.values.deleteDuration * Motion.outDeleteToastAfter + Motion.values.fadeIn
        let undo = toastShown + 0.5
        let deleteActions: [(Double, @MainActor () -> Void)] = [(0, { stage.showDeleted(deleted) }),
                                                                  (undo, { stage.undoShownDelete(deleted) })]
        await film(scene("16h-done", undo + Motion.values.fadeIn + 0.3, 0.05, deleteActions,
                         [(0, "Done pressed"), (undo, "Undo")]))
        await stage.clear()
        // 16i-dark. 16a and 16d in the dark appearance: the save with its hint, a press, then the pointer on it.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Preferences.dictationHints = 0
        let (dark, _) = await stage.dictatingNow("Buy milk and eggs.", "On the way home call the garage about the brakes.")
        await film(scene("16i-dark", 1.6, 0.08,
                         [(0, { stage.save(dark, saved) }), (0.8, { stage.press(dark) }), (0.88, { out.checkRelease(dark) }),
                          (1.0, { out.checkPointerOn(dark) })],
                         [(0, "saved"), (0.8, "press: it stays"), (1.0, "pointer on it")]))
        await stage.clear()
        NSApp.appearance = NSAppearance(named: .aqua)
        tuning.filmSlowdown = slowdown
        await stage.end()
    }

    /// 17. A dictation on the open board (plan 2026-11-18-open-board-pointer-plan.md, section 7): onto the end of a
    /// card, into a new sticky on the glass, into a new sticky from the toolbar, and in at the caret in Focus. Driven
    /// straight on the board's session hooks, in the order the dictation controller calls them, with made-up words
    /// and loudness; no microphone, no engine. The card's save writes nothing: it names no change, so its Undo puts
    /// nothing back. The glass save writes one new sticky among the film's stored notes, so it can slide in; it goes
    /// to Done after its scene. The toolbar's draft is never written and is dropped at its cancel. The caret's
    /// save writes the sticky in Focus; the toast's Undo (or the editor's own undo) takes the words out again before
    /// Focus closes. The session's timed steps are slowed with the film (`SpreadWindowController.dictationTimes`)
    /// from the hold on, so each session begins with the film's slowdown on and is let settle in real time. Shapes
    /// and motion are the placeholders' until the look pass. `-ZtickiesFilmReduced YES` films the Reduce Motion forms.
    private func boardScenes() async {
        let tuning = MotionTuning.shared
        // Focus (from scene 13) is closed first: a hold in Focus is the caret's, filmed last.
        tuning.filmSlowdown = 1
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.8))
        tuning.filmSlowdown = slowdown
        guard let panel = coordinator.checkSpreadPanel, let board = coordinator.checkSpreadModel,
              board.focus == nil, board.cards.count >= 4, board.layout.slots.count >= 4 else {
            Self.report("17-card-listen: the board is not open with four cards or more, out of Focus")
            return
        }
        let side = board.layout.side
        let heard = "Eggs and bread. Then ring the garage about the brakes, book the dentist for next week, "
            + "and pick up the parcel before six."

        // MARK: The camera and the hold

        /// A board point (top-left, y down, as drawn) in screen points (y up).
        func screen(_ point: CGPoint) -> CGPoint {
            CGPoint(x: panel.frame.minX + point.x, y: panel.frame.maxY - point.y)
        }
        /// A board rectangle (as drawn), with a margin, as the film's crop in screen points.
        func crop(_ rect: CGRect) -> CGRect {
            let padded = rect.insetBy(dx: -side * 0.3, dy: -side * 0.3)
            return CGRect(x: panel.frame.minX + padded.minX, y: panel.frame.maxY - padded.maxY,
                          width: padded.width, height: padded.height).intersection(panel.frame).integral
        }
        /// A card's slot as drawn, moved up by the scroll.
        func drawn(_ index: Int) -> CGRect {
            board.layout.slots[index].offsetBy(dx: 0, dy: -board.scrollOffset)
        }
        var toolbar: CGRect {
            let shoe = board.shoeFinal
            return CGRect(x: shoe.center.x - shoe.size.width / 2, y: shoe.center.y - shoe.size.height / 2,
                          width: shoe.size.width, height: shoe.size.height)
        }
        /// The hanging paper at its full height for a pointer at `tip`, as the board places it.
        func paper(at tip: CGPoint) -> BoardPaperGeometry {
            BoardPaperGeometry(tip: tip, board: board.screenSize, toolbar: toolbar, side: side,
                               metrics: Theme.boardPaperMetrics)
        }
        func scene(_ name: String, _ duration: Double, _ step: Double, area: CGRect,
                   _ actions: [(Double, @MainActor () -> Void)], _ markers: [(Double, String)]) -> FilmScene {
            FilmScene(name: name, region: .crop(area), duration: duration, step: step, actions: actions,
                      markers: markers, sheetOnly: true, scaleOverride: 1.5)
        }
        /// What the board decides for a hold at this board point, as the dictation controller asks it (plan R1).
        func hold(at point: CGPoint) -> SpreadWindowController.DictationHold {
            coordinator.boardDictationTarget(at: screen(point))
        }
        /// A board point in the gap after card 1, on the glass: cards lean and tilt, so a few heights are tried.
        func glassGap() -> CGPoint? {
            let gap = Self.gap(after: 1, in: board), height = board.layout.slots[1].height
            for share in [0, -0.3, 0.3, -0.45, 0.45] as [CGFloat] {
                let point = CGPoint(x: gap.x, y: gap.y + share * height - board.scrollOffset)
                if case .glass = hold(at: point).kind { return point }
            }
            return nil
        }
        /// A board point on the glass near the bottom, where the paper hangs above the pointer.
        func glassLow() -> CGPoint? {
            let size = board.screenSize
            for x in [size.width / 2, size.width * 0.3, size.width * 0.7] {
                let point = CGPoint(x: x, y: size.height - side * 0.4)
                if case .glass = hold(at: point).kind, paper(at: point).above { return point }
            }
            return nil
        }

        // MARK: A session

        func listening() -> ListeningModel {
            let session = ListeningModel()
            session.colorIndex = Preferences.newColorIndex
            return session
        }
        func hear(_ session: ListeningModel, _ loudness: Double, _ confirmed: String? = nil, _ provisional: String? = nil) {
            session.loudness = loudness
            if loudness >= Theme.listeningSoundFloor { session.heardSound = true }
            if let confirmed { session.confirmed = confirmed }
            if let provisional { session.provisional = provisional }
        }
        /// The words a session hears after the drop is up, from the first sound to the last confirmed words.
        func words(_ session: ListeningModel, from start: Double) -> [(Double, @MainActor () -> Void)] {
            func set(_ loudness: Double, _ confirmed: String? = nil, _ provisional: String? = nil) -> @MainActor () -> Void {
                { hear(session, loudness, confirmed, provisional) }
            }
            return [(start, set(0.03)), (start + 0.15, set(0.3)), (start + 0.25, set(0.6, nil, "Eggs")),
                    (start + 0.4, set(0.8, nil, "Eggs and")), (start + 0.55, set(0.4, nil, "Eggs and bread")),
                    (start + 0.7, set(0.9, "Eggs and bread.", "")),
                    (start + 0.9, set(0.5, nil, "Then ring the garage about the brakes,")),
                    (start + 1.1, set(0.7, nil, "Then ring the garage about the brakes, book the dentist for next week,")),
                    (start + 1.3, set(0.2, heard, ""))]
        }
        /// The hold starts: the board's session for this hold, showing `session`'s words.
        func begin(_ hold: SpreadWindowController.DictationHold, _ session: ListeningModel) {
            coordinator.beginBoardDictation(hold, session: session)
        }
        /// With the film's slowdown on (the session's times are read at the hold), a session already listening with
        /// all its words, its drop up, let settle for `settle` design seconds in real time.
        func listeningNow(_ hold: SpreadWindowController.DictationHold, settle: Double) async -> ListeningModel {
            let session = listening()
            hear(session, 0.4, "Eggs and bread.", "Then ring the garage about the brakes,")
            begin(hold, session)
            coordinator.hideForFilm()
            try? await Task.sleep(for: .seconds(settle * slowdown))
            return session
        }
        /// The release and the save of the words heard, in the controller's order: the last words, the release, then
        /// the board is told what was saved.
        func save(_ session: ListeningModel, _ saved: () -> SpreadWindowController.BoardSave?) {
            hear(session, 0, heard, "")
            coordinator.boardDictationReleased()
            if let made = saved() { coordinator.boardDictationSaved(made) } else { coordinator.boardDictationFailed() }
        }
        /// At normal speed: a session still listening is cancelled, the display ends, and the toast goes, so the next
        /// hold sees a settled board with nothing over it.
        func clear() async {
            tuning.filmSlowdown = 1
            if coordinator.isBoardDictating { coordinator.boardDictationCancelled() }
            for _ in 0..<150 {
                if coordinator.checkSpreadModel?.dictation == nil, coordinator.checkSpreadModel?.toast == nil { break }
                try? await Task.sleep(for: .seconds(0.1))
            }
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.4))
            tuning.filmSlowdown = slowdown
        }

        // MARK: Onto a card

        // Card 2: an unpinned card in the first row, with its sticky's last lines to show.
        let cardIndex = 1
        let cardCentre = board.cards[cardIndex].lean.center(in: drawn(cardIndex))
        let onCard = hold(at: cardCentre)
        if case .card = onCard.kind, onCard.noteID?.uuidString == board.cards[cardIndex].id, let note = onCard.noteID {
            let cardArea = closeUp(board, cardIndex, cardIndex)
            // 17-card-listen. The card lifts and the drop sits on its top edge; the text goes to the end of the sticky,
            // and the words arrive at the bottom, the provisional ones lighter.
            let session = listening()
            await film(scene("17-card-listen", 2.0, 0.05, area: cardArea,
                             [(0, { begin(onCard, session) } as @MainActor () -> Void)] + words(session, from: 0.5),
                             [(0, "hold: the card lifts, the drop arrives, the text goes to the end"),
                              (0.5, "first sound"), (1.2, "first words confirmed")]))
            // 17a-card-saved. The same session saved: the tick, the hold, the drop away and the text back to the top.
            let held = Motion.boardDictationHold, back = max(Motion.dictationRetract, Motion.boardDictationBackToTop)
            await film(scene("17a-card-saved", held + back + 0.3, 0.05, area: cardArea,
                             [(0, { save(session) { .added(note, before: Data(), after: Data()) } })],
                             [(0, "saved: the tick, all words dark"), (held, "the drop goes, the text goes back to the top"),
                              (held + back, "the session ends")]))
            await clear()
            // 17b-card-cancel. A cancel while listening: the added words fade and the drop goes.
            _ = await listeningNow(hold(at: cardCentre), settle: 0.8)
            await film(scene("17b-card-cancel", max(Motion.boardDictationCancelFade, Motion.dictationRetract) + 0.3, 0.03,
                             area: cardArea, [(0, { coordinator.boardDictationCancelled() })],
                             [(0, "cancelled: the words fade, the drop goes")]))
            await clear()
        } else {
            Self.report("17-card-listen: the board does not call card \(cardIndex + 1)'s centre that card")
        }

        // MARK: On the glass

        if let gap = glassGap() {
            let gapPaper = paper(at: gap)
            // The toolbar the drop comes from, the paper at its full height, and the row it slides into.
            let row = (0...min(3, board.cards.count - 1)).map(drawn).reduce(gapPaper.paper(height: side)) { $0.union($1) }
            let arriveArea = crop(toolbar.union(gapPaper.paper(height: side)))
            // 17c-glass-arrive. The drop comes from the toolbar to just under the pointer; the paper hangs from it and
            // grows a line at a time. Nothing in the grid moves.
            let onGlass = hold(at: gap)
            let session = listening()
            await film(scene("17c-glass-arrive", 2.4, 0.05, area: arriveArea,
                             [(0, { begin(onGlass, session) } as @MainActor () -> Void)] + words(session, from: 0.6),
                             [(0, "hold: the drop comes from the toolbar"), (0.6, "first sound"),
                              (1.3, "first words confirmed")]))
            // 17d-glass-slide. The same session saved: the tick for a moment, then the paper becomes a card and slides
            // into its place while the cards after it move over. The new sticky is written, so it can slide in.
            var made: UUID?
            let tickHold = Motion.boardDictationTickHold
            await film(scene("17d-glass-slide", tickHold + 1.1, 0.05, area: crop(row),
                             [(0, {
                                 save(session) {
                                     let saved = coordinator.saveDictated(heard, placement: onGlass.placement)
                                     if case .created(let id) = saved { made = id }
                                     return saved
                                 }
                             })],
                             [(0, "saved: the tick"), (tickHold, "the paper becomes a card and slides in; the others move over")]))
            await clear()
            if let made {
                tuning.filmSlowdown = 1
                _ = coordinator.markDictatedDone(made)
                coordinator.filmFinishNow()
                try? await Task.sleep(for: .seconds(0.8))
                tuning.filmSlowdown = slowdown
            } else {
                Self.report("17d-glass-slide: the new sticky was not saved")
            }
            // 17e-glass-above. Near the bottom the paper hangs above the pointer and grows up.
            if let low = glassLow() {
                let rising = listening()
                let onLow = hold(at: low)
                await film(scene("17e-glass-above", 2.4, 0.1,
                                 area: crop(paper(at: low).paper(height: side).union(CGRect(origin: low, size: .zero))),
                                 [(0, { begin(onLow, rising) } as @MainActor () -> Void)] + words(rising, from: 0.6),
                                 [(0, "hold near the bottom"), (0.6, "first sound"), (1.3, "first words confirmed")]))
                await clear()
            } else {
                Self.report("17e-glass-above: no glass near the bottom where the paper hangs above the pointer")
            }
            // 17f-glass-cancel. A cancel while listening: the drop and the paper go together.
            if let again = glassGap() {
                _ = await listeningNow(hold(at: again), settle: 1.0)
                await film(scene("17f-glass-cancel", Motion.dictationRetract + 0.3, 0.03,
                                 area: crop(paper(at: again).paper(height: side)),
                                 [(0, { coordinator.boardDictationCancelled() })],
                                 [(0, "cancelled: the drop and the paper go")]))
                await clear()
            }
            // 17k-glass-same-colour. The paper hangs partly over a card of its own colour: its fine edge and its
            // lifted shadow keep the two sheets apart (the owner's note of Nov 18). A cancel ends it; nothing is
            // written.
            if let same = glassGap() {
                let twin = listening()
                twin.colorIndex = board.cards[1].colorIndex
                let onSame = hold(at: same)
                await film(scene("17k-glass-same-colour", 2.4, 0.1, area: arriveArea,
                                 [(0, { begin(onSame, twin) } as @MainActor () -> Void)] + words(twin, from: 0.6),
                                 [(0, "hold: the paper takes the colour of the card under it"), (1.3, "first words confirmed")]))
                coordinator.boardDictationCancelled()
                await clear()
            }
        } else {
            Self.report("17c-glass-arrive: no point in the gap after card 2 is glass")
        }

        // MARK: From the toolbar

        // A pinned card first, so the deal shows the first place after the pinned ones; unpinned after the scenes.
        var pinnedHere: String?
        if !board.cards.contains(where: \.pinned), let last = board.cards.last?.id {
            tuning.filmSlowdown = 1
            coordinator.checkPerform(.togglePin, on: last)
            pinnedHere = last
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
            tuning.filmSlowdown = slowdown
        }
        let onToolbar = hold(at: board.shoeFinal.center)
        if case .toolbar = onToolbar.kind {
            let first = board.cards.filter(\.pinned).count
            let dealt = (max(0, first - 1)...min(first + 2, board.cards.count - 1)).map(drawn)
            let toolbarArea = crop(dealt.reduce(toolbar) { $0.union($1) })
            // 17g-toolbar-deal. A new card is dealt from the toolbar to the first place after the pinned ones, the
            // others move over, and it wears the drop; the words fill it from the top. It does not open in Focus.
            let session = listening()
            await film(scene("17g-toolbar-deal", 2.4, 0.05, area: toolbarArea,
                             [(0, { begin(onToolbar, session) } as @MainActor () -> Void)] + words(session, from: 0.8),
                             [(0, "hold: a new card is dealt, wearing the drop"), (0.8, "first sound"),
                              (1.5, "first words confirmed")]))
            // 17h-toolbar-flyback. The same session cancelled: the unsaved card goes back into the toolbar, the drop
            // goes, and the others close up. Nothing was written.
            await film(scene("17h-toolbar-flyback", max(Motion.boardDictationFlyBack, Motion.dictationRetract) + 0.8, 0.04,
                             area: toolbarArea, [(0, { coordinator.boardDictationCancelled() })],
                             [(0, "cancelled: the card flies back, the others close up")]))
            await clear()
        } else {
            Self.report("17g-toolbar-deal: the board does not call the toolbar's centre the toolbar")
        }
        if let pinnedHere {
            tuning.filmSlowdown = 1
            coordinator.checkPerform(.togglePin, on: pinnedHere)
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        tuning.filmSlowdown = slowdown

        // MARK: At the caret in Focus

        // Card 1 opens in Focus at normal speed, and the caret goes after the first word of its first line, so the
        // words show the spaces the caret rule adds. A hold anywhere is the caret's while Focus is open (plan R2).
        tuning.filmSlowdown = 1
        coordinator.checkFocus(0)
        try? await Task.sleep(for: .seconds(0.8))
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.4))
        tuning.filmSlowdown = slowdown
        if let focus = board.focus, let editor = coordinator.checkEditor {
            let original = editor.string
            let firstLine = String(original.prefix { !$0.isNewline }) as NSString
            let space = firstLine.range(of: " ")
            editor.setSelectedRange(NSRange(location: space.location != NSNotFound ? space.location : firstLine.length, length: 0))
            let onCaret = hold(at: CGPoint(x: board.screenSize.width / 2, y: board.screenSize.height / 2))
            if case .caret = onCaret.kind, let note = onCaret.noteID, note == focus.document.id {
                // The editor, with room above for the drop on its top edge.
                let editorArea = crop(focus.finalFrame)
                // 17i-focus-caret. The drop sits on the editor's top edge, and the words arrive at the caret, the
                // provisional ones lighter, unsaved. The editor shows them, as the dictation controller feeds it.
                let session = listening()
                let atCaret = words(session, from: 0.5).map { time, change in
                    (time, {
                        change()
                        coordinator.boardDictationWords(confirmed: session.confirmed, provisional: session.provisional)
                    } as @MainActor () -> Void)
                }
                await film(scene("17i-focus-caret", 2.0, 0.05, area: editorArea,
                                 [(0, { begin(onCaret, session) } as @MainActor () -> Void)] + atCaret,
                                 [(0, "hold in Focus: the drop on the editor's top edge"), (0.5, "first sound"),
                                  (1.2, "first words confirmed at the caret")]))
                // 17j-toast-over-focus. The same session saved: the words go in as one edit, the tick shows, and the
                // toast "Added to sticky · Undo" shows over Focus. The whole board, so the toast is in the frame.
                var committed: String?
                let held = Motion.boardDictationHold
                await film(scene("17j-toast-over-focus", held + 1.0, 0.1,
                                 area: crop(CGRect(origin: .zero, size: board.screenSize)),
                                 [(0, {
                                     save(session) {
                                         let saved = coordinator.addDictatedAtCaret(heard, of: note)
                                         committed = editor.string
                                         return saved
                                     }
                                 })],
                                 [(0, "saved at the caret: the tick, and the toast over Focus"),
                                  (held, "the drop goes; the toast stays")]))
                // Back to the sticky as it was, at normal speed: the toast's Undo goes through the editor (R16); if
                // the toast has gone already, the editor's own undo takes the one dictation step out.
                tuning.filmSlowdown = 1
                if !coordinator.checkUndoToast(), let committed, editor.string == committed { editor.undo(nil) }
                await clear()
                if editor.string != original {
                    Self.report("17j-toast-over-focus: the sticky in Focus was not put back as it was")
                }
            } else {
                Self.report("17i-focus-caret: the board does not call a hold in Focus the caret of that sticky")
            }
        } else {
            Self.report("17i-focus-caret: card 1 did not open in Focus")
        }
        // Focus is closed at normal speed, so the board is left as the scenes before left it.
        tuning.filmSlowdown = 1
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.8))
        tuning.filmSlowdown = slowdown
    }

    /// 18. Switching workspaces (visual pass block 1). Three boards: Main with the twelve stickies, Shopping and Work
    /// with a few each. `board-switch`: Main to Shopping, the cards gather into the shoe and Shopping is dealt.
    /// `board-move`: Shopping's first card moved to Work flies into Work's bubble, which pulses. Then both again
    /// under Reduce Motion (the spread reads it when it opens, so it is opened again): fades only, no pulse.
    private func workspaceScenes() async {
        let tuning = MotionTuning.shared
        tuning.filmSlowdown = 1
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        guard let shopping = coordinator.checkCreateBoard("Shopping") else {
            Self.report("18-board-switch: could not make the boards")
            return
        }
        for text in ["Groceries\nMilk, eggs and bread", "Hardware store\nPicture hooks", "Pharmacy\nRefill",
                     "Gift for Sam\nA book"] { coordinator.saveDictated(text) }
        guard let work = coordinator.checkCreateBoard("Work") else { return }
        for text in ["Standup\nShip the export fix", "Review\nThe new layout", "Call back\nThe printer people"] {
            coordinator.saveDictated(text)
        }
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))

        func open() async {
            coordinator.filmShortcut()
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        func close() async {
            tuning.filmSlowdown = 1
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        /// The toolbar and the first row: the bubble the card flies into, and where it starts.
        func moveArea(_ model: SpreadModel) -> CGRect {
            let screen = NSScreen.main!.frame
            let shoe = model.shoeFinal.frame
            let row = model.layout.slots.first.map { $0.offsetBy(dx: 0, dy: -model.scrollOffset) } ?? shoe
            let area = shoe.union(row).insetBy(dx: -model.layout.side * 0.4, dy: -model.layout.side * 0.2)
            return CGRect(x: screen.minX + area.minX, y: screen.maxY - area.maxY, width: area.width, height: area.height)
                .intersection(screen).integral
        }
        func scenes(_ suffix: String) async {
            guard let model = coordinator.checkSpreadModel else { return }
            tuning.filmSlowdown = slowdown
            await film(FilmScene(name: "18-board-switch\(suffix)", region: .screen, duration: 1.4, step: 0.07,
                                 actions: [(0, { [coordinator] in coordinator.checkBoardCommand(.select(shopping.id)) })],
                                 markers: [(0, "Shopping chosen")], sheetOnly: true))
            tuning.filmSlowdown = 1
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
            guard let first = coordinator.checkSpreadModel?.cards.first else { return }
            tuning.filmSlowdown = slowdown
            await film(FilmScene(name: "18a-board-move\(suffix)", region: .crop(moveArea(model)), duration: 0.7,
                                 step: 0.035,
                                 actions: [(0, { [coordinator] in coordinator.checkPerform(.moveToBoard(work.id), on: first.id) })],
                                 markers: [(0, "Move to Work")], sheetOnly: true))
            tuning.filmSlowdown = 1
            _ = coordinator.checkUndo()
            coordinator.checkBoardCommand(.select(NoteBoard.mainID))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
        }
        await open()
        await scenes("")
        await close()
        let before = tuning.reduceMotionOverride
        tuning.reduceMotionOverride = true
        await open()
        if coordinator.checkSpreadModel?.reduced == true {
            await scenes("-reduced")
        } else {
            Self.report("18-board-switch-reduced: the spread did not reopen with Reduce Motion")
        }
        await close()
        tuning.reduceMotionOverride = before
        tuning.filmSlowdown = slowdown
    }

    /// 19. Remind Me… (visual pass block 2: Reminders). The bar under a card whose text holds a date; Add, and the bar
    /// shrinks into the card's bell, which fades in and pulses once. Then under Reduce Motion (the spread reads it when
    /// it opens, so it is opened again): the bar fades out and the bell fades in, no pulse. Each reminder goes to a
    /// writer that keeps nothing. Each pass has its own sticky: the slowed film outlasts the Undo offer.
    private func reminderScenes() async {
        let tuning = MotionTuning.shared
        tuning.filmSlowdown = 1
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        let writer = FilmReminderWriter()
        writer.hasAccess = true
        coordinator.checkUseReminderWriter(writer)
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        guard let first = coordinator.saveDictated("Book the car service Thursday at 9 AM\nAsk for a courtesy car"),
              let second = coordinator.saveDictated("Call the plumber Thursday at 9 AM\nThe kitchen tap") else {
            Self.report("19-reminder-add: could not make the sticky")
            return
        }
        func open() async {
            coordinator.filmShortcut()
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        func close() async {
            tuning.filmSlowdown = 1
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        func scene(_ suffix: String, _ note: UUID) async {
            coordinator.checkPerform(.remind(nil), on: note.uuidString)
            try? await Task.sleep(for: .seconds(0.6))
            guard let model = coordinator.checkSpreadModel, let area = reminderArea(model, card: note) else {
                Self.report("19-reminder-add\(suffix): the card or the bar was not on the board")
                return
            }
            tuning.filmSlowdown = slowdown
            var add = FilmScene(name: "19-reminder-add\(suffix)", region: .crop(area), duration: 0.7, step: 0.035,
                                actions: [(0, { [coordinator] in coordinator.checkAddReminder(to: note) })],
                                markers: [(0, "Add")], sheetOnly: true)
            add.scaleOverride = 1
            await film(add)
            tuning.filmSlowdown = 1
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        await open()
        await scene("", first)
        await close()
        let before = tuning.reduceMotionOverride
        tuning.reduceMotionOverride = true
        await open()
        if coordinator.checkSpreadModel?.reduced == true {
            await scene("-reduced", second)
        } else {
            Self.report("19-reminder-add-reduced: the spread did not reopen with Reduce Motion")
        }
        await close()
        tuning.reduceMotionOverride = before
        tuning.filmSlowdown = slowdown
    }

    /// 20 and 21. The Done pile (visual pass block 4). Mark Done from a card's foot: the tick fills and pops, the card
    /// flies up into the toolbar's Done control, and the control pulses as it takes it. Then Restore from the pile: the
    /// card flies into the open board's bubble, which pulses. Then both under Reduce Motion (the spread reads it when it
    /// opens, so it is opened again): the tick fills, and the card fades where it is. Each pass has its own stickies:
    /// the slowed film outlasts the Undo offer.
    private func doneScenes() async {
        let tuning = MotionTuning.shared
        tuning.filmSlowdown = 1
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        coordinator.checkBoardCommand(.select(NoteBoard.mainID))
        func open() async {
            coordinator.filmShortcut()
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        func close() async {
            tuning.filmSlowdown = 1
            if coordinator.checkSpreadModel?.showsDone == true { coordinator.checkEscape() }
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        /// The toolbar and the card's slot, where it starts.
        func area(_ model: SpreadModel, _ id: UUID) -> CGRect? {
            guard let index = model.cards.firstIndex(where: { $0.id == id.uuidString }),
                  model.layout.slots.indices.contains(model.place(of: index)) else { return nil }
            let screen = NSScreen.main!.frame
            let slot = model.layout.slots[model.place(of: index)].offsetBy(dx: 0, dy: -model.scrollOffset)
            let area = model.shoeFinal.frame.union(slot).insetBy(dx: -model.layout.side * 0.3, dy: -24)
            return CGRect(x: screen.minX + area.minX, y: screen.maxY - area.maxY, width: area.width, height: area.height)
                .intersection(screen).integral
        }
        func passes(_ suffix: String, mark: UUID, restore: UUID) async {
            guard let model = coordinator.checkSpreadModel, let markArea = area(model, mark) else {
                Self.report("20-mark-done\(suffix): the card was not on the board")
                return
            }
            // As a click on the tick in the card's foot: the card is under the pointer, and the foot is kept.
            model.hoveredID = mark.uuidString
            try? await Task.sleep(for: .seconds(0.4))
            let glyphs = ["pin"] + (model.colourPicking ? ["paintpalette"] : []) + [Theme.doneGlyph]
            tuning.filmSlowdown = slowdown
            await film(FilmScene(name: "20-mark-done\(suffix)", region: .crop(markArea), duration: 0.9, step: 0.03,
                                 actions: [(0, { [coordinator] in
                                     coordinator.checkSpreadModel?.footerTick =
                                         (mark.uuidString, FlyingFooter(glyphs: glyphs))
                                     coordinator.checkPerform(.markDone, on: mark.uuidString)
                                 })],
                                 markers: [(0, "click the tick"), (Motion.doneTickHold, "the card flies"),
                                           (Motion.doneTickHold + Motion.values.boardMoveFlight, "the control pulses")],
                                 sheetOnly: true))
            tuning.filmSlowdown = 1
            coordinator.filmFinishNow()
            // The second sticky goes into the pile at normal speed, then the pile opens.
            coordinator.checkPerform(.markDone, on: restore.uuidString)
            coordinator.filmFinishNow()
            coordinator.checkFind(.showDone)
            try? await Task.sleep(for: .seconds(0.8))
            guard let pile = coordinator.checkSpreadModel, let restoreArea = area(pile, restore) else {
                Self.report("21-restore\(suffix): the card was not in the pile")
                return
            }
            tuning.filmSlowdown = slowdown
            await film(FilmScene(name: "21-restore\(suffix)", region: .crop(restoreArea), duration: 0.7, step: 0.03,
                                 actions: [(0, { [coordinator] in coordinator.checkPerform(.restoreDone, on: restore.uuidString) })],
                                 markers: [(0, "Restore"), (Motion.values.boardMoveFlight, "the pill pulses")],
                                 sheetOnly: true))
            tuning.filmSlowdown = 1
            coordinator.filmFinishNow()
        }
        guard let mark = coordinator.saveDictated("Book the eye test\nAny weekday morning"),
              let restore = coordinator.saveDictated("Renew the parking permit\nThe form is online"),
              let markReduced = coordinator.saveDictated("Water the window boxes\nAfter sunset"),
              let restoreReduced = coordinator.saveDictated("Order more printer paper\nA4, two boxes") else {
            Self.report("20-mark-done: could not make the stickies")
            return
        }
        await open()
        await passes("", mark: mark, restore: restore)
        await close()
        let before = tuning.reduceMotionOverride
        tuning.reduceMotionOverride = true
        await open()
        if coordinator.checkSpreadModel?.reduced == true {
            await passes("-reduced", mark: markReduced, restore: restoreReduced)
        } else {
            Self.report("20-mark-done-reduced: the spread did not reopen with Reduce Motion")
        }
        await close()
        tuning.reduceMotionOverride = before
        tuning.filmSlowdown = slowdown
    }

    /// Visual pass block 5: a small board of three fresh stickies in one row, with empty glass around them for a
    /// tear-off. The board is chosen, so the spread opens on it.
    private func keepBoard(_ name: String, _ texts: [String]) -> [UUID]? {
        guard let board = coordinator.checkCreateBoard(name) else { return nil }
        coordinator.checkBoardCommand(.select(board.id))
        let ids = texts.compactMap { coordinator.saveDictated($0) }
        return ids.count == texts.count ? ids : nil
    }

    /// Where a carried card tears off: past the keep margin, beside the row or below it.
    private static func tearPoint(_ model: SpreadModel, _ index: Int) -> CGPoint {
        let bounds = model.layout.slots.reduce(CGRect.null) { $0.union($1) }
        let side = model.layout.side
        let margin = Theme.tearOffMargin(cardWidth: side)
        let slot = model.layout.slots[model.place(of: index)]
        // Beside the row on the trailing side when the screen has room for the whole carried card, else below it.
        let leading = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let beside = leading ? bounds.minX - margin - side * 0.7 : bounds.maxX + margin + side * 0.7
        if beside - side * 0.65 > 0, beside + side * 0.65 < model.screenSize.width {
            return CGPoint(x: beside, y: slot.midY + side * 0.2)
        }
        // As high as keeps the whole carried card on the screen, and never inside the margin.
        let low = min(bounds.maxY + margin + side * 0.6, model.screenSize.height + model.scrollOffset - side * 0.62)
        return CGPoint(x: slot.midX + side * 0.35, y: max(low, bounds.maxY + margin + 6))
    }

    /// The board's area around the row and the place a tear-off drops, in screen coordinates (bottom-left origin).
    private func keepArea(_ model: SpreadModel, _ index: Int) -> CGRect {
        let screen = NSScreen.main!.frame
        let bounds = model.layout.slots.reduce(CGRect.null) { $0.union($1) }
        let tear = Self.tearPoint(model, index)
        let paper = Theme.outStickyMetrics
        let carried = model.layout.side * Theme.carriedScale * Theme.tearOffLiftScale * 1.15
        let area = bounds.union(CGRect(x: tear.x - paper.width / 2, y: tear.y - 40, width: paper.width, height: paper.width))
            .union(CGRect(x: tear.x - carried / 2, y: tear.y - carried / 2, width: carried, height: carried))
            .insetBy(dx: -model.layout.side * 0.3, dy: -32).offsetBy(dx: 0, dy: -model.scrollOffset)
        return CGRect(x: screen.minX + area.minX, y: screen.maxY - area.maxY, width: area.width, height: area.height)
            .intersection(screen).integral
    }

    /// The Keep on Screen stills (visual pass block 5), light and dark: a card carried over the glass where a drop
    /// tears off, with its "Keep on Screen" hint; the board after the drop, the card in its out look beside a pinned
    /// one, with the paper's stand-in where the paper went; and the question at launch. Only the spread is
    /// photographed: on screen the kept paper is under the open board. Last of the stills.
    private func keepStills() async {
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            guard let ids = keepBoard(name == "light" ? "Desk" : "Studio",
                                      ["Call the dentist\nAsk about Thursday", "Pick up the dry cleaning\nTicket 41",
                                       "Plan the weekend\nMarket on Saturday"]) else {
                Self.report("keep stills: could not make the stickies")
                return
            }
            coordinator.filmBegin()
            coordinator.prewarmSpread()
            try? await Task.sleep(for: .seconds(0.8))
            await openPeekInstantly()
            coordinator.filmClickPeek()
            try? await Task.sleep(for: .seconds(0.3))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.8))
            guard let model = coordinator.checkSpreadModel,
                  let index = model.cards.firstIndex(where: { $0.id == ids[0].uuidString }) else {
                Self.report("keep stills: the card was not on the board")
                return
            }
            coordinator.checkPerform(.togglePin, on: ids[2].uuidString)
            coordinator.filmFinishNow()
            let area = keepArea(model, index)
            for (_, step) in carry(from: index, to: { Self.tearPoint($0, index) }, carry: 0.3, drop: 10, tearOff: true).dropLast() {
                step()
                try? await Task.sleep(for: .milliseconds(25))
            }
            try? await Task.sleep(for: .seconds(0.6))
            if !model.tearOffReady { Self.report("tear-hint-\(name): the hint is not shown") }
            still("tear-hint-\(name)", region: .crop(area), scale: 2, windows: coordinator.filmWindows)
            model.dragEnded(cardID: ids[0].uuidString)
            try? await Task.sleep(for: .seconds(1.0))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.4))
            still("out-ghost-\(name)", region: .crop(area), scale: 2, windows: coordinator.filmWindows)
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.5))
            dictation.out.putAwayAll()
            try? await Task.sleep(for: .seconds(0.5))
            guard let screen = NSScreen.main else { return }
            let question = KeptStickiesQuestion(count: 3, on: screen)
            question.filmPresent()
            try? await Task.sleep(for: .seconds(0.8))
            still("launch-question-\(name)", region: .crop(question.panel.frame), scale: 3, windows: [question.panel])
            question.dismiss()
            try? await Task.sleep(for: .seconds(0.4))
        }
    }

    /// 22 to 24. Keep on Screen (visual pass block 5). 22: a card carried onto empty glass rises a little and shows
    /// its hint; on release the picture straightens and becomes the paper, and the card's place shows the out look.
    /// 23: Keep on Screen from the menu flies the card to its paper; then Put Away fades the out look back. 24: the
    /// question at launch drops in, then leaves. Each pass has its own small board of fresh stickies. Only the spread
    /// is photographed in 22 and 23: on screen the paper is under the open board until it closes.
    private func keepScenes() async {
        let tuning = MotionTuning.shared
        tuning.filmSlowdown = 1
        if coordinator.checkSpreadModel?.focus != nil { coordinator.checkEscape() }
        coordinator.filmEscape()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.6))
        func open() async {
            coordinator.filmShortcut()
            try? await Task.sleep(for: .seconds(0.4))
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
        }
        func close() async {
            tuning.filmSlowdown = 1
            coordinator.filmEscape()
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.6))
            dictation.out.putAwayAll()
            try? await Task.sleep(for: .seconds(0.6))
        }
        func passes(_ suffix: String, _ board: String) async {
            guard let ids = keepBoard(board, ["Call the dentist\nAsk about Thursday",
                                              "Pick up the dry cleaning\nTicket 41",
                                              "Plan the weekend\nMarket on Saturday"]) else {
                Self.report("22-tear-off\(suffix): could not make the stickies")
                return
            }
            await open()
            guard let model = coordinator.checkSpreadModel,
                  let index = model.cards.firstIndex(where: { $0.id == ids[0].uuidString }) else {
                Self.report("22-tear-off\(suffix): the card was not on the board")
                await close()
                return
            }
            if !suffix.isEmpty, !model.reduced { Self.report("22-tear-off\(suffix): the spread is not reduced") }
            let area = keepArea(model, index)
            let carry = 0.5, drop = 1.0
            tuning.filmSlowdown = slowdown
            var tear = FilmScene(name: "22-tear-off\(suffix)", region: .crop(area), duration: drop + 0.45, step: 0.025,
                                 actions: self.carry(from: index, to: { Self.tearPoint($0, index) }, carry: carry,
                                                     drop: drop, tearOff: true),
                                 markers: [(0, "press"), (carry, "over the glass: the hint"), (drop, "release"),
                                           (drop + Motion.keptPaperTear.response, "the paper")],
                                 sheetOnly: true)
            tear.withoutOut = true
            await film(tear)
            tuning.filmSlowdown = 1
            coordinator.filmFinishNow()
            try? await Task.sleep(for: .seconds(0.4))
            guard model.cards.contains(where: { $0.id == ids[1].uuidString }) else {
                Self.report("23-keep-on-screen\(suffix): the card was not on the board")
                await close()
                return
            }
            tuning.filmSlowdown = slowdown
            var keep = FilmScene(name: "23-keep-on-screen\(suffix)", region: .screen, duration: 1.0, step: 0.03,
                                 actions: [(0, { [coordinator] in
                                     coordinator.checkPerform(.keepOnScreen, on: ids[1].uuidString)
                                 }), (0.55, { [dictation] in dictation.out.putAwayAll() })],
                                 markers: [(0, "Keep on Screen"), (Motion.keptPaperMenu.response, "the paper"),
                                           (0.55, "Put Away All: the out look fades")],
                                 sheetOnly: true)
            keep.withoutOut = true
            await film(keep)
            tuning.filmSlowdown = 1
            coordinator.filmFinishNow()
            await close()
            guard let screen = NSScreen.main else { return }
            let question = KeptStickiesQuestion(count: 3, on: screen)
            let frame = question.panel.frame
            tuning.filmSlowdown = slowdown
            var ask = FilmScene(name: "24-launch-question\(suffix)", region: .crop(frame), duration: 1.0, step: 0.025,
                                actions: [(0, { question.filmPresent() }), (0.75, { question.dismiss() })],
                                markers: [(0, "launch"), (0.75, "answered: it leaves")], sheetOnly: true)
            ask.extraWindows = [question.panel]
            await film(ask)
            tuning.filmSlowdown = 1
        }
        await passes("", "Desk")
        let before = tuning.reduceMotionOverride
        tuning.reduceMotionOverride = true
        await passes("-reduced", "Studio")
        tuning.reduceMotionOverride = before
        tuning.filmSlowdown = slowdown
    }

    /// The gap after card `index`: half-way to the next card in its row, or as far past its edge at a row's end.
    private static func gap(after index: Int, in model: SpreadModel) -> CGPoint {
        let slots = model.layout.slots, slot = slots[index]
        let spacing = slots[1].minX - slots[0].maxX
        if slots.indices.contains(index + 1), abs(slots[index + 1].midY - slot.midY) < 1 {
            return CGPoint(x: (slot.maxX + slots[index + 1].minX) / 2, y: slot.midY)
        }
        return CGPoint(x: slot.maxX + spacing / 2, y: slot.midY)
    }

    /// The part of the screen around two cards, for a close-up, in screen coordinates (bottom-left origin).
    private func closeUp(_ model: SpreadModel, _ a: Int, _ b: Int) -> CGRect {
        let screen = NSScreen.main!.frame
        let pad = model.layout.side * 0.6
        let board = model.layout.slots[a].union(model.layout.slots[b]).insetBy(dx: -pad, dy: -pad)
        let top = board.minY - model.scrollOffset
        return CGRect(x: screen.minX + board.minX, y: screen.maxY - top - board.height, width: board.width, height: board.height)
            .intersection(screen)
    }

    /// A hand's drag, played to the spread's model: a press on card `from`, a quick carry in twelve movements
    /// to a point on the board (`to`), a rest there, and the release at `drop`.
    private func carry(from: Int, to: @escaping @MainActor (SpreadModel) -> CGPoint, carry: Double,
                       drop: Double, tearOff: Bool = false) -> [(Double, @MainActor () -> Void)] {
        let steps = 12
        var actions: [(Double, @MainActor () -> Void)] = (0...steps).map { step in
            (carry * Double(step) / Double(steps), { [coordinator] in
                guard let model = coordinator.checkSpreadModel, model.cards.indices.contains(from) else { return }
                model.tearOffModifier = tearOff
                let a = model.layout.slots[from], b = to(model)
                let share = CGFloat(step) / CGFloat(steps)
                let y = a.midY + (b.y - a.midY) * share - model.scrollOffset
                model.dragChanged(cardID: model.drag?.cardID ?? model.cards[from].id,
                                  press: CGPoint(x: a.midX, y: a.midY - model.scrollOffset),
                                  location: CGPoint(x: a.midX + (b.x - a.midX) * share, y: y),
                                  speed: step == steps ? 0 : (b.x - a.midX) / carry)
            })
        }
        actions.append((drop, { [coordinator] in
            guard let model = coordinator.checkSpreadModel, let id = model.drag?.cardID else { return }
            model.dragEnded(cardID: id)
        }))
        return actions
    }

    private func openPeekInstantly() async {
        coordinator.filmBegin()
        coordinator.filmTrigger()
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.4))
    }

    private func film(_ scene: FilmScene) async {
        try? await Task.sleep(for: .seconds(0.4)) // let the previous scene's windows settle
        var pending = scene.actions
        var frames: [Frame] = []
        let start = CACurrentMediaTime()
        while true {
            // Times count from the first action; the frames before it show the starting state.
            let t = (CACurrentMediaTime() - start) / slowdown - FilmScene.lead
            while let next = pending.first, next.0 <= t {
                pending.removeFirst()
                next.1()
                coordinator.hideForFilm()
            }
            if t > scene.duration { break }
            if let last = frames.last, t - last.t < scene.spacing {
                try? await Task.sleep(for: .milliseconds(1))
                continue
            }
            frames.append(Frame(t: t, shots: photograph(scene)))
            try? await Task.sleep(for: .milliseconds(2)) // let SwiftUI draw the next animation frame
        }
        if !scene.settles { coordinator.filmFinishNow() }
        let shots = frames.map(\.shots.count)
        Self.report("\(scene.name): \(frames.count) frames, windows per frame \(shots.min() ?? 0)–\(shots.max() ?? 0)")
        Darkroom(scene: scene, frames: frames, slowdown: slowdown, out: out).develop()
        Self.report("\(scene.name): developed")
    }

    static func report(_ line: String) {
        FileHandle.standardError.write(Data("ZtickiesFilm \(line)\n".utf8))
    }

    /// Photographs the part of each visible window that lies inside the scene's area.
    private func photograph(_ scene: FilmScene, windows only: [NSWindow]? = nil) -> [Shot] {
        let area = scene.area(on: NSScreen.main!)
        // The listening window only in the listening scenes: elsewhere it is empty and transparent.
        let listening = scene.listening ? dictation.window.map { [$0.panel as NSWindow] } ?? [] : []
        // The out stickies' panels and their live flights (plan 2026-11-18 task 14), in every scene: none is out
        // outside the 16-series.
        let out = scene.withoutOut ? [] : dictation.out.filmWindows
        return (only ?? coordinator.filmWindows + listening + out + scene.extraWindows).compactMap { window in
            let part = window.frame.intersection(area)
            guard window.isVisible, !part.isEmpty, let view = window.contentView else { return nil }
            let rect = view.convert(window.convertFromScreen(part), from: nil)
            guard let image = Self.render(view, rect: rect, scale: scene.scale) else { return nil }
            return Shot(image: image, frame: part, isPeek: window.title == "Ztickies Peek")
        }
    }

    private static func render(_ view: NSView, rect: CGRect, scale: CGFloat) -> CGImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width * scale),
                                         pixelsHigh: Int(rect.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = rect.size
        view.cacheDisplay(in: rect, to: rep)
        return rep.cgImage
    }
}

/// The out-sticky scenes' set (plan 2026-11-18 task 14): the check hooks hold the pointer, the other-input count
/// and the keep still, so nothing real (the person's mouse, keys, or the real-time clock) changes a scene. Each
/// sticky is made up at normal speed before its scene; `end()` puts the hooks back and every sticky away.
@MainActor
private final class OutStage {
    typealias ID = OutStickies.ID
    let dictation: DictationController
    let coordinator: OverlayCoordinator
    let screen: NSScreen
    /// The film's slowdown, put back after each step made at normal speed.
    let slowdown: Double
    var out: OutStickyController { dictation.out }
    /// The pointer a sticky is born under: right of the bead and under it, so the drop's flight shows.
    let tip: CGPoint
    /// The pointer in the away zone at the top-centre (as the dictation check's carry).
    let awayPoint: CGPoint
    private var hintsBefore = 0
    private var carryFrom: CGPoint?
    private var carryBy: CGVector?

    init(dictation: DictationController, coordinator: OverlayCoordinator, screen: NSScreen, slowdown: Double) {
        self.dictation = dictation
        self.coordinator = coordinator
        self.screen = screen
        self.slowdown = slowdown
        let frame = screen.frame, top = ScreenResolver.topInset(of: screen)
        tip = CGPoint(x: frame.midX + 150, y: frame.maxY - top - 110)
        awayPoint = CGPoint(x: frame.midX, y: frame.maxY - top - 40)
    }

    // MARK: The camera

    /// The panel of a sticky born under `tip`, in global points.
    func window(tip: CGPoint) -> CGRect {
        let placement = OutStickyGeometry.birth(tip: tip, screen: screen.frame, visible: screen.visibleFrame,
                                                topInset: ScreenResolver.topInset(of: screen),
                                                metrics: Theme.outStickyMetrics)
        return OutStickyGeometry.windowFrame(placement, visible: screen.visibleFrame, metrics: Theme.outStickyMetrics)
    }

    var window: CGRect { window(tip: tip).intersection(screen.frame).integral }

    /// The film's crop: the panel, and with the bead, the screen's top-centre and the panel carried there.
    func area(tip: CGPoint, withBead: Bool) -> CGRect {
        let panel = window(tip: tip)
        guard withBead else { return panel.intersection(screen.frame).integral }
        let frame = screen.frame
        let column = CGRect(x: frame.midX - 90, y: panel.minY, width: 180, height: frame.maxY - panel.minY)
        return panel.union(panel.offsetBy(dx: frame.midX - tip.x, dy: 0)).union(column).intersection(frame).integral
    }

    var area: CGRect { area(tip: tip, withBead: true) }

    /// A part of the sticky's layout, in global points (y up).
    func part(_ id: ID, _ pick: (OutStickyLayout) -> CGRect) -> CGRect? {
        guard let panel = out.checkPanel(id), let model = out.checkModel(id) else { return nil }
        let rect = pick(model.layout), frame = panel.frame
        return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Set up and put back

    func begin() {
        hintsBefore = Preferences.dictationHints
        out.checkHoldsPointer = true
        out.checkInputCount = 0
        // The rules' clocks run in real time, not the film's slowed time: no sticky goes up by itself here.
        out.checkKeep = 3600
        out.checkPointer = tip
    }

    func end() async {
        await clear()
        out.checkKeep = nil
        out.checkInputCount = nil
        out.checkPointer = nil
        out.checkPointerMoved(NSEvent.mouseLocation)
        out.checkHoldsPointer = false
        Preferences.dictationHints = hintsBefore
    }

    /// At normal speed: every sticky goes (a dictating one is cancelled, the others go up) and its flight ends.
    func clear() async {
        await normal(0) {
            out.checkPointerOn(nil)
            for sticky in out.checkStickies where sticky.phase == .dictating { out.cancelled(sticky.id) }
            out.putAwayAll()
        }
        MotionTuning.shared.filmSlowdown = 1
        for _ in 0..<40 {
            out.finishFlights()
            if out.checkStickies.isEmpty, out.filmWindows.isEmpty { break }
            try? await Task.sleep(for: .seconds(0.1))
        }
        coordinator.filmFinishNow()
        try? await Task.sleep(for: .seconds(0.3))
        MotionTuning.shared.filmSlowdown = slowdown
    }

    /// `body`, then `seconds` of settling, at normal speed.
    private func normal(_ seconds: Double, _ body: () -> Void) async {
        MotionTuning.shared.filmSlowdown = 1
        body()
        if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
        MotionTuning.shared.filmSlowdown = slowdown
    }

    // MARK: A sticky

    /// A made-up dictation: the out sticky's words and loudness come from here, not from an engine.
    func session(confirmed: String = "", provisional: String = "", loudness: Double = 0) -> ListeningModel {
        let session = ListeningModel()
        session.stage = .listening
        session.place = .pointer
        session.colorIndex = Preferences.newColorIndex
        session.tilt = Theme.listeningSlipTilt * LoosePaper.aLittle.tiltFactor
        hear(session, loudness: loudness, confirmed: confirmed, provisional: provisional)
        return session
    }

    func hear(_ session: ListeningModel, loudness: Double, confirmed: String? = nil, provisional: String? = nil) {
        session.loudness = loudness
        if loudness >= Theme.listeningSoundFloor { session.heardSound = true }
        if let confirmed { session.confirmed = confirmed }
        if let provisional { session.provisional = provisional }
    }

    /// The hold starts: a sticky under `tip` (or `point`), its drop flying down from the bead.
    func arrive(_ session: ListeningModel, at point: CGPoint? = nil) -> ID {
        out.arrive(session: session, at: point ?? tip)
    }

    /// The save, naming a made-up note: nothing is written to the store.
    func save(_ id: ID, _ text: String) { out.saved(id, note: UUID(), text: text) }

    func press(_ id: ID) {
        guard let paper = part(id, { $0.paper }) else { return }
        out.checkPress(id, at: CGPoint(x: paper.midX, y: paper.midY))
    }

    /// A press and its release on the paper: a fresh sticky stays.
    func keep(_ id: ID) {
        press(id)
        out.checkRelease(id)
    }

    /// At normal speed, a sticky still dictating with these words, its drop landed.
    func dictatingNow(_ confirmed: String, _ provisional: String) async -> (ID, ListeningModel) {
        let session = session(confirmed: confirmed, provisional: provisional, loudness: 0.4)
        var id: ID?
        await normal(1.2) { id = arrive(session) }
        return (id!, session)
    }

    /// At normal speed, a fresh sticky with these words.
    func freshNow(_ text: String) async -> ID {
        let (id, _) = await dictatingNow(text, "")
        await normal(0.6) { save(id, text) }
        return id
    }

    /// At normal speed, a staying sticky with these words, at rest.
    func stayingNow(_ text: String) async -> ID {
        let id = await freshNow(text)
        await normal(0.6) { keep(id) }
        return id
    }

    /// "Done · Undo" in the paper's place, as marking Done shows it, set on the model; the rules keep it staying.
    func showDeleted(_ id: ID) {
        out.checkModel(id)?.phase = .done
        out.checkPointerOn(id)
    }

    func undoShownDelete(_ id: ID) {
        out.checkModel(id)?.phase = .staying
        out.checkPointerOn(nil)
    }

    /// A hand's carry from the paper's centre, in twelve movements over `over` design seconds, by `by` or to
    /// `to`, then the release at `release`.
    func carry(_ id: ID, by: CGVector? = nil, to: CGPoint? = nil, over: Double,
               release: Double) -> [(Double, @MainActor () -> Void)] {
        let steps = 12
        var actions: [(Double, @MainActor () -> Void)] = [(0, { [self] in
            guard let paper = part(id, { $0.paper }) else { return }
            let start = CGPoint(x: paper.midX, y: paper.midY)
            carryFrom = start
            carryBy = by ?? CGVector(dx: (to?.x ?? start.x) - start.x, dy: (to?.y ?? start.y) - start.y)
            out.checkPress(id, at: start)
        })]
        for step in 1...steps {
            actions.append((over * Double(step) / Double(steps), { [self] in
                guard let from = carryFrom, let by = carryBy else { return }
                let share = CGFloat(step) / CGFloat(steps)
                out.checkDrag(id, to: CGPoint(x: from.x + by.dx * share, y: from.y + by.dy * share))
            }))
        }
        actions.append((release, { [self] in out.checkRelease(id) }))
        return actions
    }
}

/// The film's Reminders: it keeps nothing and never reaches EventKit. `hasAccess` chooses whether the bar shows its
/// privacy line.
@MainActor
private final class FilmReminderWriter: ReminderWriting {
    var hasAccess = false
    private var count = 0

    func add(title: String, notes: String, due: Date) async throws -> String? {
        count += 1
        return "film-reminder-\(count)"
    }

    func remove(_ identifier: String) throws {}
    func forget(_ identifier: String) {}
}

private struct FilmScene {
    /// `crop`: a part of the screen, in screen coordinates (bottom-left origin), photographed at half size.
    enum Region: Equatable { case peek, drop, screen, crop(CGRect) }
    let name: String
    let region: Region
    /// Design seconds to film after the first action.
    let duration: Double
    /// Design seconds between contact-sheet frames.
    let step: Double
    let actions: [(Double, @MainActor () -> Void)]
    let markers: [(Double, String)]
    /// Focus scenes have no measured graph yet: the spread's measurements do not describe them.
    var sheetOnly = false
    /// The scene's motion carries on after its transition ends (the edge water springing back): the film
    /// does not jump to the end state when the time is up.
    var settles = false
    /// The dictation scenes photograph the listening window too.
    var listening = false
    /// Visual pass block 5: windows of the scene's own (the launch question), photographed above the others; and
    /// whether the out stickies' panels are left out, as they are under an open board on screen.
    var extraWindows: [NSWindow] = []
    var withoutOut = false
    /// Peek scenes are photographed at 1 pixel per point; screen scenes at a quarter.
    var scaleOverride: CGFloat?
    var scale: CGFloat {
        if let scaleOverride { return scaleOverride }
        switch region {
        case .peek: return 1
        case .drop: return 4
        case .screen: return 0.25
        case .crop: return 0.5
        }
    }
    /// The least design time between two photographs, to keep memory in bounds.
    var spacing: Double { region == .peek || region == .drop ? 0.002 : 0.004 }
    /// Design seconds filmed before the first action.
    static let lead = 0.03

    /// The area filmed, in screen coordinates (bottom-left origin): the band under the notch, or the screen.
    func area(on screen: NSScreen) -> CGRect {
        switch region {
        case .crop(let rect):
            return rect
        case .screen:
            return screen.frame
        case .peek:
            let width: CGFloat = 720, height: CGFloat = 200
            return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height)
        case .drop:
            let width: CGFloat = 120, height: CGFloat = 150
            return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height)
        }
    }
}

private struct Shot {
    let image: CGImage
    let frame: CGRect
    let isPeek: Bool
}

private struct Frame {
    let t: Double
    let shots: [Shot]
}

// MARK: - Developing: contact sheet, measurements, graph

@MainActor
private struct Darkroom {
    let scene: FilmScene
    let frames: [Frame]
    let slowdown: Double
    let out: URL

    private var screen: NSScreen { NSScreen.main! }

    /// One frame at full size, with no sheet around it.
    func writeStill() {
        guard let frame = frames.first, let image = composite(frame) else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: out.appendingPathComponent("\(scene.name).png"))
    }

    func develop() {
        guard !frames.isEmpty else { return }
        if scene.sheetOnly { writeSheet(); return }
        let rows = frames.map(measure)
        writeCSV(rows)
        writeSheet()
        writeGraph(rows)
    }

    // MARK: Region and compositing

    /// The area shown in each tile, in screen coordinates (bottom-left origin).
    private var region: CGRect { scene.area(on: screen) }

    private func composite(_ frame: Frame) -> CGImage? {
        let scale = scene.scale
        let size = CGSize(width: region.width * scale, height: region.height * scale)
        guard let context = Self.context(size) else { return nil }
        // A neutral desktop with a faint grid, so transparency and fades are visible.
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        context.setFillColor(dark ? CGColor(srgbRed: 0.16, green: 0.19, blue: 0.24, alpha: 1)
                                  : CGColor(srgbRed: 0.80, green: 0.84, blue: 0.89, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setStrokeColor(dark ? CGColor(srgbRed: 0.22, green: 0.26, blue: 0.32, alpha: 1)
                                    : CGColor(srgbRed: 0.70, green: 0.75, blue: 0.82, alpha: 1))
        context.setLineWidth(1)
        let grid = 40 * scale
        for x in stride(from: 0, through: size.width, by: grid) { context.stroke(CGRect(x: x, y: 0, width: 0, height: size.height)) }
        for y in stride(from: 0, through: size.height, by: grid) { context.stroke(CGRect(x: 0, y: y, width: size.width, height: 0)) }
        if let notch = notchRect {
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: (notch.minX - region.minX) * scale, y: (notch.minY - region.minY) * scale,
                                width: notch.width * scale, height: notch.height * scale))
        }
        for shot in frame.shots {
            context.draw(shot.image, in: CGRect(x: (shot.frame.minX - region.minX) * scale,
                                                y: (shot.frame.minY - region.minY) * scale,
                                                width: shot.frame.width * scale, height: shot.frame.height * scale))
        }
        return context.makeImage()
    }

    /// The camera housing, in screen coordinates, drawn black so the bead's position under it reads.
    private var notchRect: CGRect? {
        let s = screen
        guard s.safeAreaInsets.top > 0, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { return nil }
        let height = s.safeAreaInsets.top
        return CGRect(x: s.frame.minX + left.maxX, y: s.frame.maxY - height, width: right.minX - left.maxX, height: height)
    }

    // MARK: Contact sheet

    private func writeSheet() {
        let times = [-FilmScene.lead + 0.005] + Array(stride(from: 0.0, through: scene.duration, by: scene.step))
        let picks = times.compactMap { time in frames.min { abs($0.t - time) < abs($1.t - time) } }
        let tiles = picks.compactMap(composite)
        guard let first = tiles.first else { return }
        let tile = CGSize(width: first.width, height: first.height)
        let columns = scene.region == .peek ? 3 : (scene.region == .drop ? 6 : 4)
        let gap: CGFloat = 8, label: CGFloat = 22, header: CGFloat = 54
        let rowCount = (tiles.count + columns - 1) / columns
        let size = CGSize(width: CGFloat(columns) * (tile.width + gap) + gap,
                          height: header + CGFloat(rowCount) * (tile.height + label + gap) + gap)
        guard let context = Self.context(size) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        Self.text(title, at: CGPoint(x: gap, y: size.height - 26), size: 17, bold: true, in: context)
        Self.text(subtitle, at: CGPoint(x: gap, y: size.height - 46), size: 12, in: context)
        for (index, image) in tiles.enumerated() {
            let column = index % columns, row = index / columns
            let x = gap + CGFloat(column) * (tile.width + gap)
            let top = size.height - header - CGFloat(row) * (tile.height + label + gap)
            Self.text(String(format: "%.0f ms", picks[index].t * 1000), at: CGPoint(x: x, y: top - 16), size: 12, in: context)
            context.draw(image, in: CGRect(x: x, y: top - label - tile.height, width: tile.width, height: tile.height))
        }
        Self.save(context, to: out.appendingPathComponent("\(scene.name)-sheet.png"))
        if UserDefaults.standard.bool(forKey: "ZtickiesFilmFrames") { writeFrames(tiles, times: picks.map(\.t)) }
    }

    /// `-ZtickiesFilmFrames YES`: each tile of the sheet as its own picture, `<scene>-frames/<index>-<ms>.png`
    /// (a time before the first action as `m26`), and `frames.json` with the files in order and the sheet's step.
    private func writeFrames(_ tiles: [CGImage], times: [Double]) {
        let folder = out.appendingPathComponent("\(scene.name)-frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var listed: [[String: Any]] = []
        for (index, (image, time)) in zip(tiles, times).enumerated() {
            let ms = Int((time * 1000).rounded())
            let file = String(format: "%03d-%@.png", index, ms < 0 ? "m\(-ms)" : "\(ms)")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent(file))
            listed.append(["file": file, "ms": ms])
        }
        let json: [String: Any] = ["scene": scene.name, "step": scene.step * 1000, "frames": listed]
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: folder.appendingPathComponent("frames.json"))
        }
    }

    private var title: String { "Ztickies motion film — \(scene.name)" }
    private var subtitle: String {
        let real = frames.count > 1 ? (frames.last!.t - frames.first!.t) / Double(frames.count - 1) * 1000 : 0
        return String(format: "Every %.0f ms of real-speed time. Filmed %.0f× slowed, one photo every %.1f ms of real-speed time on average. Plain surface: glass and blur cannot be photographed inside the app.",
                      scene.step * 1000, slowdown, real)
    }

    // MARK: Measurements

    private struct Row {
        var t: Double
        var values: [String: Double]
    }

    private var seriesNames: [String] {
        switch scene.region {
        case .peek, .drop: ["bottom", "top", "width", "height", "narrowest", "opacity"]
        case .screen, .crop: ["backdrop", "card distance", "card width", "shoe width"]
        }
    }

    private func measure(_ frame: Frame) -> Row {
        switch scene.region {
        case .peek, .drop: Row(t: frame.t, values: frame.shots.first(where: \.isPeek).map(measurePeek) ?? [:])
        case .screen, .crop: Row(t: frame.t, values: frame.shots.first(where: { !$0.isPeek }).map(measureSpread) ?? [:])
        }
    }

    /// The bead and drop: everything at least half opaque inside the peek window, in points from the screen top.
    private func measurePeek(_ shot: Shot) -> [String: Double] {
        guard let pixels = Pixels(shot.image) else { return [:] }
        let cropTop = pixels.height
        var top: Int?, bottom: Int?, widest = 0, peak: UInt8 = 0
        for y in 0..<min(cropTop, pixels.height) {
            var left = -1, right = -1
            for x in 0..<pixels.width where pixels.alpha(x, y) >= 128 {
                if left < 0 { left = x }
                right = x
                peak = max(peak, pixels.alpha(x, y))
            }
            let width = left < 0 ? 0 : right - left + 1
            if width > 0 {
                if top == nil { top = y }
                bottom = y
                widest = max(widest, width)
            }
        }
        guard let top, let bottom else { return ["opacity": 0] }
        // The narrowest row between the top and the bottom: 0 while the drop hangs apart from the bead.
        var neck = Int.max
        for y in top...bottom {
            var count = 0
            for x in 0..<pixels.width where pixels.alpha(x, y) >= 128 { count += 1 }
            neck = min(neck, count)
        }
        return ["top": Double(top), "bottom": Double(bottom + 1), "width": Double(widest),
                "height": Double(bottom - top + 1), "narrowest": Double(neck), "opacity": Double(peak) / 255]
    }

    /// The spread: backdrop opacity at a corner, one tracked card found by its unique paper colour,
    /// and the shoe's width on its centre line.
    private func measureSpread(_ shot: Shot) -> [String: Double] {
        guard let pixels = Pixels(shot.image) else { return [:] }
        let scale = Double(scene.scale)
        var values: [String: Double] = ["backdrop": Double(pixels.alpha(2, pixels.height - 3)) / 255 / 0.96]
        if let (card, target) = trackedCard {
            var minX = Int.max, maxX = -1, sumX = 0, sumY = 0, count = 0
            for y in 0..<pixels.height {
                for x in 0..<pixels.width where pixels.matches(x, y, card, tolerance: 6) {
                    minX = min(minX, x); maxX = max(maxX, x); sumX += x; sumY += y; count += 1
                }
            }
            if count > 4 {
                let cx = Double(sumX) / Double(count) / scale, cy = Double(sumY) / Double(count) / scale
                values["card distance"] = hypot(cx - target.x, cy - target.y)
                values["card width"] = Double(maxX - minX + 1) / scale
            }
        }
        // The shoe's row: count pixels of the plain chrome along the shoe's centre line.
        let shoeY = Int((ScreenResolver.topInset(of: screen) + Theme.shoeGap + Theme.shoeHeight / 2) * scene.scale)
        if shoeY < pixels.height, let chrome = chromeColor {
            var left = -1, right = -1
            for x in 0..<pixels.width where pixels.matches(x, shoeY, chrome, tolerance: 4) {
                if left < 0 { left = x }
                right = x
            }
            values["shoe width"] = left < 0 ? 0 : Double(right - left + 1) / scale
        }
        return values
    }

    /// The card whose paper colour no other dealt card shares, and its slot centre (top-left points).
    private var trackedCard: ((UInt8, UInt8, UInt8), CGPoint)? {
        // Card ids take the paper colours in turn, so the last colour appears once while the deck is
        // at least one round and less than two rounds long.
        let count = MotionTuning.shared.cardCount, papers = Theme.papers.count
        guard count >= papers, count < 2 * papers else { return nil }
        let id = papers - 1
        let layout = SpreadLayout(count: MotionTuning.shared.cardCount, screenSize: screen.frame.size,
                                  topInset: ScreenResolver.topInset(of: screen), metrics: Theme.spreadMetrics,
                                  rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft)
        guard id < layout.slots.count, let rgb = Self.rgb(NSColor(Theme.paper(id, scheme))) else { return nil }
        let slot = layout.slots[id]
        return (rgb, CGPoint(x: slot.midX, y: slot.midY))
    }

    private var scheme: ColorScheme {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    private var chromeColor: (UInt8, UInt8, UInt8)? { Self.rgb(NSColor(Theme.plainChromeFill)) }

    private func writeCSV(_ rows: [Row]) {
        var text = "t_ms," + seriesNames.joined(separator: ",") + "\n"
        for row in rows {
            text += String(format: "%.1f", row.t * 1000)
            for name in seriesNames { text += "," + (row.values[name].map { String(format: "%.2f", $0) } ?? "") }
            text += "\n"
        }
        try? text.write(to: out.appendingPathComponent("\(scene.name).csv"), atomically: true, encoding: .utf8)
    }

    // MARK: Graph

    private struct Panel {
        let title: String
        let names: [String]
        let range: ClosedRange<Double>?
    }

    private var panels: [Panel] {
        switch scene.region {
        case .peek, .drop:
            [Panel(title: "Position (pt below the screen top)", names: ["top", "bottom"], range: nil),
             Panel(title: "Size (pt)", names: ["width", "height", "narrowest"], range: nil),
             Panel(title: "Opacity (most opaque pixel)", names: ["opacity"], range: 0...1.05)]
        case .screen, .crop:
            [Panel(title: "Tracked card: distance from its slot (pt)", names: ["card distance"], range: nil),
             Panel(title: "Size (pt)", names: ["card width", "shoe width"], range: nil),
             Panel(title: "Backdrop opacity (fraction of full)", names: ["backdrop"], range: 0...1.05)]
        }
    }

    private static let palette: [CGColor] = [
        CGColor(srgbRed: 0.13, green: 0.40, blue: 0.85, alpha: 1), CGColor(srgbRed: 0.85, green: 0.35, blue: 0.10, alpha: 1),
        CGColor(srgbRed: 0.10, green: 0.60, blue: 0.35, alpha: 1),
    ]

    private func writeGraph(_ rows: [Row]) {
        let width: CGFloat = 1100, panelHeight: CGFloat = 230, header: CGFloat = 60
        let left: CGFloat = 70, right: CGFloat = 170
        let size = CGSize(width: width, height: header + CGFloat(panels.count) * (panelHeight + 30) + 30)
        guard let context = Self.context(size) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        Self.text(title + " — measured from the frames", at: CGPoint(x: 16, y: size.height - 28), size: 17, bold: true, in: context)
        Self.text("Each dot is one photographed frame. x: milliseconds of real-speed time.", at: CGPoint(x: 16, y: size.height - 48), size: 12, in: context)
        let plotWidth = width - left - right
        let lead = FilmScene.lead
        func xFor(_ t: Double) -> CGFloat { left + CGFloat((t + lead) / (scene.duration + lead)) * plotWidth }
        for (index, panel) in panels.enumerated() {
            let top = size.height - header - CGFloat(index) * (panelHeight + 30)
            let box = CGRect(x: left, y: top - panelHeight, width: plotWidth, height: panelHeight - 20)
            Self.text(panel.title, at: CGPoint(x: left, y: top - 14), size: 13, bold: true, in: context)
            let all = panel.names.flatMap { name in rows.compactMap { $0.values[name] } }
            guard let low = all.min(), let high = all.max() else { continue }
            let range = panel.range ?? (min(0, low)...(high + max(1, (high - low) * 0.08)))
            func yFor(_ value: Double) -> CGFloat {
                box.minY + CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) * box.height
            }
            context.setStrokeColor(CGColor(gray: 0.6, alpha: 1))
            context.setLineWidth(1)
            context.stroke(box)
            for tick in 0...4 {
                let value = range.lowerBound + (range.upperBound - range.lowerBound) * Double(tick) / 4
                Self.text(String(format: value < 2 ? "%.2f" : "%.0f", value), at: CGPoint(x: 8, y: yFor(value) - 5), size: 10, in: context)
            }
            var tick = 0.0
            while tick <= scene.duration + 0.0001 {
                defer { tick += scene.duration > 1 ? 0.1 : (scene.duration > 0.3 ? 0.05 : 0.01) }
                Self.text(String(format: "%.0f", tick * 1000), at: CGPoint(x: xFor(tick) - 10, y: box.minY - 14), size: 10, in: context)
            }
            for (time, label) in scene.markers {
                context.setStrokeColor(CGColor(gray: 0.75, alpha: 1))
                context.setLineDash(phase: 0, lengths: [4, 4])
                context.stroke(CGRect(x: xFor(time), y: box.minY, width: 0, height: box.height))
                context.setLineDash(phase: 0, lengths: [])
                Self.text(label, at: CGPoint(x: xFor(time) + 3, y: box.maxY - 12), size: 10, in: context)
            }
            for (seriesIndex, name) in panel.names.enumerated() {
                let color = Self.palette[seriesIndex % Self.palette.count]
                let points = rows.compactMap { row in row.values[name].map { CGPoint(x: xFor(row.t), y: yFor($0)) } }
                context.setStrokeColor(color)
                context.setFillColor(color)
                context.setLineWidth(1.5)
                if let first = points.first {
                    context.move(to: first)
                    points.dropFirst().forEach { context.addLine(to: $0) }
                    context.strokePath()
                }
                points.forEach { context.fillEllipse(in: CGRect(x: $0.x - 1.6, y: $0.y - 1.6, width: 3.2, height: 3.2)) }
                context.fill(CGRect(x: box.maxX + 14, y: box.maxY - 14 - CGFloat(seriesIndex) * 18, width: 12, height: 3))
                Self.text(name, at: CGPoint(x: box.maxX + 32, y: box.maxY - 19 - CGFloat(seriesIndex) * 18), size: 11, in: context)
            }
        }
        Self.save(context, to: out.appendingPathComponent("\(scene.name)-graph.png"))
    }

    // MARK: Drawing helpers

    private static func context(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func text(_ string: String, at point: CGPoint, size: CGFloat, bold: Bool = false, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        (string as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func save(_ context: CGContext, to url: URL) {
        guard let image = context.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The colour as the photographs store it, resolved in the app's current light or dark appearance.
    private static func rgb(_ color: NSColor) -> (UInt8, UInt8, UInt8)? {
        var result: (UInt8, UInt8, UInt8)?
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let rgb = color.usingColorSpace(.deviceRGB) else { return }
            result = (UInt8((rgb.redComponent * 255).rounded()), UInt8((rgb.greenComponent * 255).rounded()),
                      UInt8((rgb.blueComponent * 255).rounded()))
        }
        return result
    }
}

/// An RGBA8 copy of an image, row 0 at the top.
private struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // A bitmap context's memory starts at the top row, so row 0 is the top of the image.
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        width = w
        height = h
        bytes = data
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }

    func matches(_ x: Int, _ y: Int, _ rgb: (UInt8, UInt8, UInt8), tolerance: Int) -> Bool {
        let i = (y * width + x) * 4
        let a = Int(bytes[i + 3])
        guard a > 240 else { return false }
        return abs(Int(bytes[i]) - Int(rgb.0)) <= tolerance && abs(Int(bytes[i + 1]) - Int(rgb.1)) <= tolerance
            && abs(Int(bytes[i + 2]) - Int(rgb.2)) <= tolerance
    }
}
#endif
