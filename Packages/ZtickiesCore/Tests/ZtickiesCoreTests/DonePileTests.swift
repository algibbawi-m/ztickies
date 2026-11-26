import Foundation
import Testing
@testable import ZtickiesCore

@MainActor
struct DonePileTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func withStore(_ test: (NoteStore, NoteDrafts) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DonePile-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
        try test(store, drafts)
    }

    @Test func markingDoneOnlyChangesThatDetailsFileAndUndoKeepsTheRank() throws {
        try withStore { store, drafts in
            let note = try store.create(text: "Sample")
            let other = try store.create(text: "Another sample")
            let text = try Data(contentsOf: store.layout.rtf(note.id))
            let otherDetails = try Data(contentsOf: store.layout.details(other.id))
            let otherText = try Data(contentsOf: store.layout.rtf(other.id))
            var changed: [UUID] = []
            store.onChange = { changed.append($0) }
            try drafts.markDone(note.id, at: now)
            try drafts.markDone(note.id, at: now.addingTimeInterval(1))
            #expect(changed == [note.id])
            #expect(store.notes[note.id]?.details.doneAt == now)
            #expect(store.notes[note.id]?.details.rank == note.details.rank)
            #expect(try Data(contentsOf: store.layout.rtf(note.id)) == text)
            #expect(try Data(contentsOf: store.layout.details(other.id)) == otherDetails)
            #expect(try Data(contentsOf: store.layout.rtf(other.id)) == otherText)
            try drafts.undoDoneChange(note.id, to: note.details)
            #expect(store.notes[note.id]?.details.doneAt == nil)
            #expect(store.notes[note.id]?.details.rank == note.details.rank)
            #expect(store.orderedNotes.map(\.id) == [other.id, note.id])
        }
    }

    @Test func boardListsAndHashtagsExcludeDoneNotes() throws {
        try withStore { store, drafts in
            let board = try store.createBoard(name: "Samples")
            let active = try store.create(text: "Active #active", board: board.id)
            let done = try store.create(text: "Done #done", board: board.id)
            try drafts.markDone(done.id, at: now)

            #expect(store.orderedNotes.map(\.id) == [active.id])
            #expect(store.orderedNotes(on: board.id).map(\.id) == [active.id])
            #expect(drafts.orderedNotes.map(\.id) == [active.id])
            #expect(drafts.orderedNotes(on: board.id).map(\.id) == [active.id])
            #expect(drafts.orderedNotes(prioritizing: board.id).map(\.id) == [active.id])
            #expect(drafts.tags(on: board.id).map(\.key) == ["active"])
            #expect(drafts.tags(on: nil).map(\.key) == ["active"])
            #expect(Set(store.allLiveNotes.map(\.id)) == [active.id, done.id])
        }
    }

    @Test func pileOrdersEachBoardByCompletionDateAndAllByBoardOrder() throws {
        try withStore { store, drafts in
            let work = try store.createBoard(name: "Work")
            let older = try store.create(text: "Older", board: work.id)
            let newer = try store.create(text: "Newer", board: work.id)
            let main = try store.create(text: "Main sample")
            try drafts.markDone(older.id, at: now)
            try drafts.markDone(main.id, at: now.addingTimeInterval(10))
            try drafts.markDone(newer.id, at: now.addingTimeInterval(5))
            #expect(drafts.doneNotes(on: work.id).map(\.id) == [newer.id, older.id])
            #expect(store.doneNotes(on: nil).map(\.id) == [main.id, newer.id, older.id])
            try store.moveBoard(work.id, to: .before(NoteBoard.mainID))
            #expect(store.doneNotes(on: nil).map(\.id) == [newer.id, older.id, main.id])
        }
    }

    @Test func restoringLeadsItsPinGroupAndFallsBackToMainWhenItsBoardIsGone() throws {
        try withStore { store, drafts in
            let board = try store.createBoard(name: "Samples")
            let note = try store.create(text: "Done sample", board: board.id)
            let main = try store.create(text: "Main sample")
            try drafts.updateDetails(note.id) { $0.pinned = true }
            try drafts.updateDetails(main.id) { $0.pinned = true }
            try drafts.markDone(note.id, at: now)
            let before = try #require(drafts.note(note.id)?.details)
            try store.deleteBoard(board.id)

            #expect(store.doneNotes(on: NoteBoard.mainID).map(\.id) == [note.id])
            try drafts.restoreDone(note.id, at: now.addingTimeInterval(5))
            let restored = try #require(store.notes[note.id]?.details)
            #expect(restored.board == nil)
            #expect(restored.doneAt == nil)
            #expect(restored.pinned)
            #expect(restored.rank < main.details.rank)
            #expect(restored.rank != before.rank)
            #expect(store.orderedNotes(on: NoteBoard.mainID).map(\.id) == [note.id, main.id])

            try drafts.updateDetails(note.id) { $0.color = .mint }
            try drafts.undoDoneChange(note.id, to: before)
            let undone = try #require(store.notes[note.id]?.details)
            #expect(undone.doneAt == before.doneAt)
            #expect(undone.board == before.board)
            #expect(undone.rank == before.rank)
            #expect(undone.color == .mint)
        }
    }

    @Test(arguments: [DoneRetention.sevenDays, .thirtyDays, .ninetyDays])
    func expiryUsesCompletionTimeAcrossBoardsAndRemovesBothFiles(retention: DoneRetention) throws {
        try withStore { store, drafts in
            let days = try #require(retention.days)
            let cutoff = now.addingTimeInterval(-TimeInterval(days) * 86_400)
            let board = try store.createBoard(name: "Samples")
            let expired = try store.create(text: "Expired", at: cutoff.addingTimeInterval(-100), board: board.id)
            let recent = try store.create(text: "Recently done", at: cutoff.addingTimeInterval(-100))
            let restored = try store.create(text: "Active again", at: cutoff.addingTimeInterval(-100))
            try drafts.markDone(expired.id, at: cutoff)
            try drafts.markDone(recent.id, at: cutoff.addingTimeInterval(1))
            try drafts.markDone(restored.id, at: cutoff)
            try drafts.restoreDone(restored.id, at: cutoff.addingTimeInterval(1))
            // A fresh edit does not restart the clock. Keep the same cached draft an hourly flush would leave.
            let autosaver = Autosaver(store: store)
            let editorDrafts = NoteDrafts(store: store, autosaver: autosaver)
            let bytes = try RTFCodec.encode(NSAttributedString(string: "Edited completion"))
            try editorDrafts.update(id: expired.id, rtfData: bytes)
            try autosaver.flush()
            var changes: [UUID] = []
            store.onChange = { changes.append($0) }

            #expect(store.purgeExpiredDone(retention, now: now) == [expired.id])
            #expect(changes == [expired.id])
            #expect(drafts.note(expired.id) == nil)
            #expect(editorDrafts.note(expired.id) == nil)
            #expect(!FileManager.default.fileExists(atPath: store.layout.rtf(expired.id).path))
            #expect(!FileManager.default.fileExists(atPath: store.layout.details(expired.id).path))
            #expect(store.purgeExpiredDone(retention, now: now).isEmpty)
            try store.load()
            #expect(Set(store.notes.keys) == [recent.id, restored.id])
        }
    }

    @Test func neverKeepsCompletedNotes() throws {
        try withStore { store, drafts in
            let note = try store.create(text: "Keep forever")
            try drafts.markDone(note.id, at: .distantPast)
            #expect(store.purgeExpiredDone(.never, now: now).isEmpty)
            #expect(store.doneNotes(on: nil).map(\.id) == [note.id])
        }
    }

    @Test func anOpenOverdueStickyCanBeLeftForTheNextPass() throws {
        try withStore { store, drafts in
            let opened = try store.create(text: "Still in Focus")
            let other = try store.create(text: "Ready to expire")
            let completed = now.addingTimeInterval(-10 * 86_400 - 0.123_456)
            try drafts.markDone(opened.id, at: completed)
            try drafts.markDone(other.id, at: completed)

            #expect(store.purgeExpiredDone(.sevenDays, now: now, excluding: opened.id) == [other.id])
            #expect(store.doneNotes(on: nil).map(\.id) == [opened.id])
            #expect(store.purgeExpiredDone(.sevenDays, now: now) == [opened.id])
        }
    }

    @Test func expirySkipsAnUnreadableOrChangedRecordAndContinues() throws {
        try withStore { store, drafts in
            let expired = try store.create(text: "Expired")
            let changed = try store.create(text: "Changed on disk")
            let unreadable = try store.create(text: "Unreadable details")
            let editedText = try store.create(text: "Old text")
            for id in [expired.id, changed.id, unreadable.id, editedText.id] { try drafts.markDone(id, at: now) }
            try changed.details.encodedData().write(to: store.layout.details(changed.id), options: .atomic)
            try Data("damaged".utf8).write(to: store.layout.details(unreadable.id), options: .atomic)
            let replacement = try RTFCodec.encode(NSAttributedString(string: "New text from Finder"))
            try replacement.write(to: store.layout.rtf(editedText.id), options: .atomic)

            #expect(store.purgeExpiredDone(.sevenDays, now: now.addingTimeInterval(7 * 86_400)) == [expired.id])
            try store.load()
            #expect(Set(store.notes.keys) == [changed.id, unreadable.id, editedText.id])
            #expect(store.orderedNotes.count == 2)
            #expect(store.notes[editedText.id]?.plainText == "New text from Finder")
        }
    }

    @Test func expiryNeverFollowsAReplacedNotesDirectory() throws {
        try withStore { store, drafts in
            let note = try store.create(text: "A sticky in a relocated folder")
            try drafts.markDone(note.id, at: now)
            let moved = store.layout.root.appendingPathComponent("Moved", isDirectory: true)
            try FileManager.default.moveItem(at: store.layout.notes, to: moved)
            try FileManager.default.createSymbolicLink(at: store.layout.notes, withDestinationURL: moved)

            #expect(store.purgeExpiredDone(.sevenDays, now: now.addingTimeInterval(7 * 86_400)).isEmpty)
            #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent(store.layout.rtf(note.id).lastPathComponent).path))
        }
    }

    @Test func optionalDoneMetadataAndUnknownFieldsRoundTrip() throws {
        let id = UUID()
        var details = NoteDetails(id: id, created: now, rank: try FractionalRank.between(nil, nil))
        details.unknownFields["future"] = .number("18446744073709551615")
        let original = try details.encodedData()
        #expect(!String(decoding: original, as: UTF8.self).contains("\"doneAt\""))
        #expect(try NoteDetails.decode(original).doneAt == nil)
        details.doneAt = now
        #expect(try NoteDetails.decode(details.encodedData()) == details)
    }

    @Test func exportUsesOneDoneFolderPerBoardAndBackupsKeepTheRecord() throws {
        try withStore { store, drafts in
            let board = try store.createBoard(name: "Samples")
            let active = try store.create(text: "Active sample", board: board.id)
            let done = try store.create(text: "Done sample", board: board.id)
            let orphaned = try store.create(text: "Orphaned sample", board: board.id)
            let gone = try store.createBoard(name: "Gone")
            try drafts.moveToBoard(orphaned.id, board: gone.id)
            try store.deleteBoard(gone.id)
            try drafts.markDone(done.id, at: now)
            try drafts.markDone(orphaned.id, at: now)
            let target = try NoteExporter.exportAll(store.allLiveNotes, boards: store.orderedBoards,
                                                    into: store.layout.root, now: now)
            for path in ["Samples/\(active.plainText).md", "Samples/Done/\(done.plainText).md",
                         "Main/Done/\(orphaned.plainText).md"] {
                #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent(path).path))
            }
            #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent("Samples/\(done.plainText).md").path))
            #expect(try BackupManager(layout: store.layout).backUp(now: now))
            let saved = store.layout.backups.appendingPathComponent(DayStamp.string(for: now))
                .appendingPathComponent(store.layout.details(done.id).lastPathComponent)
            #expect(try Data(contentsOf: saved) == Data(contentsOf: store.layout.details(done.id)))
        }
    }

    @Test func storeCallbackReadsDoneStatusEvenWithPendingText() throws {
        try withStore { store, drafts in
            let note = try store.create(text: "Sample")
            let edited = try RTFCodec.encode(NSAttributedString(string: "Waiting text"))
            try drafts.update(id: note.id, rtfData: edited)
            var seen: [Date?] = []
            store.onChange = { [weak drafts] id in
                if id == note.id { seen.append(drafts?.note(id)?.details.doneAt) }
            }
            try drafts.markDone(note.id, at: now)
            #expect(seen == [nil, now])
            #expect(store.notes[note.id]?.plainText == "Waiting text")
            try drafts.undoDoneChange(note.id, to: note.details)
            #expect(seen == [nil, now, nil])
            #expect(store.notes[note.id]?.plainText == "Waiting text")
        }
    }
}

