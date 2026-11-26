#if DEBUG
import AppKit
import ZtickiesCore

@MainActor
enum BoardsCheck {
    nonisolated static var requested: Bool {
        ["YES", "reopen"].contains(UserDefaults.standard.string(forKey: "ZtickiesBoardsCheck") ?? "")
    }

    private static var reopening: Bool { UserDefaults.standard.string(forKey: "ZtickiesBoardsCheck") == "reopen" }
    private static let token = UserDefaults.standard.string(forKey: "ZtickiesBoardsFixture")
        .flatMap(UUID.init(uuidString:)) ?? UUID()

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard requested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Boards-\(token.uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        try store.load()
        if !reopening {
            _ = try store.create(text: "Main shared #home", color: .mint)
        }
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?, out: OutStickyController) {
        guard requested, let store else { return }
        Task { @MainActor in
            do {
                try await open(coordinator)
                if reopening {
                    try expect(coordinator.checkSpreadModel?.boardMenu?.name == "Work", "the first workspace opens after restart")
                    try expect(titles(coordinator) == ["Work shared #clinic"], "the reopened board only deals Work")
                    print("ZtickiesBoardsCheck PASS workspace 1 opens in a new app process")
                } else {
                    try await run(coordinator, store: store, out: out)
                }
            } catch {
                print("ZtickiesBoardsCheck FAIL \(error.localizedDescription)")
                if reopening { exit(EXIT_FAILURE) }
            }
            NSApp.terminate(nil)
        }
    }

