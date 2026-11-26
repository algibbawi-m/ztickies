#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated M7 check: new, empty new, pin, colour, duplicate, mark Done and undo, through the real spread
/// window and its controller. Launch with `-ZtickiesCardCheck YES`. It never opens the owner's notes.
/// Not covered here: a physical click on +, the right-click menu and the format bar's buttons.
@MainActor
enum CardCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesCardCheck") }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M7-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        for index in (1...3).reversed() {
            _ = try store.create(text: "Card sample \(index)\nSynthetic text.", color: .mint)
        }
        report("isolated fixture ready; existing notes untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            // The check changes "last colour used"; it is put back before quitting, on every path.
            let colorBefore = Preferences.lastColor
            Preferences.lastColor = .sky
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else {
                fail("spread did not open")
                Preferences.lastColor = colorBefore
                NSApp.terminate(nil)
                return
            }
            do {
                try await run(coordinator, store: store)
                try check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "the app in front stayed in front")
                report("PASS M7 card actions; physical clicks, the right-click menu and the format bar buttons remain manual")
            } catch { fail(error.localizedDescription) }
            Preferences.lastColor = colorBefore
            NSApp.terminate(nil)
        }
    }

    private static func run(_ coordinator: OverlayCoordinator, store: NoteStore) async throws {
        func cards() -> [SpreadCard] { coordinator.checkSpreadModel?.cards ?? [] }
        func titles() -> [String] { cards().map(\.title) }
        func disk() throws -> NoteStore {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh
        }
        func count(_ folder: URL) -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count ?? -1 }
        func focused() async -> Bool {
            await wait({
                guard coordinator.phase == .focus, let focus = coordinator.checkSpreadModel?.focus, !focus.isAnimating,
                      let editor = coordinator.checkEditor else { return false }
                return editor.window?.firstResponder === editor
            })
        }
        func back() async -> Bool { await wait({ coordinator.checkSpreadModel?.focus == nil && coordinator.phase == .spread }) }
        guard let panel = coordinator.checkSpreadPanel else { throw CheckError.failed("no spread window") }

        try check(titles() == ["Card sample 1", "Card sample 2", "Card sample 3"], "fixture order")

        // 1. +, type, Escape: the new sticky is in the grid and on disk.
        coordinator.checkNewCard()
        guard await focused() else { throw CheckError.failed("a new card did not reach Focus with the keyboard") }
        try check(cards().count == 4 && titles()[0].isEmpty, "the blank card is first")
        try check(coordinator.checkSpreadModel?.focus?.barShown == true, "the format bar shows in Focus")
        try check(count(store.layout.notes) == 6, "nothing is written for a new sticky with no text")
        coordinator.checkEditor?.insertText("Milk", replacementRange: NSRange(location: 0, length: 0))
        coordinator.checkEscape()
        guard await back() else { throw CheckError.failed("leaving the new card") }
        try check(titles() == ["Milk", "Card sample 1", "Card sample 2", "Card sample 3"], "the new sticky is first in the grid")
        try check(try disk().orderedNotes.first?.plainText == "Milk", "the new sticky is on disk")
        try check(try disk().orderedNotes.first?.details.color == .sky, "a new sticky takes the last colour used")
        report("PASS +, type, Escape: the new sticky is in the grid and saved")

        // 2. + and Escape without typing: nothing is left behind. Then the same with the Cmd-N key.
        coordinator.checkNewCard()
        guard await focused() else { throw CheckError.failed("second new card") }
        coordinator.checkEscape()
        guard await back() else { throw CheckError.failed("leaving the empty card") }
        key(panel, "n", flags: .command, code: 45)
        guard await focused() else { throw CheckError.failed("Cmd-N did not make a card") }
        try check(cards().count == 5, "Cmd-N adds a card")
        coordinator.checkEscape()
        guard await back() else { throw CheckError.failed("leaving the Cmd-N card") }
        try check(cards().count == 4 && count(store.layout.notes) == 8 && store.doneNotes(on: nil).isEmpty,
                  "an empty new sticky leaves no card, no file and nothing in Done")
        report("PASS + or Cmd-N then Escape without typing leaves nothing behind")

        // 3. Pin: it jumps to the front and shows as pinned.
        let last = cards()[3]
        coordinator.checkPerform(.togglePin, on: last.id)
        try check(cards()[0].id == last.id && cards()[0].pinned, "the pinned card is first")
        try check(try disk().notes[UUID(uuidString: last.id)!]?.details.pinned == true, "pin is saved")
        // 4. Colour.
        coordinator.checkPerform(.color(.rose), on: last.id)
        try check(Theme.paperNames[cards()[0].colorIndex] == "Rose", "the card shows the new colour")
        try check(try disk().notes[UUID(uuidString: last.id)!]?.details.color == .rose, "colour is saved")
        try check(Preferences.lastColor == .rose, "the next new sticky will take this colour")
        report("PASS pin moves a sticky to the front; colour changes and is remembered")

        // 5. Duplicate: the copy sits right after its original.
        let milk = cards()[1]
        coordinator.checkPerform(.duplicate, on: milk.id)
        try check(cards().count == 5 && titles()[2] == "Milk" && cards()[2].id != milk.id, "the copy follows its original")
        try check(count(store.layout.notes) == 10, "the copy is on disk")

        // 6. Mark Done, then Undo in the toast; mark Done again, then Cmd-Z.
        let order = cards().map(\.id)
        coordinator.checkPerform(.markDone, on: milk.id)
        try check(cards().count == 4 && coordinator.checkSpreadModel?.toast != nil, "Done removes the card and shows Undo")
        try check(store.doneNotes(on: nil).count == 1, "the sticky is in Done")
        try check(coordinator.checkUndoToast(), "Undo acts")
        try check(cards().map(\.id) == order && coordinator.checkSpreadModel?.toast == nil && store.doneNotes(on: nil).isEmpty,
                  "Undo returns the sticky to its place")
        coordinator.checkPerform(.markDone, on: milk.id)
        key(panel, "z", flags: .command, code: 6)
        try check(cards().map(\.id) == order && store.doneNotes(on: nil).isEmpty, "Cmd-Z returns the sticky to its place")
        try check(try disk().notes[UUID(uuidString: milk.id)!]?.plainText == "Milk", "the returned sticky is intact on disk")
        report("PASS duplicate; mark Done with Undo and with Cmd-Z")

        // 7. Pin and mark Done from Focus (the format bar's actions).
        let target = cards()[3]
        coordinator.checkFocus(3)
        guard await focused() else { throw CheckError.failed("Focus for the format bar actions") }
        coordinator.checkPerform(.togglePin, on: target.id)
        try check(coordinator.checkSpreadModel?.focus?.document.pinned == true && coordinator.phase == .focus,
                  "pin from Focus keeps the editor open")
        // Two pinned stickies keep their own order by rank; this one was made later, so it leads.
        try check(cards()[0].id == target.id && cards()[0].pinned, "the card's slot moved under the editor")
        coordinator.checkPerform(.markDone, on: target.id)
        guard await back() else { throw CheckError.failed("Mark Done from Focus did not close the editor") }
        try check(cards().count == 4 && coordinator.checkSpreadModel?.toast != nil, "Mark Done from Focus shows Undo")

        // 8. The toast goes after its 4 seconds; the sticky stays in Done.
        try? await Task.sleep(for: .seconds(Motion.undoToast + 0.5))
        try check(coordinator.checkSpreadModel?.toast == nil && store.doneNotes(on: nil).count == 1, "the toast expires, Done keeps the sticky")
        try check(!coordinator.checkUndoToast(), "nothing to undo after the toast")
        report("PASS pin and mark Done from Focus; the Undo toast expires after 4 s")
    }

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func key(_ panel: NSWindow, _ text: String, flags: NSEvent.ModifierFlags, code: UInt16) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: text, charactersIgnoringModifiers: text,
                                           isARepeat: false, keyCode: code) else { return }
        NSApp.sendEvent(event)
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

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesCardCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
