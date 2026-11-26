#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated M8 check: the real peek. Launch with `-ZtickiesPeekCheck notes` (seven stickies, two
/// pinned) or `-ZtickiesPeekCheck empty` (none). It opens the peek on the main screen as a hover would,
/// and clicks in it with mouse events sent to the peek window from inside the app.
/// It never opens the owner's notes and does not count as one of his first three opens.
/// Not covered here: a real hover at the top edge, and scrolling the shelf with the wheel.
@MainActor
enum PeekCheck {
    private static var mode: String { UserDefaults.standard.string(forKey: "ZtickiesPeekCheck") ?? "" }
    static var isRequested: Bool { mode == "notes" || mode == "empty" }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M8-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        if mode == "notes" {
            var made: [Note] = []
            for index in (1...7).reversed() {
                made.append(try store.create(text: "Peek sample \(index)\nSynthetic text.", color: .peach))
            }
            for note in made.suffix(2) {
                var details = store.notes[note.id]!.details
                details.pinned = true
                try store.saveDetails(id: note.id, details: details)
            }
        }
        report("isolated fixture ready: \(store.notes.count) stickies; existing notes untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let opens = Preferences.peekOpens
            coordinator.checkHoldsPeek = true
            do {
                let run = Run(coordinator: coordinator, store: store)
                if mode == "notes" { try await run.notes() } else { try await run.empty() }
                try check(Preferences.peekOpens == opens, "the check's opens are not counted as the owner's")
                try check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "the app in front stayed in front")
                report("PASS M8 real peek (\(mode)); a real hover and wheel scrolling of the shelf remain manual")
            } catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore

