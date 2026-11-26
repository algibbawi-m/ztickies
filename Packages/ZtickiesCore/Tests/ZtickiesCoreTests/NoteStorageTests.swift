import Foundation
import Testing
@testable import ZtickiesCore

@MainActor
struct NoteStorageTests {
    private func withStore(_ body: (NoteStore, FileLayout) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = FileLayout(applicationSupport: root, development: true)
        try body(NoteStore(layout: layout), layout)
    }

    @Test func developmentAndReleaseAreSeparate() {
        let root = URL(fileURLWithPath: "/tmp/synthetic-support")
        #expect(FileLayout(applicationSupport: root, development: false).root.lastPathComponent == "Ztickies")
    }

    /// The Debug build opens its own folder, never the Release one. scripts/migration-plist.sh checks that
    /// project.yml's DATA_FOLDER names one of these two folders, so the move lands where the app looks.
    @Test func developmentFolderIsZtickiesDevAndDiffersFromRelease() {
        let root = URL(fileURLWithPath: "/tmp/synthetic-support")
        let development = FileLayout(applicationSupport: root, development: true).root.lastPathComponent
        let release = FileLayout(applicationSupport: root, development: false).root.lastPathComponent
        #expect(development == "Ztickies-Dev")
        #expect(development != release)
    }

    @Test func myOrderKeepsPinnedFirstThenRanksWithStableTies() throws {
        try withStore { store, layout in
            let text = try RTFCodec.encode(NSAttributedString(string: "Ordered sample"))
            let ids = (1...4).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", $0))! }
            for index in ids.indices {
                var details = NoteDetails(id: ids[index], created: Date(), rank: ["z", "A", "V", "V"][index])
                details.pinned = index == 0
                try store.save(Note(id: ids[index], rtfData: text, details: details))
            }
            #expect(store.orderedNotes.map(\.id) == ids)
            let reopened = try NoteStore(layout: layout)
            try reopened.load()
            #expect(reopened.orderedNotes.map(\.id) == ids)
        }
    }

