import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

/// M7b: the rules of drag to rearrange (SPATIAL.md 4), and the store's move.
@MainActor
struct RearrangeTests {
    // MARK: The order while carrying

    @Test func theOthersCloseUpAndMakeRoom() {
        #expect(Rearrange.order(count: 6, moving: [2], gap: 5) == [0, 1, 3, 4, 5, 2])
        #expect(Rearrange.order(count: 6, moving: [2], gap: 2) == [0, 1, 2, 3, 4, 5])
        #expect(Rearrange.order(count: 6, moving: [4], gap: 1) == [0, 4, 1, 2, 3, 5])
        #expect(Rearrange.order(count: 6, moving: [0], gap: 0) == [0, 1, 2, 3, 4, 5])
        // Each card's place is the inverse of the order.
        #expect(Rearrange.places(count: 6, moving: [2], gap: 5) == [0, 1, 5, 2, 3, 4])
        #expect(Rearrange.places(count: 6, moving: [4], gap: 1) == [0, 2, 3, 4, 1, 5])
        // A group keeps its own order and moves as one.
        #expect(Rearrange.order(count: 6, moving: [1, 2], gap: 3) == [0, 3, 4, 1, 2, 5])
    }

    @Test func thePinnedLineIsAWall() {
        let pinned = [true, true, false, false, false, false]
        #expect(Rearrange.range(pinned: pinned, moving: [3]) == 2...5)
        #expect(Rearrange.range(pinned: pinned, moving: [0]) == 0...1)
        #expect(Rearrange.range(pinned: pinned, moving: [2, 3]) == 2...4)
        #expect(Rearrange.range(pinned: [false], moving: [0]) == 0...0)
    }

    // MARK: The lean from the drop

    private func lean(dx: CGFloat = 0, dy: CGFloat = 0, swing: Double = 0, grab: Double = 0, before: Double = 1) -> NoteLean {
        let slot = CGRect(x: 100, y: 100, width: 200, height: 200)
        return Rearrange.lean(carried: CGPoint(x: slot.midX + dx, y: slot.midY + dy), slot: slot, swing: swing,
                              grab: grab, previousTilt: before, swingShare: 0.5, grabTilt: 1.5)
    }

    @Test func aDropALittleLowAndLeftSitsALittleLowAndLeft() {
        let near = lean(dx: -4, dy: 4)
        #expect(abs(near.offsetX + 0.02) < 1e-9)
        #expect(abs(near.offsetY - 0.02) < 1e-9)
        // The first and last allowed offset: 3.5 % of the side, 7 pt at this size.
        #expect(lean(dx: -7, dy: 7).offsetX == -PaperTilt.maximumOffset)
        #expect(lean(dx: -7, dy: 7).offsetY == PaperTilt.maximumOffset)
        #expect(lean(dx: -90, dy: 400).offsetX == -PaperTilt.maximumOffset)
        #expect(lean(dx: -90, dy: 400).offsetY == PaperTilt.maximumOffset)
    }

    @Test func theTiltIsHalfTheSwingPlusTheGrabWithinTheLimits() {
        #expect(lean(swing: 4).tiltDegrees == 2)
        #expect(lean(swing: -3, grab: 0).tiltDegrees == -1.5)
        // Held by the right edge it hangs anticlockwise by up to 1.5 degrees.
        #expect(lean(swing: 0, grab: 1).tiltDegrees == -1.5)
        #expect(lean(swing: 6, grab: -1).tiltDegrees == PaperTilt.maximumDegrees)
        #expect(lean(swing: -6, grab: 1).tiltDegrees == -PaperTilt.maximumDegrees)
        // Every card tilts (owner, Nov 11): a gentle drop never lands flatter than 0.4 degrees.
        #expect(lean(swing: 0.2).tiltDegrees == PaperTilt.minimumDegrees)
        #expect(lean(swing: 0.8).tiltDegrees == 0.4)
        #expect(lean(swing: 0, before: -1.2).tiltDegrees == -PaperTilt.minimumDegrees)
        #expect(lean(swing: -0.1, before: 2).tiltDegrees == -PaperTilt.minimumDegrees)
    }

