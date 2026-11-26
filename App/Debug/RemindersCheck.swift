#if DEBUG
import AppKit
import ZtickiesCore

@MainActor
enum RemindersCheck {
    static var requested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesRemindersCheck") }
    static var manualRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesReminderPermissionCheck") }

    private static let title = "Call the test bank"
    private static let due: Date = {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: 3, to: Date()) ?? Date()
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) ?? day
    }()

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard requested || manualRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Reminders-\(UUID())")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "MMMM d, yyyy 'at' h:mm a"
        _ = try store.create(text: "\(title) \(formatter.string(from: due))\nDisposable Ztickies permission sample")
        return store
    }

    static func runIfRequested(_ board: OverlayCoordinator, store: NoteStore?) {
        guard requested || manualRequested else { return }
        Task { @MainActor in
            do {
                guard let store, let note = store.orderedNotes.first else { throw Failure("no disposable reminder note") }
                let writer = FakeWriter()
                if requested { board.checkUseReminderWriter(writer) }
                board.toggleSpread(viaShortcut: false)
                try await wait("the board to open") {
                    board.phase == .spread && board.checkSpreadModel?.isAnimating == false
                }
                board.checkPerform(.remind(nil), on: note.id.uuidString)
                try await wait("the Remind Me bar to show") { board.checkReminderForm != nil }
                if manualRequested {
                    recordManual("ready for Add")
                    return
                }
                try await verify(board, store: store, note: note, writer: writer)
                NSApp.terminate(nil)
            } catch {
                print("ZtickiesRemindersCheck FAIL \(error.localizedDescription)")
                exit(EXIT_FAILURE)
            }
        }
    }

    private static func verify(_ board: OverlayCoordinator, store: NoteStore, note: Note, writer: FakeWriter) async throws {
        guard let form = board.checkReminderForm, let model = board.checkSpreadModel else {
            throw Failure("the Remind Me bar or board model is missing")
        }
        try expect(form.title == title && form.date == due, "unexpected suggested reminder ‘\(form.title)’ at \(form.date)")
        try expect(writer.added.isEmpty, "opening the reminder made a write")
        board.checkAddReminder(to: note.id)
        try await wait("Add to write the reminder and show Undo") {
            writer.added.count == 1 && model.toast?.kind == .reminder && model.cards.first?.reminderDate == due
        }
        try expect(writer.added.first?.title == title && writer.added.first?.notes == note.plainText,
                   "the writer received the wrong title or note text")
        try expect(store.notes[note.id]?.details.reminders == [due], "the due date was not recorded on the sticky")
        try expect(board.checkUndoToast(), "the reminder toast did not offer Undo")
        try expect(writer.removed == ["disposable-reminder"] && store.notes[note.id]?.details.reminders.isEmpty == true
                   && model.cards.first?.reminderDate == nil, "Undo did not remove the reminder and bell")
        print("ZtickiesRemindersCheck PASS the bar suggests a title and due date; Add writes once and Undo removes it")

        var shared = false
        board.checkObserveReminderShare { shared = true }
        writer.denied = true
        board.checkPerform(.remind(nil), on: note.id.uuidString)
        try await wait("the second Remind Me bar to show") { board.checkReminderForm?.adding == false }
        board.checkAddReminder(to: note.id)
        try await wait("denied access to offer sharing") { shared }
        try expect(writer.added.count == 1 && model.toast?.message?.contains("unavailable") == true,
                   "denied access did not explain the fallback")
        print("ZtickiesRemindersCheck PASS denied access explains the share fallback and writes no reminder")

        writer.denied = false
        board.checkPerform(.remind(nil), on: note.id.uuidString)
        try await wait("the Remind Me bar to reopen") { board.checkReminderForm?.adding == false }
        board.checkAddReminder(to: note.id)
        try await wait("the new reminder to offer Undo") { writer.added.count == 2 && model.toast?.kind == .reminder }
        board.toggleSpread(viaShortcut: false)
        try await wait("collecting the board to release the Undo identifier") {
            writer.forgotten == ["disposable-reminder"] && Preferences.reminderUndo == nil
        }
        print("ZtickiesRemindersCheck PASS closing the board releases the device-local Undo identifier")
    }

    static func recordManual(_ outcome: String) {
        guard manualRequested else { return }
        FileHandle.standardOutput.write(Data("ZtickiesReminderPermissionCheck \(outcome)\n".utf8))
    }

    private final class FakeWriter: ReminderWriting {
        var denied = false
        /// The privacy line shows, as before the first Add on a Mac that has not granted access.
        var hasAccess = false
        private(set) var added: [(title: String, notes: String, date: Date)] = []
        private(set) var removed: [String] = []
        private(set) var forgotten: [String] = []

        func add(title: String, notes: String, due: Date) async throws -> String? {
            guard !denied else { return nil }
            added.append((title, notes, due))
            return "disposable-reminder"
        }

        func remove(_ identifier: String) throws { removed.append(identifier) }
        func forget(_ identifier: String) { forgotten.append(identifier) }
    }

    private static func wait(_ description: String, until: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !until() {
            guard ContinuousClock.now < deadline else { throw Failure("timed out waiting for \(description)") }
            try await Task.sleep(for: .milliseconds(25))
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