    private static func run(_ coordinator: OverlayCoordinator, store: NoteStore, out: OutStickyController) async throws {
        try expect(titles(coordinator) == ["Main shared #home"], "legacy sticky is on Main")
        guard let main = store.orderedNotes.first?.id, let work = coordinator.checkCreateBoard("Work"),
              let workNote = coordinator.saveDictated("Work shared #clinic") else { throw Failure("could not create fixture boards") }
        try expect(store.notes[workNote]?.details.board == work.id, "a new sticky goes to the open board")
        try expect(titles(coordinator) == ["Work shared #clinic"], "the board picker only deals Work")
        try expect(coordinator.checkSpreadModel?.tags.map(\.key) == ["clinic"], "Work has only its own hashtags")
        try await wait("the toolbar draws Work as the open pill") { coordinator.checkOpenBoardBubble == work.id }
        try expect(coordinator.checkClickBoardBubble(NoteBoard.mainID), "a click on Main's bubble in the toolbar opens Main")
        try expect(titles(coordinator) == ["Main shared #home"], "Main has its own sticky")
        try expect(coordinator.checkSpreadModel?.tags.map(\.key) == ["home"], "Main has only its own hashtags")
        try await openByKey(2, code: 19, board: work.id, coordinator)
        print("ZtickiesBoardsCheck PASS the real board bubbles, Cmd-2, scoped cards and scoped tags")

        coordinator.checkPerform(.keepOnScreen, on: workNote.uuidString)
        try await openByKey(1, code: 18, board: NoteBoard.mainID, coordinator)
        try expect(out.checkStickies.first(where: { $0.note == workNote })?.phase == .staying,
                   "kept Work sticky stays out across a switch")

        coordinator.checkPerform(.moveToBoard(work.id), on: main.uuidString)
        try expect(titles(coordinator).isEmpty && store.notes[main]?.details.board == work.id,
                   "Move to changes the board and removes the card from Main")
        try expect(coordinator.checkUndo() && titles(coordinator) == ["Main shared #home"], "Cmd-Z puts the card back on Main")
        coordinator.checkDeleteBoard(work.id)
        try expect(store.orderedBoards.count == 1 && Set(titles(coordinator)) == ["Main shared #home", "Work shared #clinic"],
                   "delete moves Work's sticky to Main")
        coordinator.checkUndoBoardDeletion()
        try expect(store.orderedBoards.map(\.id).contains(work.id) && titles(coordinator) == ["Main shared #home"],
                   "Undo brings Work and its sticky back")
        print("ZtickiesBoardsCheck PASS a kept sticky stays out across a switch; Move to and board deletion undo correctly")

        coordinator.checkFind(.query("shared"))
        try expect(titles(coordinator) == ["Main shared #home", "Work shared #clinic"], "search puts the current board first")
        try expect(coordinator.checkSpreadModel?.cards.last?.boardName == "Work", "result from Work has its board name")
        coordinator.checkFocus(1)
        try await wait("the Work result opens in Focus") { coordinator.phase == .focus }
        try expect(coordinator.checkBoardSelection == NoteBoard.mainID, "opening a match leaves Main selected")
        coordinator.checkEscape()
        try await wait("Focus closes") { coordinator.phase == .spread && coordinator.checkSpreadModel?.focus == nil }
        coordinator.checkFind(.query(""))
        try expect(titles(coordinator) == ["Main shared #home"], "clearing search returns to Main")

        try await openByKey(0, code: 29, board: nil, coordinator)
        try expect(coordinator.checkSpreadModel?.tags.map(\.key).sorted() == ["clinic", "home"], "All boards has both sets of hashtags")
        try expect(coordinator.checkSpreadModel?.canRearrange == false, "All boards does not rearrange or tear off")
        print("ZtickiesBoardsCheck PASS search opens the other board's note without switching; All boards groups the cards")

        try await openByKey(1, code: 18, board: NoteBoard.mainID, coordinator)
        try expect(coordinator.checkPickBoardDefault(work.id), "the board picker makes Work default")
        try expect(store.orderedBoards.map(\.id) == [work.id, NoteBoard.mainID], "Work moved to position 1")
        try expect(coordinator.checkBoardSelection == NoteBoard.mainID, "choosing a default leaves the open workspace in place")
        try await openByKey(1, code: 18, board: work.id, coordinator)
        try await openByKey(2, code: 19, board: NoteBoard.mainID, coordinator)
        coordinator.checkEscape()
        try await wait("the board closes after switching away from the default") { coordinator.phase == .idle }
        try await open(coordinator)
        try expect(titles(coordinator) == ["Work shared #clinic"], "opening starts on workspace 1 after using workspace 2")
        var ninth = work.id
        for position in 3...9 { ninth = try store.createBoard(name: "Sample workspace \(position)").id }
        try await openByKey(9, code: 25, board: ninth, coordinator)
        print("ZtickiesBoardsCheck PASS Make Default changes the next opening and the positional shortcuts work through Command-9")

        try await openByKey(2, code: 19, board: NoteBoard.mainID, coordinator)
        coordinator.checkPerform(.keepOnScreen, on: main.uuidString)
        coordinator.checkEscape()
        try await wait("the board closes with a sticky from workspace 2 kept out") { coordinator.phase == .idle }
        coordinator.openSticky(main)
        try await wait("Open in Stickies focuses the requested sticky") {
            editorIsFocused(on: main, coordinator)
        }
        try expect(coordinator.checkBoardSelection == work.id, "opening a specific sticky keeps workspace 1 selected")
        coordinator.checkEscape()
        try await wait("the other workspace's sticky returns") {
            coordinator.phase == .spread && coordinator.checkSpreadModel?.focus == nil
        }
        try expect(titles(coordinator) == ["Work shared #clinic"], "the open board still shows only its own cards")
        coordinator.openSticky(main)
        try await wait("Open in Stickies also focuses the requested sticky while the board is open") {
            editorIsFocused(on: main, coordinator)
        }
        coordinator.checkEscape()
        try await wait("the other workspace's sticky returns again") {
            coordinator.phase == .spread && coordinator.checkSpreadModel?.focus == nil
        }
        print("ZtickiesBoardsCheck PASS Open in Stickies focuses a floating note from another workspace without switching")

        try await nameBar(coordinator, store: store)

        try await openByKey(2, code: 19, board: NoteBoard.mainID, coordinator)
        coordinator.checkEscape()
        try await wait("the board closes before relaunch") { coordinator.phase == .idle }
        out.checkEndForRestart()
        try await relaunch()
    }

