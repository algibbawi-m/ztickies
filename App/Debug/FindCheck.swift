#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated M10 check: search, tags, the date views, "Arrange by Date" and "Straighten All", through the
/// real spread. Launch with `-ZtickiesFindCheck YES`. It never opens the owner's notes, and the order it
/// chooses is kept in memory only, so the owner's own choice of order is not touched.
/// Typing goes through the window's real key path when the window has the keyboard; with a locked screen
/// it cannot have it, and the check then says so and feeds the search field directly.
/// Not covered here: real clicks on the two menus, and how the reflow looks.
@MainActor
enum FindCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesFindCheck") }
    private static let day: TimeInterval = 86_400

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M10-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let bodies = [1: "Meet at the cafe #work", 2: "Tea only", 3: "Le Café du coin #Work #home",
                      4: "Nothing here", 5: "Bread and butter #home", 6: "Pinned and plain"]
        // Sample 1 is the newest by creation. The text of 3 changed last, then 1, 5, 2, 4, 6.
        let textAge = [3: 1.0, 1: 2, 5: 3, 2: 4, 4: 5, 6: 6]
        let now = Date()
        for index in (1...6).reversed() {
            let note = try store.create(text: "Find sample \(index)\n\(bodies[index]!)", color: .lilac,
                                        at: now.addingTimeInterval(-Double(index) * day))
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-textAge[index]! * 3600)],
                                                  ofItemAtPath: store.layout.rtf(note.id).path)
            if index == 6 {
                var details = note.details
                details.pinned = true
                try store.saveDetails(id: note.id, details: details)
            }
        }
        report("isolated fixture ready: 6 stickies, 1 pinned; existing notes and the chosen order untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false }) else {
                fail("spread did not open")
                NSApp.terminate(nil)
                return
            }
            do {
                try await Run(coordinator: coordinator, store: store).all()
                report("PASS M10 finding things; clicks on the menus and the look of the reflow remain manual")
            } catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore

        var model: SpreadModel { coordinator.checkSpreadModel! }
        func numbers() -> [Int] { model.cards.map { Int($0.title.split(separator: " ").last ?? "") ?? -1 } }
        func settle(_ milliseconds: Int = 600) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

        func disk() throws -> NoteStore {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh
        }

        func number(_ note: Note) -> Int { Int(note.plainText.split(separator: "\n")[0].split(separator: " ").last ?? "") ?? -1 }
        func diskOrder() throws -> [Int] { try disk().orderedNotes.map(number) }
        func ranks() throws -> [Int: String] {
            Dictionary(uniqueKeysWithValues: try disk().orderedNotes.map { (number($0), $0.details.rank) })
        }

        func search(_ text: String) async {
            guard let field = coordinator.checkSearchField else { return }
            field.stringValue = text
            coordinator.checkFind(.query(text))
            await settle(300)
        }

        /// Types into the board's window as the keyboard does, with nothing clicked.
        func typeKeys(_ text: String) async throws {
            guard let panel = coordinator.checkSpreadPanel else { throw CheckError.failed("no board window to type in") }
            let codes: [Character: UInt16] = ["c": 8, "a": 0, "f": 3, "e": 14]
            for character in text {
                let key = String(character)
                guard let code = codes[character],
                      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                   context: nil, characters: key, charactersIgnoringModifiers: key,
                                                   isARepeat: false, keyCode: code) else { continue }
                panel.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(40))
            }
            await settle(300)
        }

        func all() async throws {
            let mine = [6, 1, 2, 3, 4, 5]
            try check(numbers() == mine, "My order at the start: \(numbers())")
            try check(model.tags.map(\.name) == ["home", "work"] && model.tags.map(\.count) == [2, 2], "the tag list: \(model.tags)")
            try check(model.arrangement == .myOrder && !model.filtered && model.canRearrange, "nothing is filtered at the start")

            // 0. Close the board and open it again with nothing changed between, so no invisible draw runs:
            // the second opening must still have its search field, and typing must still filter.
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the board did not close") }
            await settle(300)
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false }) else {
                throw CheckError.failed("the board did not open again")
            }
            guard let again = coordinator.checkSearchField else {
                throw CheckError.failed("a second opening with nothing changed has no search field")
            }
            try check(again.window != nil && again.window === coordinator.checkSpreadPanel,
                      "the second opening's search field is not in the board's window")
            if coordinator.checkSpreadPanel?.isKeyWindow == true {
                try await typeKeys("cafe")
                try check(again.stringValue == "cafe" && numbers() == [1, 3],
                          "typed keys filter on a second opening: \(again.stringValue.debugDescription), \(numbers())")
                report("PASS a second opening with nothing changed has its search field, and typing filters")
            } else {
                report("typed keys on a second opening UNVERIFIED: the board's window does not have the keyboard (a locked screen does this)")
            }
            await search("")
            try check(numbers() == mine && !model.filtered, "the search is empty again: \(numbers())")

            guard let panel = coordinator.checkSpreadPanel, let field = coordinator.checkSearchField else {
                throw CheckError.failed("no spread window or search field")
            }

            // 1. Type without clicking anything.
            if panel.isKeyWindow {
                try check(panel.firstResponder === field.currentEditor() || panel.firstResponder === field, "the search field has the keyboard")
                try await typeKeys("cafe")
                try check(field.stringValue == "cafe", "typed keys reach the search field: \(field.stringValue.debugDescription)")
                try check(numbers() == [1, 3], "typing cafe leaves the two cafe stickies: \(numbers())")
                report("PASS typing with nothing clicked goes into search and filters at once")
            } else {
                report("typed keys UNVERIFIED: the spread window does not have the keyboard (a locked screen does this)")
                await search("cafe")
            }
            try check(numbers() == [1, 3] && model.filtered, "cafe finds cafe and café: \(numbers())")
            await search("CAFÉ coin")
            try check(numbers() == [3], "every word must be in the sticky: \(numbers())")
            await search("#work")
            try check(numbers() == [1, 3], "a hashtag alone finds both stickies: \(numbers())")
            await search("zzz")
            try check(numbers().isEmpty && model.filtered, "a search with no match shows no sticky")
            await search("cafe")

            // 2. Escape clears the search first and leaves the spread open.
            coordinator.checkEscape()
            await settle(300)
            try check(field.stringValue.isEmpty && numbers() == mine && !model.filtered, "Escape clears the search: \(numbers())")
            try check(coordinator.phase == .spread, "the spread stays open after that Escape")
            report("PASS search ignores case and accents, works with a hashtag alone, needs every word, and Escape clears it")

            // 3. Tags.
            coordinator.checkFind(.tag("work"))
            await settle(300)
            try check(numbers() == [1, 3] && model.tag == "work" && model.filtered, "the work tag in either spelling: \(numbers())")
            coordinator.checkFind(.tag("home"))
            await settle(300)
            try check(numbers() == [3, 5], "the home tag: \(numbers())")
            await search("cafe")
            try check(numbers() == [3], "a tag and a search together: \(numbers())")
            await search("")
            coordinator.checkFind(.tag("work"))
            await settle()

            // 4. A drag among the visible cards: the card goes directly after the visible card it is dropped behind.
            // Into the gap after the second card, past its middle: a drop on the middle would trade (SPATIAL.md 4.5).
            let from = model.layout.slots[0], to = model.layout.slots[1].offsetBy(dx: model.layout.side * 0.4, dy: 0)
            let press = CGPoint(x: from.midX, y: from.midY)
            let carried = model.cards[0].id
            for step in 0...12 {
                let share = CGFloat(step) / 12
                model.dragChanged(cardID: carried, press: press,
                                  location: CGPoint(x: from.midX + (to.midX - from.midX) * share + 5, y: from.midY + (to.midY - from.midY) * share + 3),
                                  speed: step == 12 ? 0 : 400)
                try? await Task.sleep(for: .milliseconds(30))
            }
            try check(model.drag?.cardID == carried, "a filtered card can be picked up")
            model.dragEnded(cardID: carried)
            await settle(900)
            try check(numbers() == [3, 1], "the two visible cards changed places: \(numbers())")
            coordinator.checkFind(.tag(nil))
            await settle()
            try check(numbers() == [6, 2, 3, 1, 4, 5], "the moved sticky sits directly after the one it was dropped behind: \(numbers())")
            try check(try diskOrder() == [6, 2, 3, 1, 4, 5], "and so it is on disk")
            try check(coordinator.checkUndo(), "Cmd-Z has the move to undo")
            await settle()
            try check(numbers() == mine, "undo puts it back: \(numbers())")
            report("PASS tags filter in either spelling, and a drag under a filter lands after the visible card")

            // 5. Date views: a view only. My order on disk does not change, and dragging is off.
            let before = try ranks()
            coordinator.checkFind(.arrange(.createdOldest))
            await settle()
            try check(numbers() == [6, 5, 4, 3, 2, 1] && model.arrangement == .createdOldest, "created, oldest first: \(numbers())")
            coordinator.checkFind(.arrange(.createdNewest))
            await settle(300)
            try check(numbers() == [6, 1, 2, 3, 4, 5], "created, newest first: \(numbers())")
            coordinator.checkFind(.arrange(.editedOldest))
            await settle(300)
            try check(numbers() == [6, 4, 2, 5, 1, 3], "edited, oldest first: \(numbers())")
            coordinator.checkFind(.arrange(.editedNewest))
            await settle()
            try check(numbers() == [6, 3, 1, 5, 2, 4], "edited, newest first: \(numbers())")
            try check(try ranks() == before && diskOrder() == mine, "a date view leaves My order alone on disk")
            try check(!model.canRearrange, "dragging is off in a date view")
            let slot = model.layout.slots[1]
            model.dragChanged(cardID: model.cards[1].id, press: CGPoint(x: slot.midX, y: slot.midY),
                              location: CGPoint(x: slot.midX + 40, y: slot.midY + 10), speed: 300)
            try check(model.drag == nil && model.toast?.message?.contains("My Order") == true, "a drag in a date view is refused with a message")
            report("PASS the four date views show without changing My order; a drag there is refused and says why")

            // 6. Arrange by Date: the view on screen becomes My order, once. Cmd-Z gives the old order back.
            coordinator.checkFind(.arrangeByDate)
            await settle()
            try check(numbers() == [6, 3, 1, 5, 2, 4] && model.arrangement == .myOrder && model.canRearrange, "the date order is now My order: \(numbers())")
            try check(try diskOrder() == [6, 3, 1, 5, 2, 4], "and it is on disk")
            try check(Set(try ranks().values) == Set(before.values), "no new rank was made")
            try check(coordinator.checkUndo(), "Cmd-Z has the arrangement to undo")
            await settle()
            try check(numbers() == mine, "undo gives the old order back: \(numbers())")
            try check(try ranks() == before, "with every rank as it was")

            // 7. Straighten All, and its undo.
            let leans = Dictionary(uniqueKeysWithValues: try disk().orderedNotes.map { (number($0), $0.details.lean) })
            try check(leans.values.contains { $0.tiltDegrees != 0 }, "the fixture has leaning stickies")
            coordinator.checkFind(.straighten)
            await settle(900)
            try check(model.cards.allSatisfy { $0.tilt == 0 && $0.offsetX == 0 && $0.offsetY == 0 }, "every card is square")
            try check(try disk().orderedNotes.allSatisfy { $0.details.lean.tiltDegrees == 0 && $0.details.lean.offsetX == 0 }, "and so on disk")
            try check(coordinator.checkUndo(), "Cmd-Z has the straightening to undo")
            await settle()
            let back = Dictionary(uniqueKeysWithValues: try disk().orderedNotes.map { (number($0), $0.details.lean) })
            try check(back == leans, "undo gives every lean back")
            report("PASS Arrange by Date rewrites My order once with the same ranks, Straighten All squares every card, and both undo")

            // 8. A new sticky under a search: the search is put away, so the new sticky is not hidden.
            await search("cafe")
            coordinator.checkNewCard()
            guard await wait({ model.focus?.isAnimating == false }) else { throw CheckError.failed("the new sticky did not open") }
            try check(field.stringValue.isEmpty && !model.filtered && model.cards.count == 7, "a new sticky puts the search away")
            coordinator.checkEscape()
            guard await wait({ model.focus == nil }) else { throw CheckError.failed("the new sticky did not close") }
            await settle(300)
            try check(numbers() == mine, "left empty, it is gone and all stickies show: \(numbers())")

            try await checkDoneSearch()
        }

        private func checkDoneSearch() async throws {
            let other = try store.createBoard(name: "Search samples")
            let active = try store.create(text: "Other active café #work", board: other.id)
            let older = try store.create(text: "Older done café", board: other.id)
            let newer = try store.create(text: "Newer done café #work", board: other.id)
            let trashed = try store.create(text: "Permanently deleted café")
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            let now = Date()
            try drafts.markDone(older.id, at: now.addingTimeInterval(-60))
            try drafts.markDone(newer.id, at: now)
            try drafts.markDone(trashed.id)
            try drafts.deleteDone(trashed.id)

            try await typeKeys("cafe")
            try check(model.cards.map(\.title) == ["Find sample 1", "Find sample 3", active.plainText,
                                                   newer.plainText, older.plainText],
                      "search should put active matches first and Done matches newest first: \(model.cards.map(\.title))")
            try check(model.cards.suffix(2).allSatisfy { $0.isDone && $0.boardName == "Search samples" },
                      "completed matches should carry Done and their workspace name")
            try check(!model.canRearrange, "Done search results should not be reordered")

            coordinator.checkFind(.tag("work"))
            try check(model.cards.map(\.title) == ["Find sample 1", "Find sample 3", active.plainText, newer.plainText],
                      "tag and search should combine for Done matches")
            guard let index = model.cards.firstIndex(where: { $0.id == newer.id.uuidString }) else {
                throw CheckError.failed("the completed match is missing")
            }
            coordinator.checkFocus(index)
            guard await wait({ model.focus?.isAnimating == false && coordinator.checkEditor?.window != nil }),
                  let editor = coordinator.checkEditor, let window = editor.window else {
                throw CheckError.failed("the completed match did not open in Focus")
            }
            try check(model.focus?.card.isDone == true && model.boardMenu?.selected == NoteBoard.mainID,
                      "opening a completed match should keep the active workspace")
            guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 0, clickCount: 1, pressure: 1),
                  let menu = editor.menu(for: event), let restore = menu.items.firstIndex(where: { $0.title == "Restore" }) else {
                throw CheckError.failed("the completed note's editor menu has no Restore action")
            }
            menu.performActionForItem(at: restore)
            guard await wait({ model.focus == nil && store.notes[newer.id]?.details.doneAt == nil }) else {
                throw CheckError.failed("Restore did not bring the completed note back")
            }
            await search("")
            try check(model.boardMenu?.selected == NoteBoard.mainID && model.cards.allSatisfy { $0.boardID == NoteBoard.mainID },
                      "clearing search should return to the same workspace")
            report("PASS search includes marked Done results from other boards; tags combine, Focus offers Restore, and the workspace stays selected")
        }
    }

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw CheckError.failed(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesFindCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
