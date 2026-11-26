import Foundation
import Testing
@testable import ZtickiesCore

@MainActor
struct BoardsTests {
    private func withStore(_ test: (NoteStore) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Boards-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try test(NoteStore(layout: FileLayout(applicationSupport: root, development: true)))
    }

    @Test func mainIsRecoveredAndOlderNotesAreNeverRewritten() throws {
        try withStore { store in
            let note = try store.create(text: "Main sample")
            let detailsURL = store.layout.details(note.id)
            let original = try Data(contentsOf: detailsURL)
            #expect(note.details.board == nil)
            #expect(store.orderedBoards.map(\.id) == [NoteBoard.mainID])
            let main = store.layout.board(NoteBoard.mainID)
            for corrupted in [false, true] {
                try FileManager.default.removeItem(at: main)
                if corrupted { try Data("broken".utf8).write(to: main) }
                try store.load()
                #expect(store.orderedBoards.first?.name == "Main")
                #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [note.id])
                #expect(try Data(contentsOf: detailsURL) == original)
                #expect(FileManager.default.fileExists(atPath: main.path))
            }
        }
    }

    @Test func deletedBoardMovesItsNotesToMainAndUndoRestoresThemWithoutARewrite() throws {
        try withStore { store in
            let board = try store.createBoard(name: "Samples")
            let item = try store.create(text: "A note", board: board.id)
            let original = try Data(contentsOf: store.layout.details(item.id))
            let now = Date(timeIntervalSince1970: 1_000_000)
            try store.deleteBoard(board.id, at: now)
            #expect(store.orderedBoards.map(\.id) == [NoteBoard.mainID])
            #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [item.id])
            #expect(try Data(contentsOf: store.layout.details(item.id)) == original)
            #expect(try NoteBoard.decode(Data(contentsOf: store.layout.board(board.id)), id: board.id).deletedAt == now)
            try store.load()
            #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [item.id])
            try store.restoreBoard(board.id)
            #expect(store.orderedNotes(on: NoteBoard.mainID).isEmpty)
            #expect(store.orderedNotes(on: board.id).map(\.id) == [item.id])
            #expect(try Data(contentsOf: store.layout.details(item.id)) == original)
        }
    }

    @Test func aMissingBoardDoesNotEraseTheNoteMembershipOrOtherDetails() throws {
        try withStore { store in
            let note = try store.create(text: "A note", color: .mint)
            var details = note.details
            details.board = UUID()
            try store.saveDetails(id: note.id, details: details)
            let url = store.layout.details(note.id)
            let original = try Data(contentsOf: url)
            try store.load()
            let found = try #require(store.orderedNotes(on: NoteBoard.mainID).first)
            #expect(found.details.board == details.board)
            #expect(found.details.color == .mint)
            #expect(found.details.rank == details.rank)
            #expect(try Data(contentsOf: url) == original)
        }
    }

    @Test func anUnsafeBoardPathStillLetsExistingNotesOpenOnMain() throws {
        try withStore { store in
            let note = try store.create(text: "Existing words")
            let files = FileManager.default
            let mainRecord = store.layout.board(NoteBoard.mainID)
            try files.removeItem(at: mainRecord)
            try files.createDirectory(at: mainRecord, withIntermediateDirectories: false)
            try store.load()
            #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [note.id])
            #expect(throws: NoteStoreError.self) { try store.updateBoard(NoteBoard.mainID) { $0.name = "Changed" } }

            try files.removeItem(at: store.layout.boards)
            let outside = store.layout.root.appendingPathComponent("Outside")
            try files.createDirectory(at: outside, withIntermediateDirectories: false)
            try files.createSymbolicLink(at: store.layout.boards, withDestinationURL: outside)
            let reopened = try NoteStore(layout: store.layout)
            try reopened.load()
            #expect(reopened.orderedNotes(on: NoteBoard.mainID).map(\.id) == [note.id])
            #expect(throws: NoteStoreError.self) { try reopened.createBoard(name: "Other board") }
            #expect(try files.contentsOfDirectory(atPath: outside.path).isEmpty)
        }
    }