    /// New Board… from the open board (visual pass block 1: making and editing boards): the name bar opens inside
    /// the board, which stays open; accepting makes the board, and a cancel makes nothing.
    private static func nameBar(_ coordinator: OverlayCoordinator, store: NoteStore) async throws {
        let before = store.orderedBoards.count
        let open = coordinator.checkBoardSelection
        coordinator.checkBoardCommand(.new)
        try await wait("New Board… shows the name bar") { coordinator.checkBoardNameShowing }
        try expect(coordinator.phase == .spread && !coordinator.checkBoardNamePromptShowing,
                   "the board is still showing, with no alert")
        try await wait("the name bar has the keyboard") { coordinator.checkBoardNameHasKeyboard }
        try commandKey(1, code: 18, coordinator)
        try expect(coordinator.checkBoardSelection == open && coordinator.checkBoardNameShowing,
                   "Command-1 picks no board while the name bar is open")
        coordinator.checkTypeBoardName("Recipes")
        coordinator.checkAcceptBoardName()
        try expect(!coordinator.checkBoardNameShowing, "accepting closes the name bar")
        guard let recipes = store.orderedBoards.first(where: { $0.name == "Recipes" }) else {
            throw Failure("accepting did not create Recipes")
        }
        try expect(store.orderedBoards.count == before + 1 && coordinator.checkBoardSelection == recipes.id,
                   "accepting creates Recipes and opens it")
        try expect(coordinator.phase == .spread, "the board is still showing after the new board is made")
        print("ZtickiesBoardsCheck PASS New Board… names the board in the open board, and Command's numbers wait")

        coordinator.checkBoardCommand(.new)
        try await wait("New Board… shows the name bar again") { coordinator.checkBoardNameShowing }
        try await wait("the name bar has the keyboard again") { coordinator.checkBoardNameHasKeyboard }
        coordinator.checkEscapeKey()
        try expect(!coordinator.checkBoardNameShowing, "Escape cancels the name bar")
        try expect(store.orderedBoards.count == before + 1 && coordinator.checkBoardSelection == recipes.id,
                   "a cancel creates nothing")
        try expect(coordinator.phase == .spread, "Escape leaves the board showing")
        try await wait("the search field has the keyboard again") { coordinator.checkSearchHasKeyboard }
        print("ZtickiesBoardsCheck PASS Escape cancels only the name bar, and the search field takes the keyboard back")
    }

    /// Command with a digit, sent to the board's window as the keyboard sends it.
    private static func commandKey(_ number: Int, code: UInt16, _ coordinator: OverlayCoordinator) throws {
        guard let panel = coordinator.checkSpreadPanel,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: String(number), charactersIgnoringModifiers: String(number),
                                           isARepeat: false, keyCode: code) else { throw Failure("can't send a board shortcut") }
        NSApp.sendEvent(event)
    }

    private static func relaunch() async throws {
        guard let executable = Bundle.main.executableURL else { throw Failure("no Debug executable to reopen") }
        // The child uses the same throwaway storage. The parent is already off screen.
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-ZtickiesBoardsCheck", "reopen", "-ZtickiesBoardsFixture", token.uuidString]
        try process.run()
        do {
            try await wait("the restart check exits") { !process.isRunning }
        } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
        try expect(process.terminationStatus == 0, "the restart check passed")
    }

    private static func open(_ coordinator: OverlayCoordinator) async throws {
        coordinator.toggleSpread()
        try await wait("the board opens") { coordinator.phase == .spread }
    }

    private static func openByKey(_ number: Int, code: UInt16, board: UUID?, _ coordinator: OverlayCoordinator) async throws {
        guard let panel = coordinator.checkSpreadPanel,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                           context: nil, characters: String(number), charactersIgnoringModifiers: String(number),
                                           isARepeat: false, keyCode: code) else { throw Failure("can't send a board shortcut") }
        NSApp.sendEvent(event)
        try await wait("Cmd-\(number) opens the requested board") { coordinator.checkBoardSelection == board }
    }

    private static func titles(_ coordinator: OverlayCoordinator) -> [String] {
        coordinator.checkSpreadModel?.cards.map(\.title) ?? []
    }

    private static func editorIsFocused(on id: UUID, _ coordinator: OverlayCoordinator) -> Bool {
        guard coordinator.phase == .focus, coordinator.checkSpreadModel?.focus?.document.id == id,
              let editor = coordinator.checkEditor else { return false }
        return editor.window?.firstResponder === editor
    }

    private static func wait(_ message: String, until ready: () -> Bool) async throws {
        for _ in 0..<150 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(message)
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message) }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
#endif