    // MARK: The store's move

    private func makeStore() throws -> (NoteStore, NoteDrafts, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        return (store, NoteDrafts(store: store, autosaver: Autosaver(store: store)), root)
    }

    /// Six stickies in the order A B C D E F.
    private func six(_ store: NoteStore) throws -> [UUID] {
        try ["F", "E", "D", "C", "B", "A"].map { try store.create(text: $0).id }.reversed()
    }

    private func names(_ store: NoteStore) -> String { store.orderedNotes.map(\.plainText).joined() }

    @Test func aMoveRewritesOnlyTheMovedStickysFile() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        #expect(names(store) == "ABCDEF")
        let before = try ids.map { try Data(contentsOf: store.layout.details($0)) }
        let text = try ids.map { try Data(contentsOf: store.layout.rtf($0)) }
        // B three places along: after E.
        try store.move([ids[1]], to: .after(ids[4]))
        #expect(names(store) == "ACDEBF")
        for index in ids.indices {
            let now = try Data(contentsOf: store.layout.details(ids[index]))
            #expect((now == before[index]) == (index != 1))
            #expect(try Data(contentsOf: store.layout.rtf(ids[index])) == text[index])
        }
        // It stays there after quitting.
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(names(fresh) == "ACDEBF")
        #expect(fresh.issues.isEmpty)
    }

    @Test func aMoveCanGoToEitherEnd() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        try store.move([ids[3]], to: .before(ids[0]))
        #expect(names(store) == "DABCEF")
        try store.move([ids[0]], to: .after(ids[5]))
        #expect(names(store) == "DBCEFA")
        try store.move([ids[5]], to: .before(ids[1]))
        #expect(names(store) == "DFBCEA")
        // A group keeps its own order.
        try store.move([ids[3], ids[5]], to: .after(ids[0]))
        #expect(names(store) == "BCEADF")
    }

    @Test func aMoveNeverCrossesThePinnedLine() throws {
        let (store, drafts, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        try drafts.updateDetails(ids[4]) { $0.pinned = true }
        try drafts.updateDetails(ids[5]) { $0.pinned = true }
        #expect(names(store) == "EFABCD")
        let before = try ids.map { try Data(contentsOf: store.layout.details($0)) }
        #expect(throws: NoteStoreError.self) { try store.move([ids[0]], to: .after(ids[4])) }
        #expect(throws: NoteStoreError.self) { try store.move([ids[5]], to: .before(ids[2])) }
        #expect(throws: NoteStoreError.self) { try store.move([ids[0]], to: .after(ids[0])) }
        #expect(throws: NoteStoreError.self) { try store.move([ids[0]], to: .after(UUID())) }
        #expect(try ids.map { try Data(contentsOf: store.layout.details($0)) } == before)
        // Within each side it works, and nothing becomes pinned or unpinned.
        try store.move([ids[5]], to: .before(ids[4]))
        try store.move([ids[0]], to: .after(ids[3]))
        #expect(names(store) == "FEBCDA")
        #expect(store.orderedNotes.map(\.details.pinned) == [true, true, false, false, false, false])
    }

    @Test func aDropStoresItsLeanAndKeepsUnknownFields() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        var details = store.notes[ids[2]]!.details
        details.lean.unknownFields["future"] = .string("kept")
        details.unknownFields["string"] = .string("red")
        try store.saveDetails(id: ids[2], details: details)
        let rank = details.rank
        let lean = NoteLean(offsetX: -0.02, offsetY: 0.03, tiltDegrees: -1.25)
        // Dropped back in its own place: only the lean changes.
        try store.move([ids[2]], to: nil, leans: [ids[2]: lean])
        #expect(store.notes[ids[2]]?.details.rank == rank)
        try store.move([ids[2]], to: .after(ids[3]), leans: [ids[2]: lean])
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(names(fresh) == "ABDCEF")
        let saved = fresh.notes[ids[2]]!.details
        #expect(saved.lean.offsetX == -0.02)
        #expect(saved.lean.offsetY == 0.03)
        #expect(saved.lean.tiltDegrees == -1.25)
        #expect(saved.lean.unknownFields["future"] == .string("kept"))
        #expect(saved.unknownFields["string"] == .string("red"))
    }

    @Test func aSwapRewritesTheTwoStickiesFilesOnly() throws {
        let (store, drafts, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        let before = try ids.map { try Data(contentsOf: store.layout.details($0)) }
        let wasB = store.notes[ids[1]]!.details, wasE = store.notes[ids[4]]!.details
        let lean = NoteLean(offsetX: 0.02, offsetY: -0.01, tiltDegrees: 1.5)
        try drafts.swap(ids[1], ids[4], leans: [ids[1]: lean])
        #expect(names(store) == "AECDBF")
        for index in ids.indices {
            let now = try Data(contentsOf: store.layout.details(ids[index]))
            #expect((now == before[index]) == (index != 1 && index != 4))
        }
        // The carried one takes its drop's lean; the other keeps its own lean in its new place.
        #expect(store.notes[ids[1]]?.details.lean == lean)
        #expect(store.notes[ids[4]]?.details.lean == wasE.lean)
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(names(fresh) == "AECDBF")
        // Undo: both go back.
        try drafts.updateDetails(ids[1]) { $0.rank = wasB.rank; $0.lean = wasB.lean }
        try drafts.updateDetails(ids[4]) { $0.rank = wasE.rank; $0.lean = wasE.lean }
        #expect(names(store) == "ABCDEF")
        // The first and the last can trade too.
        try store.swap(ids[0], ids[5])
        #expect(names(store) == "FBCDEA")
    }

    @Test func aSwapNeverCrossesThePinnedLine() throws {
        let (store, drafts, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        try drafts.updateDetails(ids[5]) { $0.pinned = true }
        let before = try ids.map { try Data(contentsOf: store.layout.details($0)) }
        #expect(throws: NoteStoreError.self) { try store.swap(ids[0], ids[5]) }
        #expect(throws: NoteStoreError.self) { try store.swap(ids[0], ids[0]) }
        #expect(throws: NoteStoreError.self) { try store.swap(ids[0], UUID()) }
        #expect(try ids.map { try Data(contentsOf: store.layout.details($0)) } == before)
    }

    @Test func manyMovesKeepAValidOrder() throws {
        let (store, _, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var order = try six(store)
        // The same two stickies swap around one neighbour again and again: the narrowest gap there is.
        for step in 0..<120 {
            let moving = order.remove(at: step % 2 == 0 ? 1 : 2)
            let at = step % 2 == 0 ? 2 : 1
            order.insert(moving, at: at)
            try store.move([moving], to: at > 0 ? .after(order[at - 1]) : .before(order[at + 1]))
            #expect(store.orderedNotes.map(\.id) == order)
        }
        #expect(store.notes.values.allSatisfy { FractionalRank.isValid($0.details.rank) })
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.orderedNotes.map(\.id) == order)
    }

    @Test func aMoveKeepsAWaitingEditAndCanBePutBack() throws {
        let (store, drafts, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = try six(store)
        let was = store.notes[ids[0]]!.details
        try drafts.update(id: ids[0], rtfData: RTFCodec.encode(NSAttributedString(string: "A, edited")))
        try drafts.move([ids[0]], to: .after(ids[2]), leans: [ids[0]: NoteLean(offsetX: 0.01, offsetY: 0, tiltDegrees: 2)])
        #expect(drafts.orderedNotes.map(\.plainText) == ["B", "C", "A, edited", "D", "E", "F"])
        // Undo: the old rank and lean go back; the text is not touched.
        try drafts.updateDetails(ids[0]) { $0.rank = was.rank; $0.lean = was.lean }
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.orderedNotes.map(\.plainText) == ["A, edited", "B", "C", "D", "E", "F"])
        #expect(fresh.notes[ids[0]]?.details.lean == was.lean)
    }
}
