import Foundation
import Testing
@testable import ZtickiesCore

/// M15: two stickies must never share a rank, and a pair that already does must not stop a drag.
/// A rank is a sticky's place in My order. `FractionalRank.between` refuses two equal ranks, so a
/// shared rank used to make the next drop between those two stickies fail.
@MainActor
struct RankTieTests {
    private func makeStore() throws -> (NoteStore, NoteDrafts, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        return (store, NoteDrafts(store: store, autosaver: Autosaver(store: store)), root)
    }

    private func setPinned(_ pinned: Bool, _ id: UUID, in store: NoteStore) throws {
        guard var details = store.notes[id]?.details else { return }
        details.pinned = pinned
        try store.saveDetails(id: id, details: details)
    }

    private func ranksAreUnique(_ store: NoteStore) -> Bool {
        Set(store.notes.values.map(\.details.rank)).count == store.notes.count
    }

    @Test func aStickyMadeAfterAPinGetsARankOfItsOwn() throws {
        let (store, drafts, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let b = try store.create(text: "B")
        let a = try store.create(text: "A")
        try setPinned(true, a.id, in: store)
        // The front of the unpinned stickies is where the pinned one used to be.
        let n = try store.create(text: "N")
        #expect(ranksAreUnique(store))
        // The same through the path Cmd-N takes: a sticky that is not written yet.
        let unsaved = try drafts.newNote(color: .sky)
        #expect(!store.notes.values.map(\.details.rank).contains(unsaved.details.rank))
        try drafts.discard(unsaved.id)
        // Unpinned again, the old pinned sticky and the new one are neighbours. A drop between them works.
        try setPinned(false, a.id, in: store)
        #expect(store.orderedNotes.map(\.id) == [n.id, a.id, b.id])
        try store.move([b.id], to: .after(n.id))
        #expect(store.orderedNotes.map(\.id) == [n.id, b.id, a.id])
    }

    @Test func aRestoredStickyWhoseRankWasReusedGetsARankOfItsOwn() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let x = try store.create(text: "X")
        let n = try store.create(text: "N")
        try store.markDone(n.id, at: Date())
        var fixture = n.details
        // The new sticky takes the front place, which is the place the deleted one had.
        let m = try store.create(text: "M")
        fixture.doneAt = store.notes[n.id]?.details.doneAt
        fixture.rank = m.details.rank
        try store.saveDetails(id: n.id, details: fixture)
        try store.restoreDone(n.id, avoiding: [], at: Date())
        #expect(ranksAreUnique(store))
        // Restore puts it at the front with a fresh rank.
        #expect(store.orderedNotes.map(\.id) == [n.id, m.id, x.id])
        try store.move([x.id], to: .after(n.id))
        #expect(store.orderedNotes.map(\.id) == [n.id, x.id, m.id])
        // What was written is what a fresh start reads.
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.orderedNotes.map(\.id) == [n.id, x.id, m.id])
    }

    @Test func aDuplicateDoesNotTakeAPinnedStickysRank() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try store.create(text: "X")
        let y = try store.create(text: "Y")
        // The first copy sits between Y and X; pinned, it keeps that rank on the other side of the line.
        let copy = try store.duplicate(y.id)
        try setPinned(true, copy.id, in: store)
        let second = try store.duplicate(y.id)
        #expect(ranksAreUnique(store))
        #expect(store.orderedNotes.filter { !$0.details.pinned }.map(\.id).prefix(2) == [y.id, second.id])
    }

    @Test func aMoveDoesNotTakeARankFromTheOtherSideOfThePinnedLine() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let x = try store.create(text: "X")
        let y = try store.create(text: "Y")
        let copy = try store.duplicate(y.id)
        try setPinned(true, copy.id, in: store)
        let z = try store.create(text: "Z")
        // Z goes between Y and X, where the pinned copy's rank lies.
        try store.move([z.id], to: .after(y.id))
        #expect(ranksAreUnique(store))
        #expect(store.orderedNotes.filter { !$0.details.pinned }.map(\.id) == [y.id, z.id, x.id])
    }

    @Test func aDropBetweenTwoStickiesThatAlreadyShareARankWorks() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let x = try store.create(text: "X")
        let a = try store.create(text: "A")
        let b = try store.create(text: "B")
        // A notes folder written before this rule existed can hold such a pair.
        var details = try #require(store.notes[b.id]?.details)
        details.rank = a.details.rank
        try store.saveDetails(id: b.id, details: details)
        let tied = Array(store.orderedNotes.prefix(2).map(\.id))
        #expect(Set(tied) == [a.id, b.id])

        try store.move([x.id], to: .after(tied[0]))
        #expect(store.orderedNotes.map(\.id) == [tied[0], x.id, tied[1]])
        #expect(ranksAreUnique(store))
    }

    @Test func aDropBeforeTheSecondOfATiedPairWorks() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let x = try store.create(text: "X")
        let a = try store.create(text: "A")
        let b = try store.create(text: "B")
        var details = try #require(store.notes[b.id]?.details)
        details.rank = a.details.rank
        try store.saveDetails(id: b.id, details: details)
        let tied = Array(store.orderedNotes.prefix(2).map(\.id))

        try store.move([x.id], to: .before(tied[1]))
        #expect(store.orderedNotes.map(\.id) == [tied[0], x.id, tied[1]])
        #expect(ranksAreUnique(store))
    }

    @Test func fiveHundredStickiesMadeOneAfterAnotherKeepShortRanks() throws {
        // Each new sticky goes to the front. Halving the gap each time would add a character every five
        // stickies; a step of one adds a character every sixty or so.
        var first: String?
        var longest = 0
        for _ in 0..<500 {
            let rank = try FractionalRank.between(nil, first)
            if let first { #expect(rank < first) }
            #expect(FractionalRank.isValid(rank))
            longest = max(longest, rank.count)
            first = rank
        }
        #expect(longest <= 10)
        // The same at the far end.
        var last: String?
        longest = 0
        for _ in 0..<500 {
            let rank = try FractionalRank.between(last, nil)
            if let last { #expect(rank > last) }
            #expect(FractionalRank.isValid(rank))
            longest = max(longest, rank.count)
            last = rank
        }
        #expect(longest <= 10)
    }
}