    @Test func moveOnlyWritesThatNoteAndUndoRestoresItsBoardAndRank() throws {
        try withStore { store in
            let board = try store.createBoard(name: "Samples")
            let item = try store.create(text: "A note")
            let neighbour = try store.create(text: "Another note", board: board.id)
            let originalText = try Data(contentsOf: store.layout.rtf(item.id))
            let neighbourRecord = try Data(contentsOf: store.layout.details(neighbour.id))
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            try drafts.moveToBoard(item.id, board: board.id)
            #expect(store.orderedNotes(on: board.id).map(\.id) == [item.id, neighbour.id])
            #expect(try Data(contentsOf: store.layout.rtf(item.id)) == originalText)
            #expect(try Data(contentsOf: store.layout.details(neighbour.id)) == neighbourRecord)
            try drafts.restoreBoardMove(item.id, board: item.details.board, rank: item.details.rank)
            #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [item.id])
            #expect(store.notes[item.id]?.details.rank == item.details.rank)
        }
    }

    @Test func undoChoosesAnotherRankWhenTheOldRankWasReused() throws {
        try withStore { store in
            let board = try store.createBoard(name: "Samples")
            let note = try store.create(text: "First note")
            try store.moveToBoard(note.id, board: board.id)
            let new = try store.create(text: "New note")
            #expect(new.details.rank == note.details.rank)
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            try drafts.restoreBoardMove(note.id, board: note.details.board, rank: note.details.rank)
            #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [new.id, note.id])
            #expect(store.notes[note.id]?.details.rank != new.details.rank)
        }
    }

    @Test func orderingAndPlacementAreScopedToEachBoard() throws {
        try withStore { store in
            let board = try store.createBoard(name: "Samples")
            let a = try store.create(text: "A")
            let b = try store.create(text: "B", board: board.id)
            let c = try store.create(text: "C", board: board.id)
            var pin = b.details
            pin.pinned = true
            try store.saveDetails(id: b.id, details: pin)
            #expect(store.orderedNotes.map(\.id) == [a.id, b.id, c.id])
            #expect(throws: NoteStoreError.self) { try store.move([c.id], to: .before(a.id)) }
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            let draft = try drafts.newNote(color: .mint, placement: .after(a.id), board: board.id)
            #expect(drafts.orderedNotes(on: board.id).map(\.id) == [b.id, draft.id, c.id])
            let copy = try drafts.duplicate(c.id)
            #expect(drafts.orderedNotes(on: board.id).map(\.id) == [b.id, draft.id, c.id, copy.id])
            try store.moveBoard(board.id, to: .before(NoteBoard.mainID))
            #expect(store.orderedNotes.first?.id == b.id)
        }
    }

    @Test func searchPrioritizesTheOpenBoardAndHashtagsStayScoped() throws {
        try withStore { store in
            let work = try store.createBoard(name: "Work")
            let home = try store.createBoard(name: "Home")
            let first = try store.create(text: "Café #main")
            let second = try store.create(text: "Café #work", board: work.id)
            let third = try store.create(text: "Café #home", board: home.id)
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            let ordered = drafts.orderedNotes(prioritizing: work.id)
            var search = SearchIndex()
            search.sync(ordered.map { ($0.id, $0.plainText) })
            let matches = try #require(search.matches("cafe"))
            #expect(ordered.filter { matches.contains($0.id) }.map(\.id) == [second.id, first.id, third.id])
            #expect(drafts.tags(on: work.id).map(\.key) == ["work"])
            #expect(drafts.tags(on: nil).map(\.key) == ["home", "main", "work"])
        }
    }

    @Test func searchAddsCompletedMatchesLastInNewestFirstOrder() throws {
        try withStore { store in
            let work = try store.createBoard(name: "Work")
            let home = try store.createBoard(name: "Home")
            let main = try store.create(text: "Main café")
            let open = try store.create(text: "Work café", board: work.id)
            let another = try store.create(text: "Home café", board: home.id)
            let older = try store.create(text: "Older café", board: work.id)
            let newer = try store.create(text: "Newer café")
            let deleted = try store.create(text: "Deleted café")
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            let date = Date(timeIntervalSince1970: 1_000_000)
            try drafts.markDone(older.id, at: date)
            try drafts.markDone(newer.id, at: date.addingTimeInterval(10))
            try drafts.markDone(deleted.id)
            try drafts.deleteDone(deleted.id)

            @MainActor func matches(on board: UUID?) throws -> [UUID] {
                let notes = drafts.searchNotes(prioritizing: board)
                var index = SearchIndex()
                index.sync(notes.map { ($0.id, $0.plainText) })
                let matches = try #require(index.matches("CAFE"))
                return notes.map(\.id).filter { matches.contains($0) }
            }

            #expect(try matches(on: work.id) == [open.id, main.id, another.id, newer.id, older.id])
            #expect(try matches(on: nil) == [main.id, open.id, another.id, newer.id, older.id])
        }
    }