    @Test func createsAndSavesOneSelfContainedRecord() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Sample title\n☐ café العربية", color: .mint)
            #expect(note.id != UUID())
            #expect(note.details.color == .mint)
            #expect(note.details.formatVersion == 1)
            #expect(note.details.deletedAt == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: layout.notes.path).count == 2)
            var edited = try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Changed sample")))
            edited.details.pinned = true
            try store.save(edited)
            let reopened = try NoteStore(layout: layout)
            try reopened.load()
            #expect(reopened.notes[note.id]?.plainText == "Changed sample")
            #expect(reopened.notes[note.id]?.details.pinned == true)
            #expect(reopened.notes[note.id]?.rtfData == edited.rtfData)
        }
    }

    @Test func twelveSamplesSurviveReopenAndOneMissingDetailsFile() throws {
        try withStore { store, layout in
            var originals: [Note] = []
            for index in 0..<12 {
                originals.append(try store.create(text: "Sample sticky \(index + 1)\nSample storage text.",
                                                  color: NoteColor.allCases[index % NoteColor.allCases.count]))
            }
            let firstReopen = try NoteStore(layout: layout)
            try firstReopen.load()
            #expect(firstReopen.notes.count == 12)
            #expect(try FileManager.default.contentsOfDirectory(atPath: layout.notes.path).count == 24)
            try FileManager.default.removeItem(at: layout.details(originals[0].id))
            let secondReopen = try NoteStore(layout: layout)
            try secondReopen.load()
            #expect(secondReopen.notes.count == 12)
            #expect(try FileManager.default.contentsOfDirectory(atPath: layout.notes.path).count == 24)
            for original in originals {
                #expect(secondReopen.notes[original.id]?.plainText == original.plainText)
                #expect(secondReopen.notes[original.id]?.rtfData == original.rtfData)
            }
        }
    }

    @Test func metadataAndTextChangesAdvanceEditedTime() throws {
        try withStore { store, layout in
            let creation = Date(timeIntervalSince1970: 1_800_000_000)
            let metadataEdit = creation.addingTimeInterval(10)
            let textEdit = creation.addingTimeInterval(20)
            let note = try store.create(text: "Dated sample", at: creation)
            var details = note.details
            details.pinned = true
            try store.saveDetails(id: note.id, details: details, at: metadataEdit)
            #expect(store.notes[note.id]?.details.edited == metadataEdit)
            let edited = try #require(store.notes[note.id]).replacingRTF(RTFCodec.encode(NSAttributedString(string: "New dated sample")))
            try store.save(edited, at: textEdit)
            let reopened = try NoteStore(layout: layout)
            try reopened.load()
            #expect(reopened.notes[note.id]?.details.created == creation)
            #expect(reopened.notes[note.id]?.details.edited == textEdit)
            #expect(reopened.notes[note.id]?.details.lean == note.details.lean)
        }
    }

    @Test func persistedPosesStayExactAcrossReloads() throws {
        try withStore { store, layout in
            let rtf = try RTFCodec.encode(NSAttributedString(string: "Pose sample"))
            var expected: [UUID: NoteLean] = [:]
            var rank: String?
            for index in 0..<100 {
                let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", index))!
                rank = try FractionalRank.between(rank, nil)
                let details = NoteDetails(id: id, created: Date(), rank: rank!)
                try store.save(Note(id: id, rtfData: rtf, details: details))
                expected[id] = details.lean
            }
            let reopened = try NoteStore(layout: layout)
            try reopened.load()
            #expect(reopened.notes.count == 100)
            for (id, lean) in expected { #expect(reopened.notes[id]?.details.lean == lean) }
        }
    }

    @Test func rebuildsDetailsThatCannotBeRead() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Unreadable details sample")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: layout.details(note.id).path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: layout.details(note.id).path) }
            try store.load()
            #expect(store.notes[note.id]?.plainText == "Unreadable details sample")
            #expect(store.issues.isEmpty)
        }
    }

    @Test func adoptsTextWithoutDetailsUsingFilesystemDates() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Adopt this sample")
            try FileManager.default.removeItem(at: layout.details(note.id))
            let attributes = try FileManager.default.attributesOfItem(atPath: layout.rtf(note.id).path)
            let reopened = try NoteStore(layout: layout)
            try reopened.load()
            let adopted = try #require(reopened.notes[note.id])
            #expect(adopted.plainText == note.plainText)
            #expect(abs(adopted.details.edited.timeIntervalSince(attributes[.modificationDate] as! Date)) < 0.002)
            #expect(abs(adopted.details.created.timeIntervalSince(attributes[.creationDate] as! Date)) < 0.002)
            #expect(FileManager.default.fileExists(atPath: layout.details(note.id).path))
        }
    }

    @Test func healsUnreadableDetailsAndDropsOnlyOrphanDetails() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Keep sample text")
            try Data("broken JSON".utf8).write(to: layout.details(note.id), options: .atomic)
            let orphan = UUID()
            try Data("{}".utf8).write(to: layout.details(orphan), options: .atomic)
            let other = layout.notes.appendingPathComponent("unrelated.txt")
            try Data("leave alone".utf8).write(to: other)
            try store.load()
            #expect(store.notes.count == 1)
            #expect(store.notes[note.id]?.plainText == "Keep sample text")
            #expect(!FileManager.default.fileExists(atPath: layout.details(orphan).path))
            #expect(FileManager.default.fileExists(atPath: other.path))
            #expect(try NoteDetails.decode(Data(contentsOf: layout.details(note.id))).rank.isEmpty == false)
        }
    }

    @Test func unreadableTextAndFutureVersionAreKept() throws {
        try withStore { store, layout in
            let good = try store.create(text: "Good sample")
            let bad = try store.create(text: "Bad sample")
            let future = try store.create(text: "Future sample")
            let badBytes = Data("not RTF".utf8)
            try badBytes.write(to: layout.rtf(bad.id), options: .atomic)
            var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: layout.details(future.id))) as? [String: Any])
            object["formatVersion"] = 99
            let futureBytes = try JSONSerialization.data(withJSONObject: object)
            try futureBytes.write(to: layout.details(future.id), options: .atomic)
            try store.load()
            #expect(store.notes.keys.contains(good.id))
            #expect(!store.notes.keys.contains(bad.id))
            #expect(!store.notes.keys.contains(future.id))
            #expect(store.issues.count == 2)
            #expect(try Data(contentsOf: layout.rtf(bad.id)) == badBytes)
            #expect(try Data(contentsOf: layout.details(future.id)) == futureBytes)
            #expect(throws: (any Error).self) { try store.save(future) }
        }
    }

    @Test func unknownFieldsSurviveTextAndDetailsRewrites() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Future fields sample")
            var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: layout.details(note.id))) as? [String: Any])
            object["string"] = ["id": "reserved", "values": [true, NSNull(), ["nested": "kept"]]]
            object["largeNumber"] = NSNumber(value: UInt64.max)
            var lean = try #require(object["lean"] as? [String: Any])
            lean["future"] = ["side": "kept"]
            object["lean"] = lean
            try JSONSerialization.data(withJSONObject: object).write(to: layout.details(note.id), options: .atomic)
            _ = try store.reload(note.id)
            var loaded = try #require(store.notes[note.id])
            loaded.details.pinned = true
            try store.saveDetails(id: note.id, details: loaded.details)
            loaded = try loaded.replacingRTF(RTFCodec.encode(NSAttributedString(string: "New text, same future fields")))
            try store.save(loaded)
            let after = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: layout.details(note.id))) as? NSDictionary)
            #expect(after["string"] as? NSDictionary == object["string"] as? NSDictionary)
            #expect(after["largeNumber"] as? NSNumber == object["largeNumber"] as? NSNumber)
            #expect((after["lean"] as? NSDictionary)?["future"] as? NSDictionary == lean["future"] as? NSDictionary)
        }
    }

    @Test func arbitraryUnknownNumbersSurviveBothKindsOfSave() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Lossless number sample", color: .rose)
            let integer = "123456789012345678901234567890123456789012345678901234567890"
            let raw = """
            {"formatVersion":1,"color":"rose","pinned":true,
             "created":"2026-11-12T12:00:00.000Z","edited":"2026-11-12T12:00:00.000Z",
             "rank":"V","lean":{"offsetX":0,"offsetY":0,"tiltDegrees":1.25,
                 "future":{"numbers":[\(integer),1e128,1e1000,-1e-1000]}},
             "string":{"numbers":[\(integer),1e128,1e1000,-1e-1000]},"deletedAt":null}
            """
            try Data(raw.utf8).write(to: layout.details(note.id), options: .atomic)
            _ = try store.reload(note.id)
            var loaded = try #require(store.notes[note.id])
            #expect(loaded.details.color == .rose)
            #expect(loaded.details.pinned)
            #expect(loaded.details.rank == "V")
            loaded.details.color = .mint
            try store.saveDetails(id: note.id, details: loaded.details)
            var saved = try String(contentsOf: layout.details(note.id), encoding: .utf8)
            for token in [integer, "1e128", "1e1000", "-1e-1000"] { #expect(saved.contains(token)) }
            loaded = try loaded.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Changed lossless sample")))
            try store.save(loaded)
            saved = try String(contentsOf: layout.details(note.id), encoding: .utf8)
            for token in [integer, "1e128", "1e1000", "-1e-1000"] { #expect(saved.contains(token)) }
            try store.load()
            #expect(store.notes[note.id]?.details.color == .mint)
            #expect(store.notes[note.id]?.details.pinned == true)
            #expect(store.notes[note.id]?.details.rank == "V")
            #expect(store.notes[note.id]?.plainText == "Changed lossless sample")
        }
    }

    @Test func futureVersionWithArbitraryUnknownNumbersStaysUnchanged() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Future lossless sample")
            let raw = Data(#"{"formatVersion":99,"future":{"number":1e1000}}"#.utf8)
            try raw.write(to: layout.details(note.id), options: .atomic)
            try store.load()
            #expect(store.notes.isEmpty)
            #expect(store.issues.count == 1)
            #expect(try Data(contentsOf: layout.details(note.id)) == raw)
            #expect(throws: (any Error).self) { try store.save(note) }
            #expect(try Data(contentsOf: layout.details(note.id)) == raw)
        }
    }

    @Test func unsupportedJSONStructuresAreKeptInsteadOfRebuilt() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Protected structure sample")
            let nested = String(repeating: "[", count: 300) + "0" + String(repeating: "]", count: 300)
            for source in ["{\"formatVersion\":1,\"future\":\(nested)}",
                           "{\"formatVersion\":99,\"formatVersion\":1}"] {
                let bytes = Data(source.utf8)
                try bytes.write(to: layout.details(note.id), options: .atomic)
                try store.load()
                #expect(store.notes.isEmpty)
                #expect(store.issues.count == 1)
                #expect(try Data(contentsOf: layout.details(note.id)) == bytes)
            }
        }
    }

    @Test func reloadTouchesOnlyRequestedNoteAndAnnouncesItsID() throws {
        try withStore { store, layout in
            let first = try store.create(text: "First sample")
            let second = try store.create(text: "Second sample")
            var changed: [UUID] = []
            store.onChange = { changed.append($0) }
            let bytes = try RTFCodec.encode(NSAttributedString(string: "Changed outside"))
            try bytes.write(to: layout.rtf(first.id), options: .atomic)
            _ = try store.reload(first.id)
            #expect(store.notes[first.id]?.plainText == "Changed outside")
            #expect(store.notes[second.id] == second)
            #expect(changed == [first.id])
        }
    }

    @Test func migrationDoesNotOverwriteConflictingTrashText() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Keep live text")
            var details = note.details
            details.deletedAt = Date()
            try details.encodedData().write(to: layout.details(note.id), options: .atomic)
            let conflict = try RTFCodec.encode(NSAttributedString(string: "Keep conflict text"))
            try FileManager.default.createDirectory(at: layout.trash, withIntermediateDirectories: true)
            try conflict.write(to: layout.rtf(note.id, inTrash: true))
            try store.load()
            #expect(store.notes.isEmpty)
            #expect(!store.issues.isEmpty)
            #expect(try Data(contentsOf: layout.rtf(note.id)) == note.rtfData)
            #expect(try Data(contentsOf: layout.rtf(note.id, inTrash: true)) == conflict)
        }
    }

    @Test func aSaveAfterAHalfFailedSaveWritesTheTextBack() throws {
        try withStore { store, layout in
            let note = try store.create(text: "First words")
            let later = try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Second words")))
            // A locked details file: the text file is written, then the details write fails.
            let details = layout.details(note.id)
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: details.path)
            defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: details.path) }
            #expect(throws: (any Error).self) { try store.save(later) }
            #expect(try Data(contentsOf: layout.rtf(note.id)) == later.rtfData)
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: details.path)
            // Undo back to exactly the first words: the file must hold them again.
            try store.save(note)
            #expect(try Data(contentsOf: layout.rtf(note.id)) == note.rtfData)
            #expect(store.notes[note.id]?.plainText == "First words")
        }
    }

    @Test func failedAutosaveRetainsPendingEditForRetry() throws {
        try withStore { store, layout in
            let note = try store.create(text: "Old sample")
            let saver = Autosaver(store: store)
            let edited = try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Pending sample")))
            saver.schedule(edited)
            let parked = layout.root.appendingPathComponent("Parked")
            try FileManager.default.moveItem(at: layout.notes, to: parked)
            try Data("blocked".utf8).write(to: layout.notes)
            #expect(throws: (any Error).self) { try saver.flush() }
            #expect(saver.pendingCount == 1)
            #expect(store.notes[note.id]?.plainText == "Old sample")
            try FileManager.default.removeItem(at: layout.notes)
            try FileManager.default.moveItem(at: parked, to: layout.notes)
            try saver.flush()
            #expect(saver.pendingCount == 0)
            #expect(store.notes[note.id]?.plainText == "Pending sample")
        }
    }

    @Test func autosaveCoalescesAndExplicitFlushSavesImmediately() throws {
        try withStore { store, _ in
            let note = try store.create(text: "Initial sample")
            let saver = Autosaver(store: store)
            saver.schedule(try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Earlier edit"))))
            saver.schedule(try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Latest edit"))))
            #expect(saver.pendingCount == 1)
            try saver.flush()
            #expect(store.notes[note.id]?.plainText == "Latest edit")
            #expect(saver.pendingCount == 0)
        }
    }

    @Test func aNewEditQueuedByAChangeObserverStaysPending() throws {
        try withStore { store, _ in
            let note = try store.create(text: "Starting sample")
            let saver = Autosaver(store: store)
            let earlier = try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Earlier sample")))
            let later = try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Later sample")))
            store.onChange = { _ in
                store.onChange = nil
                saver.schedule(later)
            }
            saver.schedule(earlier)
            try saver.flush()
            #expect(saver.pendingCount == 1)
            try saver.flush()
            #expect(store.notes[note.id]?.plainText == "Later sample")
            #expect(saver.pendingCount == 0)
        }
    }

    // A new sticky with a place: spoken onto the glass, it takes the place nearest the pointer. The rank
    // is set when the draft is made, so its first save is its only write.

    private func withDrafts(_ body: (NoteStore, NoteDrafts, FileLayout) throws -> Void) throws {
        try withStore { store, layout in
            try body(store, NoteDrafts(store: store, autosaver: Autosaver(store: store)), layout)
        }
    }

    private func typed(_ text: String) throws -> Data { try RTFCodec.encode(NSAttributedString(string: text)) }

    @Test func aNewNotePlacedAfterAStickySortsBetweenItAndTheNext() throws {
        try withDrafts { store, drafts, _ in
            let c = try store.create(text: "C")
            let b = try store.create(text: "B")
            let a = try store.create(text: "A")
            let new = try drafts.newNote(color: .sky, placement: .after(b.id))
            #expect(new.details.rank > b.details.rank && new.details.rank < c.details.rank)
            #expect(drafts.orderedNotes.map(\.id) == [a.id, b.id, new.id, c.id])
        }
    }

    @Test func aNewNotePlacedBeforeAStickySortsBeforeIt() throws {
        try withDrafts { store, drafts, _ in
            let c = try store.create(text: "C")
            let b = try store.create(text: "B")
            let a = try store.create(text: "A")
            let new = try drafts.newNote(color: .sky, placement: .before(c.id))
            #expect(drafts.orderedNotes.map(\.id) == [a.id, b.id, new.id, c.id])
            // Before the first sticky is the front.
            let front = try drafts.newNote(color: .sky, placement: .before(a.id))
            #expect(drafts.orderedNotes.map(\.id) == [front.id, a.id, b.id, new.id, c.id])
        }
    }

    @Test func aNewNoteWithNoPlacementGoesInFrontOfTheFirstUnpinned() throws {
        try withDrafts { store, drafts, _ in
            let b = try store.create(text: "B")
            let p = try store.create(text: "P")
            var details = try #require(store.notes[p.id]?.details)
            details.pinned = true
            try store.saveDetails(id: p.id, details: details)
            let new = try drafts.newNote(color: .sky)
            #expect(drafts.orderedNotes.map(\.id) == [p.id, new.id, b.id])
            // After the last pinned sticky is the same place: the front of the unpinned ones.
            let placed = try drafts.newNote(color: .sky, placement: .after(p.id))
            #expect(drafts.orderedNotes.map(\.id) == [p.id, placed.id, new.id, b.id])
        }
    }

    @Test func neighboursThatShareARankSendTheNewNoteToTheFront() throws {
        try withDrafts { store, drafts, _ in
            _ = try store.create(text: "X")
            let a = try store.create(text: "A")
            let b = try store.create(text: "B")
            // A notes folder written before ranks were kept apart can hold such a pair.
            var details = try #require(store.notes[b.id]?.details)
            details.rank = a.details.rank
            try store.saveDetails(id: b.id, details: details)
            let tied = Array(store.orderedNotes.prefix(2).map(\.id))
            let after = try drafts.newNote(color: .sky, placement: .after(tied[0]))
            #expect(drafts.orderedNotes.first?.id == after.id)
            let before = try drafts.newNote(color: .sky, placement: .before(tied[1]))
            #expect(drafts.orderedNotes.first?.id == before.id)
            // Five stickies, and only the old pair shares a rank.
            #expect(Set(drafts.orderedNotes.map(\.details.rank)).count == 4)
        }
    }

    @Test func aPlacedNewNoteIsNotWrittenUntilItHasText() throws {
        try withDrafts { store, drafts, layout in
            _ = try store.create(text: "C")
            let b = try store.create(text: "B")
            let new = try drafts.newNote(color: .sky, placement: .after(b.id))
            #expect(drafts.isUnsaved(new.id))
            #expect(store.notes[new.id] == nil)
            #expect(!FileManager.default.fileExists(atPath: layout.details(new.id).path))
            try drafts.flush()
            #expect(drafts.isUnsaved(new.id))
            #expect(!FileManager.default.fileExists(atPath: layout.rtf(new.id).path))
        }
    }

    @Test func theFirstUpdateWritesThePlacedRankInOneSave() throws {
        try withDrafts { store, drafts, layout in
            let c = try store.create(text: "C")
            let b = try store.create(text: "B")
            let a = try store.create(text: "A")
            let new = try drafts.newNote(color: .sky, placement: .after(b.id))
            var saves = 0
            store.onChange = { if $0 == new.id { saves += 1 } }
            try drafts.update(id: new.id, rtfData: typed("Spoken words"))
            try drafts.flush()
            #expect(saves == 1)
            #expect(!drafts.isUnsaved(new.id))
            #expect(store.notes[new.id]?.details.rank == new.details.rank)
            // What was written is what a fresh start reads.
            let fresh = try NoteStore(layout: layout)
            try fresh.load()
            #expect(fresh.orderedNotes.map(\.id) == [a.id, b.id, new.id, c.id])
        }
    }

    // The two tests below hand the Autosaver a pretend clock: the test says when the pause is over.
    // Before, the test watched the real clock with a four-second limit, and a busy Mac could stretch
    // the wait past it (the save runs on the main actor, shared with every other main-actor test).

    @Test func scheduledAutosaveRunsAfterDebounceAndNotBefore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let note = try store.create(text: "Before debounce")
        let clock = PretendSleep()
        defer { clock.endAll() }
        let saver = Autosaver(store: store, sleep: { try await clock.sleep(until: $0) })
        let before = ContinuousClock.now
        saver.schedule(try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "After debounce"))))
        let after = ContinuousClock.now
        try await clock.waitForSleepers(1)
        // The wait is set to end 0.4 s after the edit: the app's real pause.
        #expect(clock.deadlines[0] >= before.advanced(by: .milliseconds(400)))
        #expect(clock.deadlines[0] <= after.advanced(by: .milliseconds(400)))
        // Not before: while the pause lasts, nothing is written.
        #expect(store.notes[note.id]?.plainText == "Before debounce")
        #expect(saver.pendingCount == 1)
        clock.end(0)
        await saver.task?.value
        #expect(store.notes[note.id]?.plainText == "After debounce")
        #expect(saver.pendingCount == 0)
    }

    @Test func aSecondScheduleRestartsThePause() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let note = try store.create(text: "Before debounce")
        let clock = PretendSleep()
        defer { clock.endAll() }
        let saver = Autosaver(store: store, sleep: { try await clock.sleep(until: $0) })
        saver.schedule(try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Earlier edit"))))
        try await clock.waitForSleepers(1)
        let first = try #require(saver.task)
        saver.schedule(try note.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Latest edit"))))
        try await clock.waitForSleepers(2)
        #expect(clock.deadlines[1] >= clock.deadlines[0])
        // The first pause ends, but it was replaced: nothing is written yet.
        clock.end(0)
        await first.value
        #expect(store.notes[note.id]?.plainText == "Before debounce")
        #expect(saver.pendingCount == 1)
        clock.end(1)
        await saver.task?.value
        #expect(store.notes[note.id]?.plainText == "Latest edit")
        #expect(saver.pendingCount == 0)
    }
}

/// A clock the test moves by hand. Each `sleep` waits until the test calls `end` for it, and then
/// throws if its task was cancelled meanwhile, as the real clock's sleep does.
@MainActor
private final class PretendSleep {
    private(set) var deadlines: [ContinuousClock.Instant] = []
    private var waiting: [CheckedContinuation<Void, Never>?] = []

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        deadlines.append(deadline)
        await withCheckedContinuation { waiting.append($0) }
        try Task.checkCancellation()
    }

    /// Lets the main actor run the scheduled tasks until `count` of them are waiting. No clock:
    /// a fixed number of turns, which is far more than a task needs to reach its sleep.
    func waitForSleepers(_ count: Int) async throws {
        for _ in 0..<1_000 where waiting.count < count { await Task.yield() }
        try #require(waiting.count == count)
    }

    func end(_ index: Int) {
        waiting[index]?.resume()
        waiting[index] = nil
    }

    func endAll() { for index in waiting.indices { end(index) } }
}