extension DonePileTests {
    @Test func deleteNowRequiresDoneAndRemovesOnlyThatSticky() throws {
        try withStore { store, drafts in
            let active = try store.create(text: "Still active")
            let done = try store.create(text: "Delete now")
            let other = try store.create(text: "Keep in Done")
            try drafts.markDone(done.id, at: now)
            try drafts.markDone(other.id, at: now)
            #expect(throws: NoteStoreError.self) { try drafts.deleteDone(active.id) }
            try drafts.deleteDone(done.id)
            #expect(!FileManager.default.fileExists(atPath: store.layout.rtf(done.id).path))
            #expect(!FileManager.default.fileExists(atPath: store.layout.details(done.id).path))
            #expect(!FileManager.default.fileExists(atPath: store.layout.trash.path))
            try store.load()
            #expect(store.orderedNotes.map(\.id) == [active.id])
            #expect(store.doneNotes(on: nil).map(\.id) == [other.id])
        }
    }

    @Test func failedMigrationBackupLeavesBothOriginalFilesForRetry() throws {
        try withStore { store, _ in
            let note = try store.create(text: "Recoverable")
            let layout = store.layout
            try FileManager.default.createDirectory(at: layout.trash, withIntermediateDirectories: true)
            var details = note.details
            details.deletedAt = now
            let oldRecord = layout.details(note.id, inTrash: true)
            let oldText = layout.rtf(note.id, inTrash: true)
            try details.encodedData().write(to: layout.details(note.id), options: .atomic)
            try FileManager.default.moveItem(at: layout.details(note.id), to: oldRecord)
            try FileManager.default.moveItem(at: layout.rtf(note.id), to: oldText)
            try Data("backup blocked".utf8).write(to: layout.backups)

            try store.load()
            #expect(store.issues.map(\.id) == [note.id])
            #expect(try Data(contentsOf: oldRecord) == details.encodedData())
            #expect(try Data(contentsOf: oldText) == note.rtfData)

            try FileManager.default.removeItem(at: layout.backups)
            try store.load()
            #expect(store.issues.isEmpty)
            #expect(store.notes[note.id]?.details.doneAt == now)
        }
    }

