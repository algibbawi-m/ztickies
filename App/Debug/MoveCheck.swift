#if DEBUG
import AppKit
import KeyboardShortcuts
import ZtickiesCore

/// Did macOS move the old app's notes and settings into this build's container? (the app was renamed Ztickies, Nov 17)
/// Run only by `scripts/move-check.sh`, on a build made under test bundle IDs, with made-up notes it seeds
/// first. Never run it on a build with the real bundle ID: its first launch is the move of the owner's notes.
///
/// `-ZtickiesMoveCheck moved`: the seeded notes and settings must be here. The expected values come as
/// `-ZtickiesMoveCheckNotes`, `…Trash`, `…DoubleTap`, `…Theme`, `…Motion` and `…Shortcut` (base64, because a
/// launch argument that starts with `{` is read as a dictionary).
/// `-ZtickiesMoveCheck fresh`: nothing was there to move, and the app starts empty.
///
/// It opens the real notes folder of this build (`NotesFolder.layout()`), the one a normal launch opens.
/// Settings stay in memory as in every check, so nothing is written; settings are read straight from
/// `UserDefaults.standard`. It cannot see the old container from inside the sandbox; the script checks that.
@MainActor
enum MoveCheck {
    private static var mode: String? {
        let mode = UserDefaults.standard.string(forKey: "ZtickiesMoveCheck")
        return ["moved", "fresh"].contains(mode ?? "") ? mode : nil
    }
    static var isRequested: Bool { mode != nil }
    private static var passed = 0
    private static var failed = 0

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let store = try NoteStore(layout: NotesFolder.layout())
        try store.load()
        return store
    }

    static func runIfRequested(store: NoteStore?) {
        guard let mode else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            run(mode, store: store)
            report("DONE pass=\(passed) fail=\(failed)")
            NSApp.terminate(nil)
        }
    }

    private static func run(_ mode: String, store: NoteStore?) {
        guard let store else {
            check(false, "the notes folder opened")
            return
        }
        let defaults = UserDefaults.standard
        let folder = store.layout.root.lastPathComponent
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let move = Bundle.main.url(forResource: "container-migration", withExtension: "plist")
            .flatMap { NSDictionary(contentsOf: $0)?["Move"] as? [[String]] } ?? []
        let pairs = move.count == 2 && move.allSatisfy { $0.count == 2 }
        check(pairs && move[0][1] == "${ApplicationSupport}/\(folder)",
              "the bundled plist moves the notes into \(folder), the folder this build opens")
        check(pairs && move[1][1] == "${Library}/Preferences/\(bundleID).plist",
              "the bundled plist moves the settings into \(bundleID).plist")
        check(store.issues.isEmpty, "every sticky loaded (\(store.issues.count) could not)")

        let notes = store.orderedNotes
        let migrated = store.doneNotes(on: nil).count
        let doubleTap = (defaults.object(forKey: "doubleTapControl") as? Bool).map { String($0) }
        let theme = defaults.string(forKey: "theme")
        let motion = defaults.string(forKey: "motion")
        if mode == "moved" {
            let wantNotes = defaults.integer(forKey: "ZtickiesMoveCheckNotes")
            let wantTrash = defaults.integer(forKey: "ZtickiesMoveCheckTrash")
            check(notes.count == wantNotes, "\(notes.count) stickies, expected \(wantNotes)")
            check(migrated == wantTrash, "\(migrated) migrated to Done, expected \(wantTrash)")
            let seeded = notes.filter { note in
                (try? RTFCodec.decode(note.rtfData).string.hasPrefix("Move check note")) == true
            }
            check(!notes.isEmpty && seeded.count == notes.count, "every sticky is a seeded one (\(seeded.count) of \(notes.count))")
            check(doubleTap == defaults.string(forKey: "ZtickiesMoveCheckDoubleTap"), "doubleTapControl is \(doubleTap ?? "absent")")
            check(theme == defaults.string(forKey: "ZtickiesMoveCheckTheme"), "theme is \(theme ?? "absent")")
            check(motion == defaults.string(forKey: "ZtickiesMoveCheckMotion"), "motion is \(motion ?? "absent")")
            let wantShortcut = defaults.string(forKey: "ZtickiesMoveCheckShortcut")
                .flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) }
            let shortcut = defaults.string(forKey: "KeyboardShortcuts_openZickies")
            check(wantShortcut != nil && shortcut == wantShortcut, "the stored shortcut text is the seeded one")
            check(KeyboardShortcuts.getShortcut(for: .openZtickies) != nil, "the shortcut library reads the moved shortcut")
        } else {
            check(notes.isEmpty, "\(notes.count) stickies, expected 0")
            check(migrated == 0, "\(migrated) migrated to Done, expected 0")
            var isFolder: ObjCBool = false
            check(FileManager.default.fileExists(atPath: store.layout.root.path, isDirectory: &isFolder) && isFolder.boolValue,
                  "the data folder \(folder) exists")
            check(doubleTap == nil && theme == nil && motion == nil, "doubleTapControl, theme and motion are not set")
        }
    }

    private static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1 }
        report("\(ok ? "PASS" : "FAIL") \(what)")
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesMoveCheck \(line)\n".utf8)) }
}
#endif
