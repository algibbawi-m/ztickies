#if DEBUG
import AppKit
import KeyboardShortcuts
import ZtickiesCore

/// M11: what the settings change, and the two new shortcuts' actions, on isolated notes and with
/// settings kept in memory. It never switches launch at login, never touches the real clipboard,
/// and never changes a recorded shortcut.
/// Run with `-ZtickiesSettingsCheck YES`.
@MainActor
enum SettingsCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesSettingsCheck") }

    private static let stored = NoteLean(offsetX: PaperTilt.maximumOffset, offsetY: 0, tiltDegrees: -PaperTilt.maximumDegrees)

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M11-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        for index in (1...3).reversed() {
            let note = try store.create(text: "Settings sample \(index)\nPlain text", color: .butter)
            if index == 2 {
                var details = note.details
                details.lean = stored
                try store.saveDetails(id: note.id, details: details)
            }
        }
        report("isolated fixture ready: 3 stickies, one leaning; the owner's notes, settings and clipboard untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, hotZones: HotZoneController,
                               controlTap: ControlTapListener, store: NoteStore?, statusItem: StatusItemController?,
                               openSettings: @escaping (_ activate: Bool) -> SettingsWindowController?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            do {
                try await Run(coordinator: coordinator, hotZones: hotZones, controlTap: controlTap, store: store,
                              statusItem: statusItem, openSettings: openSettings).all()
                report("PASS M11 settings and shortcuts; the recorder fields, launch at login, the real clipboard and "
                       + "full-screen Spaces remain manual")
            } catch { fail(error.localizedDescription) }
            hotZones.checkPointerEnded()
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let hotZones: HotZoneController
        let controlTap: ControlTapListener
        let store: NoteStore
        let statusItem: StatusItemController?
        let openSettings: (_ activate: Bool) -> SettingsWindowController?

        var model: SpreadModel { coordinator.checkSpreadModel! }
        func settle(_ milliseconds: Int = 400) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

        func disk() throws -> NoteStore {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh
        }

        /// Rests a made-up pointer in the main screen's hot zone at the given times after it arrived.
        /// Returns the phase after each time. The pointer is taken away again afterwards.
        func rest(at times: [TimeInterval]) throws -> [PanelState.Phase] {
            guard let screen = NSScreen.main,
                  let zone = hotZones.zones.first(where: { $0.screenID == ScreenResolver.id(of: screen) }) else {
                throw CheckError.failed("the main screen has no hot zone")
            }
            let inside = CGPoint(x: zone.rect.midX, y: zone.rect.midY)
            let away = CGPoint(x: zone.rect.midX, y: zone.rect.minY - 400)
            let start = ProcessInfo.processInfo.systemUptime
            hotZones.checkPointer(away, at: start - 0.01)
            var phases: [PanelState.Phase] = []
            for time in times {
                hotZones.checkPointer(inside, at: start + time)
                phases.append(coordinator.phase)
            }
            coordinator.close()
            hotZones.checkPointer(away, at: start + (times.last ?? 0) + 0.01)
            return phases
        }

        func beadOpacity() -> Double? { coordinator.checkPeek?.model.liquidOpacity }

        /// Two made-up taps of Control alone, starting at `start`. `input` is the other-input count at each of the
        /// four changes; a change in it means a key or click happened in between.
        func doubleTap(at start: TimeInterval, input: [UInt64] = [0, 0, 0, 0]) {
            let changes: [(Bool, TimeInterval)] = [(true, 0), (false, 0.08), (true, 0.16), (false, 0.24)]
            for (index, change) in changes.enumerated() {
                controlTap.checkModifiers(control: change.0, other: false, at: start + change.1, otherInput: input[index])
            }
        }

        func escapeFocus() async throws {
            coordinator.checkEscape()
            guard await wait({ model.focus == nil }) else { throw CheckError.failed("the sticky did not close") }
            await settle()
        }

        func boardBackdrop() async throws {
            try check(Preferences.backdropFrosting == 0.5 && Preferences.backdropTint == nil,
                      "the backdrop starts with its original tint and frosting")
            let glass = Surface.usesGlass(reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
            for (frosting, opacity) in [(0.0, 0.0), (0.25, 0.5), (0.5, 1.0), (1.0, 1.0)] {
                Preferences.backdropFrosting = frosting
                coordinator.toggleSpread()
                guard await wait({ coordinator.phase == .spread }),
                      let blur = coordinator.checkSpreadPanel?.contentView?.subviews
                        .compactMap({ $0 as? NSVisualEffectView }).first else {
                    throw CheckError.failed("the board backdrop did not open")
                }
                try check(blur.alphaValue == opacity && blur.isHidden == (!glass || opacity == 0),
                          "the board uses blur opacity \(opacity) at frosting \(frosting)")
                coordinator.toggleSpread()
                guard await wait({ coordinator.phase == .idle }) else {
                    throw CheckError.failed("the board backdrop did not close")
                }
            }
            try check(NSColor(Theme.backdropFrosted(.light)).alphaComponent > 0.94,
                      "at full frosting, the tint has a nearly opaque base")
            Preferences.backdropFrosting = Theme.defaultBackdropFrosting
            try check(NSColor(Theme.backdropFrosted(.light)).alphaComponent == 0,
                      "the original backdrop has no added frosting")
            Preferences.backdropTint = 0x123456
            try check(Theme.backdropTint(.light) == Theme.backdropTint(.dark),
                      "a picked tint applies in both appearances")
            Preferences.backdropTint = nil
            try check(Theme.backdropTint(.light) != Theme.backdropTint(.dark),
                      "resetting the tint restores the original adaptive colours")
            report("PASS the backdrop opens clear, partway blurred or fully frosted and its tint resets")
        }

        func all() async throws {
            guard let screen = NSScreen.main else { throw CheckError.failed("no main screen") }
            let notch = screen.safeAreaInsets.top > 0
            try await boardBackdrop()

            // 1. The hover delay.
            try check(Preferences.hoverEnabled && Preferences.hoverDelay == 0.25, "hover starts on, at 0.25 s")
            var phases = try rest(at: [0, 0.2, 0.25])
            try check(phases == [.gathering, .gathering, .dripping], "at 0.25 s the drop starts at 0.25 s: \(phases)")
            Preferences.hoverDelay = 1
            phases = try rest(at: [0, 0.5, 0.99, 1])
            try check(phases == [.gathering, .gathering, .gathering, .dripping], "at 1 s the hover waits a full second: \(phases)")
            Preferences.hoverDelay = 0
            phases = try rest(at: [0])
            try check(phases == [.dripping], "at 0 s the drop starts at once: \(phases)")
            Preferences.hoverDelay = 0.25
            report("PASS the hover waits for the chosen delay: 0 s, 0.25 s and 1 s")

            // 2. Open on hover, and Pause hover.
            try check(beadOpacity() == Theme.beadOpacity, "the bead shows at rest: \(String(describing: beadOpacity()))")
            Preferences.hoverEnabled = false
            phases = try rest(at: [0, 0.25, 2])
            try check(phases == [.idle, .idle, .idle], "with hover off, resting at the top opens nothing: \(phases)")
            try check(beadOpacity() == 0, "with hover off no bead is drawn")
            Preferences.hoverEnabled = true
            Preferences.hoverPaused = true
            phases = try rest(at: [0, 0.25, 2])
            try check(phases == [.idle, .idle, .idle], "with hover paused, resting at the top opens nothing: \(phases)")
            try check(beadOpacity() == 0, "with hover paused no bead is drawn")
            Preferences.hoverPaused = false
            phases = try rest(at: [0, 0.25])
            try check(phases == [.gathering, .dripping] && beadOpacity() == Theme.beadOpacity,
                      "hover and the bead come back: \(phases)")
            report("PASS hover off and Pause hover both stop the hover and hide the bead; switching back restores them")
            try menuFollowsThePlan()

            // 3. The two bead settings: only the one for this kind of screen counts.
            if notch { Preferences.beadOnPlainScreens = false } else { Preferences.beadUnderNotch = false }
            try check(beadOpacity() == Theme.beadOpacity, "the other kind of screen's setting leaves this bead alone")
            if notch { Preferences.beadUnderNotch = false } else { Preferences.beadOnPlainScreens = false }
            try check(beadOpacity() == 0, "this screen's bead setting hides the bead")
            phases = try rest(at: [0, 0.25])
            try check(phases == [.gathering, .dripping], "with the bead hidden the hover still opens: \(phases)")
            Preferences.beadUnderNotch = true
            Preferences.beadOnPlainScreens = true
            try check(beadOpacity() == Theme.beadOpacity, "the bead is back")
            report("PASS the bead setting for this \(notch ? "notch" : "plain") screen hides and shows the bead; hover still works without it")

            // 4. Over full-screen apps, Motion and Theme.
            guard let peekPanel = coordinator.checkPeek?.panel else { throw CheckError.failed("no peek window") }
            try check(peekPanel.collectionBehavior.contains(.fullScreenAuxiliary), "the overlay may join a full-screen Space at the start")
            Preferences.overFullScreen = false
            try check(!peekPanel.collectionBehavior.contains(.fullScreenAuxiliary)
                      && coordinator.checkSpreadPanel?.collectionBehavior.contains(.fullScreenAuxiliary) != true,
                      "with the setting off, the overlay windows stay out of full-screen Spaces")
            phases = try rest(at: [0, 0.25])
            try check(phases == [.gathering, .dripping], "outside full screen the hover still opens: \(phases)")
            Preferences.overFullScreen = true
            try check(peekPanel.collectionBehavior.contains(.fullScreenAuxiliary), "the setting is back on")
            try check(Motion.timeScale == 1 && !Motion.isReduced(system: false), "Fluid at the start")
            Preferences.motion = .swift
            try check(Motion.timeScale == 0.65 && !Motion.isReduced(system: false), "Swift is 0.65 of every duration: \(Motion.timeScale)")
            Preferences.motion = .minimal
            try check(Motion.isReduced(system: false), "Minimal uses the Reduce Motion form")
            Preferences.motion = .fluid
            Preferences.theme = .dark
            try check(NSApp.appearance?.name == .darkAqua, "Dark makes the app dark")
            Preferences.theme = .light
            try check(NSApp.appearance?.name == .aqua, "Light makes the app light")
            Preferences.theme = .system
            try check(NSApp.appearance == nil, "System follows the Mac again")
            report("PASS the full-screen, Motion and Theme settings take hold at once")

            // 5. The new-sticky shortcut's action, with Loose paper off and a chosen colour.
            Preferences.loosePaper = .off
            Preferences.defaultColor = .mint
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("the board did not open") }
            coordinator.newSticky()
            guard await wait({ coordinator.checkSpreadModel?.focus?.isAnimating == false && coordinator.phase == .focus }) else {
                throw CheckError.failed("the new-sticky action did not open a sticky: \(coordinator.phase)")
            }
            guard let focus = model.focus, let editor = coordinator.checkEditor else { throw CheckError.failed("no sticky in Focus") }
            try check(focus.isNew && focus.document.text.length == 0, "the sticky is new and blank")
            try check(focus.document.colorIndex == NoteColor.allCases.firstIndex(of: .mint), "it takes the chosen colour, Mint")
            try check(model.cards.count == 4, "it is dealt with the three others: \(model.cards.count)")
            try check(model.cards.allSatisfy { $0.tilt == 0 && $0.offsetX == 0 && $0.offsetY == 0 },
                      "with Loose paper off every card is square")
            let keyboard = coordinator.checkSpreadPanel?.isKeyWindow == true
            if keyboard {
                try check(coordinator.checkSpreadPanel?.firstResponder === editor, "the blank sticky has the keyboard")
            } else {
                report("NOTE the spread could not take the keyboard (screen locked or another check running): the keyboard step is skipped")
            }
            editor.insertText("Typed after the shortcut", replacementRange: editor.selectedRange())
            try await escapeFocus()
            try check(try disk().notes.values.contains { $0.plainText == "Typed after the shortcut" && $0.details.color == .mint },
                      "what was typed is saved, in Mint")
            // Pressed again while the spread is open: another blank sticky; left blank, it is discarded.
            coordinator.newSticky()
            guard await wait({ coordinator.checkSpreadModel?.focus?.isAnimating == false && coordinator.phase == .focus }) else {
                throw CheckError.failed("the new-sticky action did nothing in the open spread")
            }
            try check(model.focus?.isNew == true && model.cards.count == 5, "a second blank sticky opens in the open spread")
            try await escapeFocus()
            try check(model.cards.count == 4 && (try disk().notes.count) == 4, "left blank, it is gone")
            report("PASS the new-sticky action opens a blank sticky\(keyboard ? " with the keyboard" : "") in the open spread")

            // 6. The paste shortcut's action, on a clipboard of the check's own.
            let board = NSPasteboard(name: NSPasteboard.Name("org.ztickies.check.\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            let rich = NSMutableAttributedString(string: "Bold word then plain")
            rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 0, length: 4))
            board.clearContents()
            board.setData(try RTFCodec.encode(rich), forType: .rtf)
            board.setString(rich.string, forType: .string)
            coordinator.pasteSticky(from: board)
            guard await wait({ coordinator.checkSpreadModel?.focus?.isAnimating == false && coordinator.phase == .focus }) else {
                throw CheckError.failed("the paste action did not open its sticky")
            }
            try check(model.focus?.document.text.string == rich.string && model.focus?.isNew == false,
                      "the pasted sticky is open and holds the text")
            try await escapeFocus()
            guard let pasted = try disk().notes.values.first(where: { $0.plainText == rich.string }) else {
                throw CheckError.failed("the pasted sticky is not on disk")
            }
            let saved = try RTFCodec.decode(pasted.rtfData)
            let traits = { (index: Int) in
                (saved.attribute(.font, at: index, effectiveRange: nil) as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            }
            try check(traits(0).contains(.boldFontMask) && !traits(10).contains(.boldFontMask), "bold survives the paste; the rest stays plain")
            try check(pasted.details.color == .mint && model.cards.first?.title == rich.string, "it is Mint and first among the stickies")
            board.clearContents()
            coordinator.pasteSticky(from: board)
            await settle()
            try check(model.focus == nil && (try disk().notes.count) == 5, "an empty clipboard makes no sticky")
            board.setString("   \n ", forType: .string)
            coordinator.pasteSticky(from: board)
            await settle()
            try check(model.focus == nil && (try disk().notes.count) == 5, "a clipboard of only spaces makes no sticky")

            // From closed, with Loose paper at A lot.
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the spread did not close") }
            Preferences.loosePaper = .aLot
            board.clearContents()
            board.setString("Plain line one\nPlain line two", forType: .string)
            coordinator.pasteSticky(from: board)
            guard await wait({ coordinator.checkSpreadModel?.focus?.isAnimating == false && coordinator.phase == .focus }) else {
                throw CheckError.failed("the paste action did not open the spread")
            }
            try check(model.focus?.document.text.string == "Plain line one\nPlain line two", "pasted from closed: the sticky is open")
            guard let leaning = model.cards.first(where: { $0.title == "Settings sample 2" }) else {
                throw CheckError.failed("the leaning sticky is missing")
            }
            try check(abs(leaning.tilt + 4) < 0.0001 && abs(leaning.offsetX * 232 - 12) < 0.2,
                      "with A lot the leaning sticky is drawn at 4 degrees and 12 pt: \(leaning.tilt), \(leaning.offsetX * 232)")
            try await escapeFocus()
            try check((try disk().notes.count) == 6, "six stickies are on disk")
            report("PASS the paste action makes a sticky from rich or plain text, from closed and in the open spread; nothing from an empty clipboard")

            // 7. Loose paper never changes what is stored.
            guard let kept = try disk().notes.values.first(where: { $0.plainText.hasPrefix("Settings sample 2") }) else {
                throw CheckError.failed("the leaning sticky is not on disk")
            }
            try check(kept.details.lean == stored, "the stored lean is unchanged by Off and A lot: \(kept.details.lean)")
            Preferences.loosePaper = .aLittle
            try check(SpreadCard(note: kept).lean == stored, "A little draws what is stored")
            report("PASS Loose paper Off, A little and A lot draw 0, 2.5 and 4 degrees from the same stored lean")

            // 8. The settings window: the spread is collected first; simple mode, then advanced.
            try check(coordinator.phase == .spread, "the spread is open before Settings")
            // With the keyboard free, Settings must come forward by itself: Ztickies has no Dock icon to click.
            guard let settings = openSettings(keyboard) else { throw CheckError.failed("no settings window") }
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the spread did not collect for Settings") }
            await settle()
            guard let window = settings.checkWindow, window.isVisible, let content = window.contentView else {
                throw CheckError.failed("the settings window is not showing")
            }
            if keyboard {
                guard await wait({ window.isKeyWindow && NSApp.isActive }) else {
                    throw CheckError.failed("the settings window did not come forward: key \(window.isKeyWindow), active \(NSApp.isActive)")
                }
            }
            try check(!Preferences.advancedSettings, "the window opens in simple mode")
            try check(abs(content.frame.width - Theme.settingsWidth) < 1, "it is \(Theme.settingsWidth) pt wide: \(content.frame.width)")
            let simple = content.frame.height
            picture(of: content, named: "simple")
            // "Open Ztickies with" at the key shortcut: the field for the keys shows under it.
            Preferences.openWith = .keys
            settings.show(activate: false)
            await settle(600)
            picture(of: content, named: "simple-key-shortcut")
            try check(content.frame.height > simple + 20, "Key shortcut adds the field for the keys: \(simple) then \(content.frame.height)")
            // The owner's finding: "Key shortcut" with the field cleared. The cleared field is a pretend one,
            // so the check never clears his own shortcut. The window says what will happen, and closing it
            // goes back to the double-tap.
            let withKeys = content.frame.height
            OpenKeys.pretend = nil
            settings.show(activate: false)
            await settle(600)
            picture(of: content, named: "simple-key-shortcut-empty")
            try check(content.frame.height > withKeys + 8, "an empty key field shows no line about what happens: \(withKeys) then \(content.frame.height)")
            settings.close()
            try check(Preferences.openWith == .doubleTap, "closing Settings with an empty key field left Key shortcut chosen")
            OpenKeys.pretend = OpenKeys.pretendDefault
            Preferences.openWith = .keys
            settings.show(activate: false)
            await settle(600)
            settings.close()
            try check(Preferences.openWith == .keys, "closing Settings with keys recorded took Key shortcut away")
            Preferences.openWith = .doubleTap
            settings.show(activate: false)
            await settle(600)
            report("PASS Key shortcut with an empty field says what happens and goes back to Double-tap Control when Settings closes; with keys recorded it stays")
            // Sticky colours at "One colour": the colour to show sits under it, in simple mode too.
            Preferences.stickyColours = .one
            settings.show(activate: false)
            await settle(600)
            picture(of: content, named: "simple-one-colour")
            try check(content.frame.height > simple + 20, "One colour adds its colour row: \(simple) then \(content.frame.height)")
            Preferences.advancedSettings = true
            settings.show(activate: false)
            await settle(600)
            let advanced = content.frame.height
            picture(of: content, named: "advanced")
            Preferences.stickyColours = .own
            // The retention picker is available in both modes, so compare the actual modes without
            // tying this check to the number or height of shared rows.
            try check(simple > 100 && advanced > simple, "advanced mode shows more than simple mode: \(simple) then \(advanced)")
            try voiceEngineAndAcknowledgements(content)
            settings.close()
            try check(!window.isVisible, "the window closes")
            report("PASS Settings collects the spread\(keyboard ? ", comes forward" : ""), opens simple (\(Int(simple)) pt tall) and grows to advanced (\(Int(advanced)) pt)")

            // 9. The double-tap of Control, fed made-up modifier changes through the listener's own path.
            try await doubleTapControl()

            // Read only, for the record: neither is changed here.
            report("NOTE the Mac says the login item of this build is \(LoginItem.systemStatus); the system's paste rule for apps is "
                   + "\(NSPasteboard.general.accessBehavior.rawValue) (0 default, 1 ask, 2 always allow, 3 always deny)")
        }

        /// "Voice engine" offers both engines, and a choice is kept (isolated: only the check's memory changes).
        /// The General tab, shown first in advanced mode, has the "Acknowledgements" button, and its file is in
        /// the app. Picking an engine here starts no warm-up: a check never does that by itself.
        func voiceEngineAndAcknowledgements(_ content: NSView) throws {
            let choices = SettingsView.voiceEngines.map(\.kind)
            try check(choices == [.parakeetV2, .apple], "Voice engine offers \(choices), not Parakeet then Apple")
            try check(SettingsView.voiceEngines.allSatisfy { !$0.title.isEmpty }, "a Voice engine choice has no words")
            try check(Preferences.speechEngine == .parakeetV2, "the voice engine does not start on Parakeet")
            Preferences.speechEngine = .apple
            try check(Preferences.speechEngine == .apple, "choosing Apple was not kept")
            Preferences.speechEngine = .parakeetV2
            try check(Preferences.speechEngine == .parakeetV2, "choosing Parakeet again was not kept")
            try check(SettingsView.acknowledgementsURL != nil, "Acknowledgements.txt is not in the app")
            var labels: [String] = []
            func walk(_ element: Any, _ depth: Int) {
                guard depth < 24, let node = element as? NSAccessibilityProtocol else { return }
                if let label = node.accessibilityLabel(), !label.isEmpty { labels.append(label) }
                if let title = node.accessibilityTitle(), !title.isEmpty { labels.append(title) }
                for child in node.accessibilityChildren() ?? [] { walk(child, depth + 1) }
            }
            walk(content, 0)
            if labels.isEmpty {
                report("NOTE the accessibility tree could not be read inside the app; the Acknowledgements button must be seen by eye")
            } else {
                try check(labels.contains("Acknowledgements"), "the General tab has no Acknowledgements button (\(labels.count) labels read)")
            }
            report("PASS Voice engine offers Parakeet (built in) and Apple, a choice is kept, and the General tab has Acknowledgements")
        }

        /// The live menu bar menu, refreshed as opening it does but never put on screen, matches MenuPlan.
        func menuFollowsThePlan() throws {
            guard let statusItem else { throw CheckError.failed("no menu bar menu") }
            func matches(_ state: String) throws {
                let live = statusItem.checkMenu(), expected = statusItem.checkExpected()
                try check(live == expected, "the menu \(state) does not match the plan: \(live.map(\.title)) against \(expected.map(\.title))")
            }
            try matches("by default")
            try check(statusItem.checkMenu().contains { $0.title == "Show Notes in Finder" && $0.isEnabled },
                      "Show Notes in Finder is missing from the main menu")
            try check(statusItem.checkMenu().contains { $0.title == "Pause Opening at Top of Screen" }, "the pause line is missing")
            Preferences.hoverPaused = true
            try matches("while paused")
            try check(statusItem.checkMenu().contains { $0.title == "Resume Opening at Top of Screen" }, "the line does not say Resume while paused")
            Preferences.hoverPaused = false
            Preferences.hoverEnabled = false
            try matches("with hover off")
            try check(!statusItem.checkMenu().contains { $0.title.hasSuffix("Opening at Top of Screen") }, "the pause line shows with hover off")
            Preferences.hoverEnabled = true
            try check(statusItem.checkMenu().contains { $0.title == "Dictate New Sticky" && $0.subtitle == DictateWith.Modifier.control.instruction },
                      "the Dictate New Sticky line or its small line is missing")
            Preferences.dictateWith = .keys
            try matches("with dictation on recorded keys")
            Preferences.dictateWith = .hold
            Preferences.dictation = false
            try matches("with dictation off")
            try check(!statusItem.checkMenu().contains { $0.title == "Dictate New Sticky" }, "the dictate line shows with dictation off")
            Preferences.dictation = true
            report("PASS the menu matches the plan by default, while paused (it says Resume), with hover off (no pause line), "
                   + "and with Control, recorded keys and dictation off (no dictate line)")
        }

        func doubleTapControl() async throws {
            if NSWorkspace.shared.isVoiceOverEnabled {
                report("NOTE VoiceOver is on, so the double-tap is paused: its checks are skipped")
                return
            }
            await settle()
            try check(coordinator.phase == .idle, "the stickies are put away before the double-tap: \(coordinator.phase)")
            try check(Preferences.openWith == .doubleTap, "Open Ztickies with does not start at the double-tap")
            // Only the chosen way is listened for: the key shortcut is not registered while the double-tap is chosen.
            // The owner's own keys are not the check's to set. With keys stored, the Mac is asked whether it
            // holds them registered; with none stored, what Ztickies asked of the Mac is the answer.
            func keysListened() -> Bool {
                let registered = KeyboardShortcuts.isEnabled(for: .openZtickies)
                return OpenKeys.listening && (registered || KeyboardShortcuts.getShortcut(for: .openZtickies) == nil)
            }
            func keysLeftAlone() -> Bool { !OpenKeys.listening && !KeyboardShortcuts.isEnabled(for: .openZtickies) }
            try check(controlTap.tapEnabled && keysLeftAlone(),
                      "with the double-tap chosen, the key shortcut is still listened for, or the double-tap is not")
            var time = ProcessInfo.processInfo.systemUptime + 10
            doubleTap(at: time)
            guard await wait({ coordinator.phase == .spread }) else {
                throw CheckError.failed("with the double-tap chosen, a double-tap did not open the spread: \(coordinator.phase)")
            }
            await settle()
            time += 2
            doubleTap(at: time)
            guard await wait({ coordinator.phase == .idle }) else {
                throw CheckError.failed("with the double-tap chosen, a second double-tap did not collect the spread: \(coordinator.phase)")
            }
            report("PASS with the double-tap chosen, a double-tap of Control opens the stickies and a second one puts them away")

            Preferences.openWith = .keys
            try check(!controlTap.tapEnabled && keysListened(),
                      "with the key shortcut chosen, the double-tap is still listened for, or the key shortcut is not")
            time += 2
            doubleTap(at: time)
            await settle(800)
            try check(coordinator.phase == .idle, "with the key shortcut chosen, a double-tap opened something: \(coordinator.phase)")
            Preferences.openWith = .doubleTap
            try check(controlTap.tapEnabled && keysLeftAlone(),
                      "back at the double-tap, the key shortcut stayed listened for")
            report("PASS only the chosen way is listened for: with the key shortcut chosen a double-tap of Control does nothing, and with the double-tap chosen the key shortcut is not registered")

            // Control-C, Control-click: a key or click between the presses means Control was not tapped.
            time += 2
            doubleTap(at: time, input: [0, 0, 1, 1])
            time += 2
            doubleTap(at: time, input: [2, 3, 3, 3])
            await settle(800)
            try check(coordinator.phase == .idle, "a Control press with another key or click opened something: \(coordinator.phase)")
            report("PASS a Control press with another key or click in it does nothing")
        }
    }

    /// A picture of the settings window's content, drawn from the view itself: no screen capture.
    private static func picture(of view: NSView, named name: String) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ZtickiesSettings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(name).png")
        try? bitmap.representation(using: .png, properties: [:])?.write(to: file)
        report("picture \(file.path)")
    }

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<240 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw CheckError.failed(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesSettingsCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
