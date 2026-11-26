#if DEBUG
import AppKit
import ZtickiesCore

/// M12: Done retention, daily backups, Restore and export, on isolated notes.
/// The save and open panels, and the share menu, are not opened: they need a hand.
/// Run with `-ZtickiesSafetyCheck YES`.
@MainActor
enum SafetyCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesSafetyCheck") }
    private static let day: TimeInterval = 86_400

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M12-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let now = Date()
        let long = try store.create(text: "Long gone")
        let nearly = try store.create(text: "Nearly gone")
        try store.create(text: "Ideas\n☐ one\n☑ two")
        for index in (1...3).reversed() { try store.create(text: "Safety sample \(index)\nPlain text") }
        let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
        try drafts.markDone(long.id, at: now.addingTimeInterval(-31 * day))
        try drafts.markDone(nearly.id, at: now.addingTimeInterval(-29 * day))
        report("isolated fixture ready: 4 stickies, 2 in Done (completed 31 and 29 days ago); the owner's notes untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?, safetyNet: SafetyNet?,
                               actions: SettingsActions, openSettings: @escaping () -> SettingsWindowController?) {
        guard isRequested, let store, let safetyNet else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            do {
                try await Run(coordinator: coordinator, store: store, safetyNet: safetyNet, actions: actions,
                              openSettings: openSettings).all()
                report("PASS Done retention, backups and export; the save and folder panels and share menu remain manual")
            } catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore
        let safetyNet: SafetyNet
        let actions: SettingsActions
        let openSettings: () -> SettingsWindowController?
        let files = FileManager.default

        var model: SpreadModel { coordinator.checkSpreadModel! }
        func settle(_ milliseconds: Int = 400) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func titles() -> [String] { model.cards.map(\.title) }
        func names(in folder: URL) -> [String] { ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

        /// One pass of the safety net, as at launch or on the hour; waits for the copy to end.
        func pass(force: Bool = false) async throws {
            var finished = false
            var failure: String?
            safetyNet.run(force: force) { reason in
                failure = reason
                finished = true
            }
            guard await wait({ finished }) else { throw CheckError.failed("the backup did not finish") }
            if let failure { throw CheckError.failed("the backup failed: \(failure)") }
        }

        func openSpread() async throws {
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false }) else {
                throw CheckError.failed("the spread did not open")
            }
        }

        func checkDoneExpiry() async throws {
            let root = files.temporaryDirectory.appendingPathComponent("DoneExpiry-\(UUID())")
            defer { try? files.removeItem(at: root) }
            let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
            let drafts = NoteDrafts(store: store, autosaver: Autosaver(store: store))
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: Date())
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) else {
                throw CheckError.failed("could not make the next day's fixture")
            }
            let old = try store.create(text: "Finished a month ago")
            let focused = try store.create(text: "Still open in Focus")
            let dueLater = try store.create(text: "Due an hour after the first check")
            try drafts.markDone(old.id, at: start.addingTimeInterval(-31 * day))
            try drafts.markDone(focused.id, at: start.addingTimeInterval(-31 * day))
            try drafts.markDone(dueLater.id, at: start.addingTimeInterval(-30 * day + 3_600))
            var focus: UUID? = focused.id
            var saved = true
            let net = SafetyNet(store: store, protectedDoneNote: { focus }, flush: { saved })
            var expired: [UUID] = []
            net.onDoneExpired = { expired.append(contentsOf: $0) }

            func pass(_ now: Date) async throws {
                let error = await withCheckedContinuation { next in
                    net.run(now: now) { next.resume(returning: $0) }
                }
                if let error { throw CheckError.failed("expiry fixture backup failed: \(error)") }
            }

            try check(Preferences.doneRetention == .thirtyDays, "Done retention defaults to 30 days")
            try await pass(start)
            try check(expired == [old.id], "the launch pass purges only the expired sticky outside Focus")
            focus = nil
            try await pass(start.addingTimeInterval(7_200))
            try check(expired == [old.id, focused.id], "after Focus closes, only the deferred sticky is retried that day")
            saved = false
            try await pass(tomorrow)
            try check(store.notes[dueLater.id] != nil, "a failed flush postpones the daily purge")
            saved = true
            try await pass(tomorrow)
            try check(expired == [old.id, focused.id, dueLater.id], "the next day's pass purges a newly eligible sticky")
            try check(store.notes.isEmpty, "expiry leaves no live or completed notes")
            report("PASS automatic Done expiry checks at launch and daily, preserves Focus and waiting writes, and permanently removes eligible stickies")
        }

        func all() async throws {
            try await checkDoneExpiry()
            let layout = store.layout
            let today = layout.backups.appendingPathComponent(DayStamp.string(for: Date()))

            func doneTitles() -> [String] { store.doneNotes(on: nil).map(\.plainText).map { String($0.prefix(while: { !$0.isNewline })) } }

            // 1. The first pass: the 30-day Done cleanup and today's backup.
            try check(doneTitles() == ["Nearly gone", "Long gone"], "Done lists both, newest first: \(doneTitles())")
            try check(!files.fileExists(atPath: layout.backups.path) || names(in: layout.backups).isEmpty, "no backup yet")
            try await pass()
            try check(doneTitles() == ["Nearly gone"], "the sticky completed 31 days ago is purged; the one from 29 days ago stays")
            func backedUpNotes() -> [String] { names(in: today).filter { $0 != "Boards" } }
            try check(backedUpNotes().count == 10 && backedUpNotes() == names(in: layout.notes),
                      "today's backup holds the 5 stickies' 10 files: \(backedUpNotes().count)")
            let boardBackup = today.appendingPathComponent("Boards", isDirectory: true)
            try check(names(in: boardBackup) == [layout.board(NoteBoard.mainID).lastPathComponent],
                      "today's backup also holds the Main board")
            report("PASS the first pass purges only what was completed 30 days ago or more, and makes today's backup")

            // 2. Once a day; Back up now replaces today's; the newest seven are kept.
            try store.create(text: "Written after the backup")
            try await pass()
            try check(backedUpNotes().count == 10, "a second pass on the same day copies nothing: \(backedUpNotes().count)")
            for index in 1...8 {
                let old = layout.backups.appendingPathComponent(String(format: "2020-01-%02d", index))
                try files.createDirectory(at: old, withIntermediateDirectories: true)
                try Data("old".utf8).write(to: old.appendingPathComponent("old.txt"))
            }
            try await pass(force: true)
            try check(backedUpNotes().count == 12, "Back up now holds the new sticky too: \(backedUpNotes().count)")
            let kept = names(in: layout.backups)
            try check(kept == (3...8).map { String(format: "2020-01-%02d", $0) } + [today.lastPathComponent],
                      "the newest seven folders are kept: \(kept)")
            try check(actions.backupStatus() == BackupManager.Status(latest: today.lastPathComponent, count: 7), "the status line's numbers: \(actions.backupStatus())")
            report("PASS the backup is daily, Back up now replaces today's copy, and the newest 7 are kept")

            // 3. Mark Done from the board, then restore from Done.
            try await openSpread()
            let before = titles()
            try check(before == ["Written after the backup", "Safety sample 1", "Safety sample 2", "Safety sample 3", "Ideas"],
                      "the spread at the start: \(before)")
            guard let victim = model.cards.first(where: { $0.title == "Safety sample 2" }) else {
                throw CheckError.failed("no sample to mark Done")
            }
            coordinator.checkPerform(.markDone, on: victim.id)
            await settle()
            try check(!titles().contains("Safety sample 2"), "the completed sticky leaves the spread")
            try check(doneTitles() == ["Safety sample 2", "Nearly gone"], "it is first in Done: \(doneTitles())")
            coordinator.checkFind(.showDone)
            coordinator.checkPerform(.restoreDone, on: victim.id)
            try check(doneTitles() == ["Nearly gone"], "restored, it leaves the pile")
            coordinator.checkFind(.showActive)
            try check(Set(titles()) == Set(before) && titles().first == "Safety sample 2", "Restore puts the sticky first: \(titles())")
            report("PASS a completed sticky is listed first in Done and Restore puts it back on the board")

            // 4. Export from an open sticky: what is being typed is written first, then the app is asked.
            var asked: (UUID, ExportFormat)?
            let realExport = coordinator.onExport
            coordinator.onExport = { asked = ($0, $1) }
            defer { coordinator.onExport = realExport }
            guard let ideas = model.cards.firstIndex(where: { $0.title == "Ideas" }), let ideasID = UUID(uuidString: model.cards[ideas].id) else {
                throw CheckError.failed("no checklist sticky")
            }
            coordinator.checkFocus(ideas)
            guard await wait({ model.focus?.isAnimating == false }), let editor = coordinator.checkEditor else {
                throw CheckError.failed("the checklist sticky did not open")
            }
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            editor.insertText(" and more", replacementRange: editor.selectedRange())
            editor.setSelectedRange(NSRange(location: 0, length: 5))
            editor.toggleNoteBold(nil)
            coordinator.checkPerform(.export(.markdown), on: ideasID.uuidString)
            try check(asked?.0 == ideasID && asked?.1 == .markdown, "Export as Markdown asks the app for this sticky")
            guard let saved = store.notes[ideasID] else { throw CheckError.failed("the sticky is not in the store") }
            let markdown = String(decoding: try NoteExporter.data(for: saved, as: .markdown), as: UTF8.self)
            try check(markdown == "**Ideas**\n\n- [ ] one\n- [x] two and more\n", "the Markdown has the bold, the boxes and the last typed words: \(markdown.debugDescription)")
            coordinator.checkPerform(.export(.rtf), on: ideasID.uuidString)
            try check(asked?.1 == .rtf, "Export as Rich Text asks too")
            let rich = try RTFCodec.decode(NoteExporter.data(for: saved, as: .rtf))
            try check(rich.string == "Ideas\n☐ one\n☑ two and more", "the rich text has the same words")
            // A blank new sticky has nothing to export.
            coordinator.checkEscape()
            guard await wait({ model.focus == nil }) else { throw CheckError.failed("the sticky did not close") }
            await settle()
            asked = nil
            coordinator.checkNewCard()
            guard await wait({ model.focus?.isAnimating == false }), let blank = model.focus?.document.id else {
                throw CheckError.failed("no new sticky")
            }
            coordinator.checkPerform(.export(.markdown), on: blank.uuidString)
            try check(asked == nil, "a blank sticky is not exported")
            coordinator.checkEscape()
            guard await wait({ model.focus == nil }) else { throw CheckError.failed("the blank sticky did not close") }
            await settle()
            report("PASS Export writes what is being typed first; Markdown reads - [ ] and - [x]; a blank sticky is not exported")

            // 5. Export all, into a folder of the check's own.
            let target = files.temporaryDirectory.appendingPathComponent("M12-export-\(UUID().uuidString)")
            try files.createDirectory(at: target, withIntermediateDirectories: true)
            let made = try NoteExporter.exportAll(store.orderedNotes, boards: store.orderedBoards, into: target)
            try check(made.lastPathComponent == "Ztickies Export \(DayStamp.string(for: Date()))", "the folder is named for today: \(made.lastPathComponent)")
            let main = made.appendingPathComponent("Main", isDirectory: true)
            try check(names(in: main) == ["Ideas.md", "Safety sample 1.md", "Safety sample 2.md", "Safety sample 3.md", "Written after the backup.md"],
                      "one file per sticky in its board folder: \(names(in: main))")
            try check(try String(contentsOf: main.appendingPathComponent("Ideas.md"), encoding: .utf8) == markdown, "the file holds the same Markdown")
            report("PASS Export all writes one Markdown file per sticky, named after its first line")

            // 6. The settings window shows the same numbers.
            guard let settings = openSettings() else { throw CheckError.failed("no settings window") }
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the spread did not collect for Settings") }
            let shown = settings.checkModel
            try check(shown.noteCount == 6 && shown.backup.count == 7,
                      "Settings shows 6 stickies and 7 backups: \(shown.noteCount), \(shown.backup.count)")
            settings.close()
            report("PASS Settings shows the note and backup counts")
        }
    }

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<240 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw CheckError.failed(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesSafetyCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
