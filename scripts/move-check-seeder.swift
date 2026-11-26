// The move check's seeder: a tiny sandboxed app that plays the old app's Debug build (org.zickies.app.dev). It is compiled by
// scripts/move-check.sh together with the core's sources, so the note files are written by the real
// NoteStore, and run under a made-up "old" bundle ID. It writes made-up notes and settings into its own
// container, then quits. It never runs under a real bundle ID of the app, old or new; the script refuses that.
//
//   --notes N --trash M --folder NAME --double-tap true|false --theme T --motion M --shortcut BASE64
import Foundation

@main
struct MoveCheckSeeder {
    @MainActor
    static func main() {
        do {
            try seed(arguments(CommandLine.arguments.dropFirst()))
            print("seeded")
        } catch {
            FileHandle.standardError.write(Data("seeder: \(error)\n".utf8))
            exit(1)
        }
    }

    struct Failure: Error, CustomStringConvertible { let description: String }

    static func arguments(_ list: ArraySlice<String>) throws -> [String: String] {
        var values: [String: String] = [:]
        var list = list
        while let flag = list.popFirst() {
            guard flag.hasPrefix("--"), let value = list.popFirst() else { throw Failure(description: "bad argument \(flag)") }
            values[String(flag.dropFirst(2))] = value
        }
        return values
    }

    @MainActor
    static func seed(_ values: [String: String]) throws {
        guard let notes = values["notes"].flatMap(Int.init), let trash = values["trash"].flatMap(Int.init),
              let folder = values["folder"], !folder.isEmpty, !folder.contains("/"),
              let doubleTap = values["double-tap"].flatMap(Bool.init), let theme = values["theme"],
              let motion = values["motion"],
              let shortcut = values["shortcut"].flatMap({ Data(base64Encoded: $0) }).flatMap({ String(data: $0, encoding: .utf8) })
        else { throw Failure(description: "missing or bad arguments: \(values.keys.sorted())") }

        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let target = support.appendingPathComponent(folder, isDirectory: true)
        guard !files.fileExists(atPath: target.path) else { throw Failure(description: "\(folder) already exists") }
        let seedRoot = support.appendingPathComponent("seed", isDirectory: true)
        try? files.removeItem(at: seedRoot)

        let store = try NoteStore(layout: FileLayout(applicationSupport: seedRoot, development: true))
        for number in stride(from: 1, through: notes + trash, by: 1) {
            let note = try store.create(text: "Move check note \(number)")
            if number > notes {
                try files.createDirectory(at: store.layout.trash, withIntermediateDirectories: true)
                var details = note.details
                details.deletedAt = Date()
                try details.encodedData().write(to: store.layout.details(note.id), options: .atomic)
                try files.moveItem(at: store.layout.rtf(note.id), to: store.layout.rtf(note.id, inTrash: true))
                try files.moveItem(at: store.layout.details(note.id), to: store.layout.details(note.id, inTrash: true))
            }
        }
        try files.moveItem(at: store.layout.root, to: target)
        try files.removeItem(at: seedRoot)

        let defaults = UserDefaults.standard
        defaults.set(doubleTap, forKey: "doubleTapControl")
        defaults.set(theme, forKey: "theme")
        defaults.set(motion, forKey: "motion")
        defaults.set(shortcut, forKey: "KeyboardShortcuts_openZickies")
        guard CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication) else {
            throw Failure(description: "the settings were not written")
        }
    }
}
