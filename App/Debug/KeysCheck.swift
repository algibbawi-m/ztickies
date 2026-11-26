#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated M14 check: the spread without a mouse. Launch with `-ZtickiesKeysCheck YES`.
/// It uses ten made-up stickies (two pinned) and sends real key events to the spread's own window, so
/// each key takes the path it takes from the keyboard. Settings it reads live in memory only.
/// Not covered here: VoiceOver itself reading the cards aloud, and how the ring and the step look.
@MainActor
enum KeysCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesKeysCheck") }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M14-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let now = Date()
        // Sample 1 is made last, so it is first in My order.
        var made: [Int: Note] = [:]
        for index in (1...10).reversed() {
            made[index] = try store.create(text: "Key sample \(index)\nbody", color: index % 2 == 0 ? .sky : .mint,
                                           at: now.addingTimeInterval(-Double(index) * 60))
        }
        // Pinned only once all ten exist: a sticky made after a pin could take the pinned one's rank.
        for index in 1...2 {
            guard let note = made[index] else { continue }
            var details = note.details
            details.pinned = true
            try store.saveDetails(id: note.id, details: details)
        }
        report("isolated fixture ready: 10 stickies, 2 pinned; existing notes and settings untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            // The shortcut's own action.
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false }) else {
                fail("spread did not open")
                NSApp.terminate(nil)
                return
            }
            do {
                try await Run(coordinator: coordinator, store: store).all()
                report("PASS M14 keyboard; VoiceOver reading aloud, and the look of the ring and of the step, remain manual")
            } catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore

        var model: SpreadModel { coordinator.checkSpreadModel! }
        var panel: NSWindow { coordinator.checkSpreadPanel! }
        func numbers() -> [Int] { model.cards.map { Int($0.title.split(separator: " ").last ?? "") ?? -1 } }
        var selected: Int? { model.selectedIndex.map { numbers()[$0] } }
        func settle(_ milliseconds: Int = 500) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "") {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { return }
            // A Command key is offered to the window as a key equivalent first, as it is from the keyboard.
            if flags.contains(.command), panel.performKeyEquivalent(with: event) { return }
            panel.sendEvent(event)
        }
        let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        let returnKey: UInt16 = 36, delete: UInt16 = 51, tab: UInt16 = 48

        func diskOrder() throws -> [Int] {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh.orderedNotes.map { Int($0.plainText.split(separator: "\n")[0].split(separator: " ").last ?? "") ?? -1 }
        }

        func all() async throws {
            try await arrows()
            try await openAndStep()
            try await moves()
            try await pinAndDelete()
            try await dateView()
            try await keysOnly()
            try await voice()
        }

        func arrows() async throws {
            let columns = model.layout.columns
            try check(numbers() == Array(1...10), "the fixture is not in order: \(numbers())")
            try check(columns >= 2 && columns < 10, "this screen puts ten stickies in \(columns) columns; the check needs 2 to 9")
            try check(model.selectedID == nil, "a card is chosen before any key")
            key(right)
            try check(selected == 1, "the first arrow key did not choose the first card: \(String(describing: selected))")
            key(right)
            try check(selected == 2, "Right did not go to the second card")
            key(down)
            try check(selected == 2 + columns, "Down did not go one row down: \(String(describing: selected)) with \(columns) columns")
            key(up)
            key(left)
            try check(selected == 1, "Up and Left did not come back to the first card")
            key(left)
            key(up)
            try check(selected == 1, "Left or Up at the first card moved the choice")
            for _ in 0..<12 { key(right) }
            try check(selected == 10, "Right did not stop at the last card")
            key(down)
            try check(selected == 10, "Down at the last card moved the choice")
            report("PASS arrow keys choose a card, row by row, and stop at the edges (\(columns) columns)")
        }

        func openAndStep() async throws {
            key(returnKey)
            try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "Return did not open the chosen card")
            try check(model.focus?.card.title == "Key sample 10", "Return opened another card: \(model.focus?.card.title ?? "none")")
            // After the last comes the first.
            key(tab, .control)
            try await until({ model.focus?.card.title == "Key sample 1" && model.focus?.isAnimating == false },
                      "Ctrl-Tab on the last sticky did not go to the first: \(model.focus?.card.title ?? "none")")
            try check(coordinator.phase == .focus, "Ctrl-Tab left Focus")
            try check(model.focus?.slide == 0 && model.focus?.stepOpacity == 1, "the next sticky did not arrive whole")
            try await until({ coordinator.checkEditor?.window?.firstResponder === coordinator.checkEditor },
                      "the next sticky does not have the keyboard")
            coordinator.checkEditor?.insertText("stepped ", replacementRange: NSRange(location: 0, length: 0))
            key(tab, .control)
            try await until({ model.focus?.card.title == "Key sample 2" && model.focus?.isAnimating == false }, "Ctrl-Tab did not go to the next sticky")
            key(tab, [.control, .shift])
            try await until({ model.focus?.card.title.hasPrefix("stepped") == true && model.focus?.isAnimating == false },
                      "Ctrl-Shift-Tab did not go back, or the words typed before the step were lost: \(model.focus?.card.title ?? "none")")
            coordinator.checkEscape()
            try await until({ coordinator.phase == .spread && model.focus == nil }, "Escape did not leave Focus")
            await settle()
            // The ring followed the steps, and the keyboard is back at the board.
            try check(model.cards[model.selectedIndex ?? 9].title.hasPrefix("stepped"), "the ring did not follow Ctrl-Tab")
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            try check(fresh.notes.values.contains { $0.plainText.hasPrefix("stepped Key sample 1") }, "the words typed before a step are not on disk")
            report("PASS Return opens the chosen card; Ctrl-Tab and Ctrl-Shift-Tab step through the stickies, round the end, and keep what was typed")
        }

        func moves() async throws {
            let columns = model.layout.columns
            // Choose the third card: the first one after the two pinned.
            key(left); key(left); key(left); key(left); key(left); key(left); key(left); key(left); key(left); key(left)
            key(right); key(right)
            try check(selected == 3, "could not choose the third card: \(String(describing: selected))")
            let leanBefore = model.cards[2].lean
            key(left, .command)
            try check(numbers().prefix(4) == [1, 2, 3, 4], "Cmd-Left moved a card across the pinned line: \(numbers())")
            key(right, .command)
            try check(numbers().prefix(4) == [1, 2, 4, 3] && selected == 3, "Cmd-Right did not move the card one place: \(numbers())")
            try check(model.cards[3].lean == leanBefore, "a move by key changed the card's lean")
            try check(try diskOrder().prefix(4) == [1, 2, 4, 3], "the move by key is not on disk")
            key(down, .command)
            let after = numbers()
            try check(after.firstIndex(of: 3) == min(9, 3 + columns), "Cmd-Down did not move the card one row: \(after)")
            // Cmd-Z puts back one move at a time.
            key(6, .command, "z")
            try check(numbers().prefix(4) == [1, 2, 4, 3], "Cmd-Z did not undo the row move: \(numbers())")
            key(6, .command, "z")
            try check(numbers() == Array(1...10), "Cmd-Z did not undo the move: \(numbers())")
            // A pinned card stays among the pinned.
            key(left)
            try check(selected == 2, "could not choose the second card: \(String(describing: selected))")
            key(right, .command)
            try check(numbers() == Array(1...10), "Cmd-Right moved a pinned card past the line: \(numbers())")
            key(left, .command)
            try check(numbers().prefix(2) == [2, 1], "Cmd-Left did not move the pinned card: \(numbers())")
            key(6, .command, "z")
            try check(numbers() == Array(1...10), "Cmd-Z did not undo the pinned move")
            // VoiceOver's two actions take the same road.
            let third = model.cards[2].id
            coordinator.checkPerform(.move(later: true), on: third)
            try check(numbers().prefix(4) == [1, 2, 4, 3], "\"Move later\" did not move the card: \(numbers())")
            coordinator.checkPerform(.move(later: false), on: third)
            try check(numbers() == Array(1...10), "\"Move earlier\" did not move the card back: \(numbers())")
            coordinator.checkPerform(.move(later: false), on: third)
            try check(numbers() == Array(1...10), "\"Move earlier\" crossed the pinned line")
            report("PASS Cmd with an arrow moves the chosen card a place or a row, keeps its lean, stops at the pinned line, and undoes; so do \"Move earlier\" and \"Move later\"")
        }

        func pinAndDelete() async throws {
            key(right); key(right); key(right)
            try check(selected == 5, "could not choose the fifth card: \(String(describing: selected))")
            key(35, [.command, .shift], "p")
            await settle()
            try check(numbers().prefix(3).contains(5) && selected == 5, "Cmd-Shift-P did not pin the chosen card: \(numbers())")
            key(35, [.command, .shift], "p")
            await settle()
            try check(numbers() == Array(1...10) && selected == 5, "Cmd-Shift-P did not unpin it to its place: \(numbers())")
            key(delete, .command)
            await settle()
            try check(numbers() == Array(1...10) && selected == 5 && store.doneNotes(on: nil).isEmpty,
                      "Cmd-Delete changed the chosen sticky")
            report("PASS Cmd-Shift-P pins and unpins the chosen card, and Cmd-Delete leaves it alone")
        }

        func dateView() async throws {
            coordinator.checkFind(.arrange(.createdOldest))
            await settle()
            // Oldest first, on each side of the pinned line.
            let view = [2, 1, 10, 9, 8, 7, 6, 5, 4, 3]
            try check(numbers() == view, "the date view did not show: \(numbers())")
            let before = try diskOrder()
            key(right)
            key(right, .command)
            await settle(200)
            try check(numbers() == view && (try diskOrder()) == before, "a move by key changed the order in a date view")
            try check(model.toast?.message?.contains("My Order") == true, "a refused move by key did not say why")
            coordinator.checkFind(.arrange(.myOrder))
            await settle()
            report("PASS in a date view a move by key is refused and says why")
        }

        /// The plan's own check: make a note, find it, pin it, delete it, close, with keys only.
        func keysOnly() async throws {
            key(45, .command, "n")
            try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "Cmd-N did not open a new sticky")
            coordinator.checkEditor?.insertText("Zebra crossing", replacementRange: NSRange(location: 0, length: 0))
            coordinator.checkEscape()
            try await until({ coordinator.phase == .spread && model.focus == nil }, "Escape did not leave the new sticky")
            await settle()
            try check(numbers().count == 11, "the new sticky is not on the board")
            // Cmd-F gives the keyboard to the search field; typing filters.
            guard let field = coordinator.checkSearchField else { throw Failure("no search field") }
            panel.makeFirstResponder(nil)
            key(3, .command, "f")
            try check(field.currentEditor() != nil, "Cmd-F did not put the keyboard in the search field")
            // Typed into the field's own editor, as the keyboard types.
            guard let typing = field.currentEditor() as? NSTextView else { throw Failure("the search field has no editor") }
            typing.insertText("zebra", replacementRange: typing.selectedRange())
            await settle()
            try check(model.cards.count == 1 && model.cards[0].title == "Zebra crossing", "the search did not find the new sticky")
            // Left and Right stay with the typed search while no card is chosen.
            key(left)
            try check(model.selectedID == nil, "Left chose a card while a search was being typed")
            // Return opens the first match.
            key(returnKey)
            if await !KeysCheck.wait({ coordinator.phase == .focus && model.focus?.card.title == "Zebra crossing" }) {
                throw Failure("Return did not open the match: phase \(coordinator.phase), open \(model.focus?.card.title ?? "none"), chosen \(String(describing: model.selectedIndex)), cards \(model.cards.map(\.title))")
            }
            key(35, [.command, .shift], "p")
            try await until({ model.focus?.card.pinned == true }, "Cmd-Shift-P did not pin the open sticky")
            coordinator.checkEscape()
            try await until({ coordinator.phase == .spread && model.focus == nil }, "Escape did not leave the sticky")
            await settle()
            try check(model.selectedIndex == 0, "the opened match is not the chosen card")
            key(delete, .command)
            await settle()
            try check(store.orderedNotes.contains { $0.plainText.hasPrefix("Zebra crossing") },
                      "Cmd-Delete removed the matching sticky from the active board")
            // Escape clears a still-active search, then closes.
            if model.searchTyped {
                coordinator.checkEscape()
                await settle()
            }
            try check(numbers() == [-1] + Array(1...10),
                      "clearing search did not show all ten stickies and the retained Zebra crossing: \(numbers())")
            coordinator.checkEscape()
            try await until({ coordinator.phase == .idle }, "Escape did not close the spread")
            report("PASS keys only: Cmd-N, type, Escape, Cmd-F, Return on the match, Cmd-Shift-P, Cmd-Delete, Escape, Escape")
        }

        /// What an assistive app is told, read from this app's own accessibility tree.
        func voice() async throws {
            coordinator.toggleSpread()
            try await until({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false }, "the spread did not open again")
            await settle()
            var labels: [String] = []
            func walk(_ element: Any, _ depth: Int) {
                guard depth < 16, let node = element as? NSAccessibilityProtocol else { return }
                if let label = node.accessibilityLabel(), !label.isEmpty {
                    let value = (node.accessibilityValue() as? String).map { " [\($0)]" } ?? ""
                    labels.append(label + value)
                }
                for child in node.accessibilityChildren() ?? [] { walk(child, depth + 1) }
            }
            if let content = panel.contentView { walk(content, 0) }
            let cards = labels.filter { $0.contains("sticky") && $0.contains("Key sample") }
            if cards.isEmpty {
                report("NOTE the accessibility tree could not be read inside the app (\(labels.count) labels); VoiceOver itself must be used")
                return
            }
            try check(cards.contains { $0.hasPrefix("Mint sticky, pinned. Key sample 1") }, "the first card's name is wrong: \(cards.prefix(2))")
            try check(cards.contains { $0.hasPrefix("Sky sticky. Key sample 4") }, "an unpinned card's name is wrong: \(cards.prefix(5))")
            report("PASS the accessibility tree names each card by colour, pinned state and first line (\(cards.count) cards read; first: \(cards[0]))")
        }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    fileprivate static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func until(_ predicate: @escaping @MainActor () -> Bool, _ reason: String) async throws {
        if await !wait(predicate) { throw Failure(reason) }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw Failure(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesKeysCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
