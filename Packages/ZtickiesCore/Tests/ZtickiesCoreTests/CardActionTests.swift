import Foundation
import Testing
@testable import ZtickiesCore

/// M7: new, pin, colour, duplicate, delete and undo, as the store and its draft overlay see them.
@MainActor
struct CardActionTests {
    private func makeStore() throws -> (NoteStore, NoteDrafts, Autosaver, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let autosaver = Autosaver(store: store)
        return (store, NoteDrafts(store: store, autosaver: autosaver), autosaver, root)
    }

    private func files(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    private func rtf(_ text: String) throws -> Data { try RTFCodec.encode(NSAttributedString(string: text)) }

    @Test func aNewStickyLeftEmptyLeavesNothingBehind() throws {
        let (store, drafts, autosaver, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try store.create(text: "Old")
        let new = try drafts.newNote(color: .sky)
        // It is first in the order at once, but nothing is written until it has text.
        #expect(drafts.orderedNotes.map(\.id) == [new.id, old.id])
        #expect(drafts.isUnsaved(new.id))
        #expect(drafts.isBlank(new.id))
        #expect(files(store.layout.notes).count == 2)
        // Whitespace is still empty, and must not be scheduled for saving.
        try drafts.update(id: new.id, rtfData: rtf("  \n "))
        #expect(autosaver.pendingCount == 0)
        try drafts.discard(new.id)
        try drafts.flush()
        #expect(drafts.orderedNotes.map(\.id) == [old.id])
        #expect(files(store.layout.notes).count == 2)
        #expect(files(store.layout.trash).isEmpty)
    }

    @Test func aNewStickyWithTextIsSavedWithItsColour() throws {
        let (store, drafts, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let new = try drafts.newNote(color: .rose)
        try drafts.update(id: new.id, rtfData: rtf("Milk"))
        try drafts.flush()
        #expect(!drafts.isUnsaved(new.id))
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.notes[new.id]?.plainText == "Milk")
        #expect(fresh.notes[new.id]?.details.color == .rose)
    }

    @Test func textTypedThenErasedBeforeTheSaveIsNeverWritten() throws {
        let (store, drafts, autosaver, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let new = try drafts.newNote(color: .butter)
        try drafts.update(id: new.id, rtfData: rtf("a"))
        #expect(autosaver.pendingCount == 1)
        try drafts.update(id: new.id, rtfData: rtf(""))
        #expect(autosaver.pendingCount == 0)
        try drafts.flush()
        #expect(files(store.layout.notes).isEmpty)
    }

    @Test func aSavedStickyErasedAgainGoesToDoneWhenDiscarded() throws {
        let (store, drafts, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let new = try drafts.newNote(color: .butter)
        try drafts.update(id: new.id, rtfData: rtf("a"))
        try drafts.flush()
        try drafts.update(id: new.id, rtfData: rtf(""))
        try drafts.discard(new.id)
        #expect(store.orderedNotes.isEmpty)
        #expect(store.doneNotes(on: nil).map(\.id) == [new.id])
        #expect(drafts.note(new.id)?.plainText == "a")
    }

    @Test func pinMovesAStickyToTheFrontAndSurvivesAPendingEdit() throws {
        let (store, drafts, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try store.create(text: "First")
        let second = try store.create(text: "Second")
        #expect(drafts.orderedNotes.map(\.id) == [second.id, first.id])
        // An edit is waiting to be saved; the pin must not be overwritten by that older copy of the details.
        try drafts.update(id: first.id, rtfData: rtf("First, edited"))
        try drafts.updateDetails(first.id) { $0.pinned = true }
        try drafts.updateDetails(first.id) { $0.color = .mint }
        try drafts.flush()
        #expect(drafts.orderedNotes.map(\.id) == [first.id, second.id])
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.notes[first.id]?.details.pinned == true)
        #expect(fresh.notes[first.id]?.details.color == .mint)
        #expect(fresh.notes[first.id]?.plainText == "First, edited")
        try drafts.updateDetails(first.id) { $0.pinned = false }
        #expect(drafts.orderedNotes.map(\.id) == [second.id, first.id])
    }

    @Test func duplicateSitsRightAfterItsOriginal() throws {
        let (store, drafts, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let c = try store.create(text: "C")
        let b = try store.create(text: "B", color: .lilac)
        let a = try store.create(text: "A")
        try drafts.updateDetails(b.id) { $0.pinned = false }
        let copy = try drafts.duplicate(b.id)
        #expect(copy.id != b.id)
        #expect(copy.plainText == "B")
        #expect(copy.details.color == .lilac)
        #expect(drafts.orderedNotes.map(\.id) == [a.id, b.id, copy.id, c.id])
        // The last sticky has no neighbour after it.
        let last = try drafts.duplicate(c.id)
        #expect(drafts.orderedNotes.map(\.id) == [a.id, b.id, copy.id, c.id, last.id])
        // A pinned copy stays among the pinned ones.
        try drafts.updateDetails(a.id) { $0.pinned = true }
        let pinnedCopy = try drafts.duplicate(a.id)
        #expect(pinnedCopy.details.pinned)
        #expect(drafts.orderedNotes.map(\.id) == [a.id, pinnedCopy.id, b.id, copy.id, c.id, last.id])
        #expect(files(store.layout.notes).count == 12)
    }

    @Test func doneThenUndoBringsTheSameStickyBack() throws {
        let (store, drafts, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let keep = try store.create(text: "Keep")
        let gone = try store.create(text: "Gone", color: .peach)
        try drafts.updateDetails(gone.id) { $0.pinned = true }
        try drafts.update(id: gone.id, rtfData: rtf("Gone, with a last edit"))
        let before = drafts.note(gone.id)!
        try drafts.markDone(gone.id)
        #expect(drafts.orderedNotes.map(\.id) == [keep.id])
        #expect(drafts.doneNotes(on: nil).map(\.id) == [gone.id])
        try drafts.undoDoneChange(gone.id, to: before.details)
        let back = try #require(drafts.note(gone.id))
        #expect(back.plainText == "Gone, with a last edit")
        #expect(back.details.color == .peach)
        #expect(back.details.pinned)
        #expect(back.details.rank == before.details.rank)
        #expect(back.details.deletedAt == nil)
        #expect(drafts.orderedNotes.map(\.id) == [gone.id, keep.id])
        #expect(files(store.layout.trash).isEmpty)
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.notes[gone.id]?.plainText == "Gone, with a last edit")
        #expect(fresh.notes[gone.id]?.details.deletedAt == nil)
    }

    @Test func unknownFieldsSurviveMarkDoneAndRestore() throws {
        let (store, _, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let note = try store.create(text: "Strings later")
        var details = note.details
        details.unknownFields["string"] = .string("red")
        try store.saveDetails(id: note.id, details: details)
        try store.markDone(note.id, at: Date())
        try store.restoreDone(note.id, avoiding: [], at: Date())
        let back = try #require(store.notes[note.id])
        #expect(back.details.unknownFields["string"] == .string("red"))
    }
}