    @Test func anOverdueMigrationGetsOneClearingPassToRestoreAndUsesMainForAMissingBoard() throws {
        try withStore { store, _ in
            let board = try store.createBoard(name: "Gone")
            let legacy = try store.create(text: "Migrated sticky", board: board.id)
            let other = try store.create(text: "Ordinary Done sticky")
            var details = legacy.details
            details.deletedAt = now
            try details.encodedData().write(to: store.layout.details(legacy.id), options: .atomic)
            try store.markDone(other.id, at: now)
            try store.deleteBoard(board.id)

            try store.load()
            #expect(store.doneNotes(on: NoteBoard.mainID).contains { $0.id == legacy.id })
            let eightDaysLater = now.addingTimeInterval(8 * 86_400)
            #expect(store.purgeExpiredDone(.sevenDays, now: eightDaysLater) == [other.id])
            #expect(store.notes[legacy.id]?.details.doneAt == now)
            #expect(store.purgeExpiredDone(.sevenDays, now: eightDaysLater) == [legacy.id])
        }
    }

    @Test(arguments: [0, 1, 2, 3])
    func migratesLegacyTrashFromEveryInterruptedMove(halves: Int) throws {
        try withStore { store, drafts in
            let board = try store.createBoard(name: "Migrated")
            let note = try store.create(text: "Original words", board: board.id)
            try drafts.markDone(note.id, at: now.addingTimeInterval(-100))
            let oldText = store.layout.rtf(note.id, inTrash: true)
            let oldRecord = store.layout.details(note.id, inTrash: true)
            try FileManager.default.createDirectory(at: store.layout.trash, withIntermediateDirectories: true)
            var legacy = try #require(store.notes[note.id]?.details)
            legacy.deletedAt = now
            let original = try legacy.encodedData()
            try original.write(to: halves & 2 == 0 ? oldRecord : store.layout.details(note.id), options: .atomic)
            if halves & 2 == 0 { try FileManager.default.removeItem(at: store.layout.details(note.id)) }
            if halves & 1 == 0 { try FileManager.default.moveItem(at: store.layout.rtf(note.id), to: oldText) }

            try store.load()
            #expect(store.issues.isEmpty)
            #expect(store.orderedNotes.isEmpty)
            #expect(store.doneNotes(on: board.id).map(\.id) == [note.id])
            #expect(store.notes[note.id]?.details.doneAt == now)
            #expect(store.notes[note.id]?.details.deletedAt == nil)
            #expect(store.notes[note.id]?.rtfData == note.rtfData)
            let backup = store.layout.backups.appendingPathComponent("Before Done migration")
            #expect(try Data(contentsOf: backup.appendingPathComponent(oldRecord.lastPathComponent)) == original)
            #expect(try Data(contentsOf: backup.appendingPathComponent(oldText.lastPathComponent)) == note.rtfData)
            #expect(!FileManager.default.fileExists(atPath: oldText.path))
            #expect(!FileManager.default.fileExists(atPath: oldRecord.path))

            try store.load()
            #expect(store.doneNotes(on: board.id).map(\.id) == [note.id])
            try drafts.restoreDone(note.id)
            #expect(store.orderedNotes(on: board.id).map(\.id) == [note.id])
        }
    }
}
