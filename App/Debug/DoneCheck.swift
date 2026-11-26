#if DEBUG
import AppKit
import ZtickiesCore

@MainActor
enum DoneCheck {
    nonisolated static var requested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesDoneCheck") }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard requested else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Done-\(UUID())")
        let store = try NoteStore(layout: FileLayout(applicationSupport: folder, development: true))
        _ = try store.create(text: "First sample")
        _ = try store.create(text: "Second sample")
        let otherBoard = try store.createBoard(name: "Other samples")
        let other = try store.create(text: "Other completed sample", board: otherBoard.id)
        let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
        try drafts.markDone(other.id)
        return store
    }

    static func runIfRequested(_ board: OverlayCoordinator, store: NoteStore?, out: OutStickyController) {
        guard requested else { return }
        Task { @MainActor in
            do {
                guard let store else { throw Failure("fixture store unavailable") }
                try await run(board, store: store, out: out)
                NSApp.terminate(nil)
            } catch {
                print("ZtickiesDoneCheck FAIL \(error.localizedDescription)")
                exit(EXIT_FAILURE)
            }
        }
    }

    private static func run(_ board: OverlayCoordinator, store: NoteStore, out: OutStickyController) async throws {
        guard let first = store.orderedNotes.first(where: { $0.plainText == "First sample" }),
              let second = store.orderedNotes.first(where: { $0.plainText == "Second sample" }) else {
            throw Failure("sample stickies missing")
        }
        Preferences.loosePaper = .off
        out.checkHoldsPointer = true
        board.toggleSpread(viaShortcut: false)
        try await wait("the board to open") { board.phase == .spread && board.checkSpreadModel?.isAnimating == false }
        guard let model = board.checkSpreadModel else { throw Failure("spread model missing") }
        let firstID = first.id.uuidString
        let secondID = second.id.uuidString
        let initialOrder = model.cards.map(\.id)

        board.checkPerform(.deleteDone, on: firstID)
        try expect(board.checkDeleteDoneLine == nil && store.notes[first.id] != nil,
                   "an active sticky could be deleted from the board")
        board.checkPerform(.markDone, on: firstID)
        try expect(model.cards.map(\.id) == [secondID] && model.doneCount == 1 && model.toast?.kind == .markedDone,
                   "marking Done did not remove the card and offer Undo")
        // Visual pass block 4: the card's picture flies into the toolbar's Done control, which shows from the first
        // done sticky. Under Reduce Motion the picture fades where it is: it still ends at the control's centre.
        guard let doneCentre = model.doneControlCentre else { throw Failure("the toolbar's Done control is not drawn") }
        try expect(model.movingToBubble.count == 1 && model.movingToBubble.first?.to == doneCentre,
                   "the card marked Done did not fly into the toolbar's Done control")
        try expect(board.checkUndoToast() && model.cards.map(\.id) == initialOrder
                   && store.notes[first.id]?.details.rank == first.details.rank,
                   "Undo did not restore the original card position")
        print("ZtickiesDoneCheck PASS Mark Done removes a card, flies it into the Done control, shows its count and Undo restores the old slot")

        board.checkPerform(.markDone, on: firstID)
        board.checkFind(.showDone)
        try expect(model.showsDone && model.cards.map(\.id) == [firstID] && !model.canRearrange,
                   "the Done pile did not show the card or prevent dragging")
        board.checkPerform(.restoreDone, on: firstID)
        try expect(model.cards.isEmpty && model.toast?.kind == .restoredDone, "Restore did not remove the completed card")
        // It flies into the open board's bubble, the pill, as a card moved to another board does.
        let home = model.boardMenu?.selectedIndex.flatMap { BoardBubbleLayout.target(forBoard: $0, in: model.boardStrip.items) }
        try expect(home.flatMap { model.bubbleCentre($0) } == model.movingToBubble.last?.to && model.movingToBubble.count == 1,
                   "the restored card did not fly into the open board's bubble")
        try expect(board.checkUndoToast() && model.cards.map(\.id) == [firstID], "Undo did not put the card back in Done")
        board.checkPerform(.restoreDone, on: firstID)
        board.checkEscape()
        try expect(!model.showsDone && model.cards.first?.id == firstID, "Escape did not return to the restored card at the front")
        print("ZtickiesDoneCheck PASS the Done pile disables dragging and Restore flies the card home to the front")

        board.checkPerform(.keepOnScreen, on: secondID)
        guard let sticky = out.checkStickies.first(where: { $0.note == second.id }),
              let actions = out.checkActions(sticky.id), let paper = out.checkPanel(sticky.id),
              let floating = out.checkModel(sticky.id) else { throw Failure("the sample floating sticky did not open") }
        out.checkPointerOn(sticky.id)
        let done = floating.layout.done
        out.checkPress(sticky.id, at: CGPoint(x: paper.frame.minX + done.midX, y: paper.frame.maxY - done.midY))
        try await wait("the floating sticky to go away") {
            store.notes[second.id]?.details.doneAt != nil && !out.checkStickies.contains { $0.note == second.id && $0.phase == .staying }
        }
        actions.undo()
        try expect(store.notes[second.id]?.details.doneAt == nil && !out.checkStickies.contains { $0.note == second.id },
                   "undoing floating Done should restore the card without reopening the floating window")
        board.checkPerform(.markDone, on: secondID)
        board.checkFind(.showDone)
        try expect(model.cards.map(\.id) == [secondID], "the floating sticky was not in Done")
        print("ZtickiesDoneCheck PASS the floating foot marks Done and Undo only restores the board card")

        board.checkEscape()
        board.checkPerform(.markDone, on: firstID)
        board.checkFind(.showDone)
        board.checkPerform(.deleteDone, on: firstID)
        try expect(board.checkDeleteDoneLine == "Permanently delete this sticky?"
                   && board.checkSpreadPanel?.attachedSheet == nil, "Delete now did not ask for confirmation")
        board.checkEscape()
        try expect(board.checkDeleteDoneLine == nil && model.showsDone && model.cards.count == 2,
                   "Escape did not cancel the question alone")
        board.checkPerform(.deleteDone, on: firstID)
        board.checkReturnKey()
        try expect(board.checkDeleteDoneLine != nil && store.notes[first.id] != nil,
                   "Return answered the permanent delete question")
        board.checkClickDeleteDoneCancel()
        try expect(board.checkDeleteDoneLine == nil && store.notes[first.id] != nil, "Cancel removed the sticky")
        board.checkPerform(.deleteDone, on: firstID)
        board.checkClickDeleteDoneConfirm()
        try await wait("the confirmed sticky to disappear from Done") {
            board.checkDeleteDoneLine == nil && model.cards.map(\.id) == [secondID] && store.notes[first.id] == nil
        }
        let reopened = try NoteStore(layout: store.layout)
        try reopened.load()
        try expect(reopened.notes[first.id] == nil && reopened.notes[second.id]?.details.doneAt != nil,
                   "permanent deletion did not stay on disk or changed a second sticky")
        try expect(reopened.doneNotes(on: nil).count == 2, "deleting one sticky changed another board's pile")
        print("ZtickiesDoneCheck PASS Delete now requires confirmation, Escape, Cancel and Return preserve the sticky, and confirmation removes only that sticky after reopening")
    }

    private static func wait(_ description: String, until: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(6)
        while !until() {
            guard ContinuousClock.now < limit else { throw Failure("timed out waiting for \(description)") }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private static func expect(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure(description) }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }
}
#endif