    @Test func boardRecordsRoundTripUnknownFieldsAndHaveOneFilePerBoard() throws {
        try withStore { store in
            let board = try store.createBoard(name: " Samples ")
            let address = store.layout.board(board.id)
            try store.updateBoard(board.id) {
                $0.name = "Renamed"
                $0.color = .lilac
                $0.unknownFields["future"] = .number("18446744073709551615")
            }
            let decoded = try NoteBoard.decode(Data(contentsOf: address), id: board.id)
            #expect(decoded.name == "Renamed")
            #expect(decoded.color == .lilac)
            #expect(decoded.unknownFields["future"] == .number("18446744073709551615"))
            try store.load()
            #expect(store.orderedBoards.last == decoded)
            #expect(throws: NoteStoreError.self) { try store.deleteBoard(NoteBoard.mainID) }
        }
    }

    @Test func backupsAndExportsIncludePerBoardRecordsAndFolders() throws {
        try withStore { store in
            let board = try store.createBoard(name: "Samples")
            let note = try store.create(text: "Sample", board: board.id)
            let main = try store.create(text: "Home sample")
            let date = Date(timeIntervalSince1970: 1_000_000)
            #expect(try BackupManager(layout: store.layout).backUp(now: date))
            let backup = store.layout.backups.appendingPathComponent(DayStamp.string(for: date))
            let archived = backup.appendingPathComponent("Boards").appendingPathComponent(store.layout.board(board.id).lastPathComponent)
            #expect(try Data(contentsOf: archived) == Data(contentsOf: store.layout.board(board.id)))
            #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent(store.layout.rtf(note.id).lastPathComponent).path))
            let exported = try NoteExporter.exportAll(store.orderedNotes, boards: store.orderedBoards,
                                                      into: store.layout.root, now: date)
            #expect(FileManager.default.fileExists(atPath: exported.appendingPathComponent("Samples/\(note.plainText).md").path))
            #expect(FileManager.default.fileExists(atPath: exported.appendingPathComponent("Main/\(main.plainText).md").path))
        }
    }

    @Test func boardOnlyBackupsKeepTheMostRecentNoteBackup() throws {
        try withStore { store in
            let board = try store.createBoard(name: "Samples")
            let note = try store.create(text: "Saved words", board: board.id)
            let backups = BackupManager(layout: store.layout)
            let first = Date(timeIntervalSince1970: 1_000_000)
            #expect(try backups.backUp(now: first))
            try store.markDone(note.id, at: first)
            try store.deleteDone(note.id)
            try store.updateBoard(board.id) { $0.name = "Renamed" }
            #expect(try backups.backUp(now: first, force: true))
            let firstCopy = store.layout.backups.appendingPathComponent(DayStamp.string(for: first))
            let savedText = firstCopy.appendingPathComponent(store.layout.rtf(note.id).lastPathComponent)
            #expect(try Data(contentsOf: savedText) == note.rtfData)

            for offset in 1...9 {
                #expect(try backups.backUp(now: first.addingTimeInterval(Double(offset) * 86_400)))
            }
            let latest = try #require(backups.status().latest)
            let record = store.layout.backups.appendingPathComponent(latest).appendingPathComponent("Boards")
                .appendingPathComponent(store.layout.board(board.id).lastPathComponent)
            #expect(try NoteBoard.decode(Data(contentsOf: record), id: board.id).name == "Renamed")
            #expect(try Data(contentsOf: savedText) == note.rtfData)
            #expect(backups.status().count == BackupManager.kept)
        }
    }
}