        var peek: PeekWindowController { coordinator.checkPeek! }
        var spread: SpreadModel? { coordinator.checkSpreadModel }
        func files(_ folder: URL) -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count ?? -1 }
        func disk() throws -> NoteStore {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh
        }

        /// A click at a point of the peek window (its own coordinates, top-left origin).
        func click(_ point: CGPoint) async {
            let panel = peek.panel
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: panel.frame.height - point.y),
                                                     modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                                     clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
                panel.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(30))
            }
        }

        func hover(hint: Bool) async throws {
            coordinator.checkHover(hint: hint)
            guard await wait({ coordinator.phase == .peek && peek.model.contentShown }) else {
                throw CheckError.failed("the peek did not open")
            }
            // The shelf takes clicks once it has been drawn.
            try? await Task.sleep(for: .milliseconds(300))
        }

        func focused() async -> Bool {
            await wait({
                guard coordinator.phase == .focus, let focus = spread?.focus, !focus.isAnimating,
                      let editor = coordinator.checkEditor else { return false }
                return editor.window?.firstResponder === editor
            })
        }

        /// Escape until everything is closed.
        func closeAll() async throws {
            for _ in 0..<3 where coordinator.phase != .idle {
                coordinator.checkEscape()
                _ = await wait({ coordinator.phase == .spread || coordinator.phase == .idle })
            }
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the spread did not close") }
            try? await Task.sleep(for: .milliseconds(300))
        }

        func notes() async throws {
            let order = store.orderedNotes
            let screenWidth = NSScreen.main?.frame.width ?? 0
            let widest = min(Theme.peekMaxWidth, screenWidth - 160)

            // 1. The shelf shows the real stickies, pinned first, in a panel that fits them, with the hint.
            try await hover(hint: true)
            try check(peek.model.cards.map(\.id) == order.map(\.id.uuidString), "the shelf holds the stickies in the spread's order")
            try check(Array(peek.model.cards.map(\.pinned).prefix(3)) == [true, true, false], "pinned stickies come first")
            try check(peek.model.cards.first?.title == "Peek sample 1", "a mini shows the sticky's first line")
            try check(peek.model.shelf.width == widest, "seven minis: the widest panel, \(peek.model.shelf.width) pt")
            try check(peek.model.hint && peek.model.shelf.height == Theme.peekHeight + Theme.peekHintHeight,
                      "with the hint the panel is 18 pt taller")
            // A click on the panel itself, beside the minis: the spread opens, with no sticky in Focus.
            await click(CGPoint(x: peek.model.shelf.minX + 5, y: peek.model.shelf.minY + 5))
            guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("a click on the panel did not open the spread") }
            try check(spread?.focus == nil && spread?.cards.count == 7, "a click on the panel opens the spread, nothing in Focus")
            if case .peek = spread?.source {} else { throw CheckError.failed("the spread did not take over from the shelf") }
            try await closeAll()
            report("PASS the shelf shows the real stickies, pinned first; a click on the panel opens the spread")

            // 2. A click on a mini: the spread opens with that sticky ready to type in.
            try await hover(hint: false)
            try check(!peek.model.hint && peek.model.shelf.height == Theme.peekHeight, "without the hint the panel has its normal height")
            let target = order[2]
            await click(ShelfLayout.miniCenter(2, in: peek.model.shelf, scroll: 0, showsBoard: peek.model.boardMenu?.showsPeekBubbles == true))
            guard await focused() else { throw CheckError.failed("a click on a mini did not open that sticky for typing") }
            try check(spread?.focus?.card.id == target.id.uuidString && spread?.focus?.isNew == false, "the clicked sticky is the one in Focus")
            let length = (target.plainText as NSString).length
            try check(coordinator.checkEditor?.selectedRange().location == length, "the caret is at the end of its text")
            coordinator.checkEditor?.insertText(" Typed.", replacementRange: NSRange(location: length, length: 0))
            coordinator.checkEscape()
            guard await wait({ spread?.focus == nil && coordinator.phase == .spread }) else { throw CheckError.failed("leaving Focus") }
            try check(spread?.cards.count == 7, "all the stickies are in the spread")
            try check(try disk().notes[target.id]?.plainText == target.plainText + " Typed.", "what was typed is saved")
            try await closeAll()
            report("PASS a click on a mini opens the spread with that sticky ready to type in")

            // 3. The +: a new sticky, straight into Focus. Left empty, it leaves nothing behind.
            try await hover(hint: false)
            try check(peek.model.cards[2].text.hasSuffix("Typed.") || peek.model.cards[2].title.hasSuffix("Typed."),
                      "the shelf shows the edit made a moment ago")
            await click(ShelfLayout.plusCenter(in: peek.model.shelf))
            guard await focused() else { throw CheckError.failed("the + did not open a new sticky for typing") }
            try check(spread?.focus?.isNew == true && spread?.cards.count == 8 && spread?.shelfCards.count == 7,
                      "the new sticky is dealt with the others")
            try check(files(store.layout.notes) == 14, "nothing is written for an empty new sticky")
            coordinator.checkEscape()
            guard await wait({ spread?.focus == nil && coordinator.phase == .spread }) else { throw CheckError.failed("leaving the new sticky") }
            try check(spread?.cards.count == 7 && files(store.layout.notes) == 14
                      && store.doneNotes(on: nil).isEmpty && !FileManager.default.fileExists(atPath: store.layout.trash.path),
                      "left empty, the new sticky leaves no card, no file and no Done entry")
            try await closeAll()
            report("PASS the + opens the spread with a new sticky; left empty it leaves nothing behind")
        }

        func empty() async throws {
            try await hover(hint: false)
            try check(peek.model.cards.isEmpty, "no stickies: the shelf is empty")
            try check(peek.model.shelf.width == Theme.peekMinWidth, "the empty panel is the smallest: \(peek.model.shelf.width) pt")
            await click(ShelfLayout.plusCenter(in: peek.model.shelf))
            guard await focused() else { throw CheckError.failed("the + in the empty peek did not open a new sticky") }
            coordinator.checkEditor?.insertText("First sticky", replacementRange: NSRange(location: 0, length: 0))
            coordinator.checkEscape()
            guard await wait({ spread?.focus == nil && coordinator.phase == .spread }) else { throw CheckError.failed("leaving the new sticky") }
            try check(spread?.cards.map(\.title) == ["First sticky"], "the first sticky is in the spread")
            try check(try disk().orderedNotes.map(\.plainText) == ["First sticky"], "the first sticky is on disk")
            try await closeAll()
            try await hover(hint: false)
            try check(peek.model.cards.map(\.title) == ["First sticky"], "the shelf now shows it")
            try await closeAll()
            report("PASS with no stickies the peek offers +; the first sticky is saved and shown")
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

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesPeekCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
