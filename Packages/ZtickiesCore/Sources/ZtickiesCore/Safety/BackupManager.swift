import Foundation

/// A calendar day as a folder name: "2026-11-13". Built from numbers, so no locale can change it.
public enum DayStamp {
    /// Always Gregorian: backups are kept by sorting these names, so a Mac set to another calendar
    /// (year 1448, 0008, 2569...) would sort new folders against old ones wrongly and prune the wrong days.
    /// Only the time zone of `calendar` is used, so the day still turns over at the owner's midnight.
    public static func string(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// True for a name this type could have made: four digits, two, two.
    public static func isStamp(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 3 && zip(parts, [4, 2, 2]).allSatisfy { part, length in
            part.count == length && part.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }
}

/// Daily copies of Notes and Boards (PLAN.md 5.6): `Backups/2026-11-13/`, the newest seven kept.
/// It only writes inside Backups, so it can run away from the main thread.
/// Restore by moving the dated folder's note files into Notes and the board records into Boards while the app is closed.
public struct BackupManager: Sendable {
    public static let kept = 7

    public struct Status: Equatable, Sendable {
        /// The newest dated folder's name, if there is one.
        public let latest: String?
        public let count: Int

        public init(latest: String?, count: Int) {
            self.latest = latest
            self.count = count
        }
    }

    public let layout: FileLayout

    public init(layout: FileLayout) {
        self.layout = layout
    }

    public func status() -> Status {
        let days = datedFolders()
        return Status(latest: days.last, count: days.count)
    }

    /// Copies every sticky's two files and the board records into today's folder.
    /// - Without `force`, a day that has its folder is left alone ("daily").
    /// - With `force` ("Back up now"), today's folder is replaced by a fresh copy in one step.
    /// - An empty Notes folder can still have custom boards. A board-only copy protects the latest
    ///   recoverable notes backup and carries forward any earlier note files from the same day.
    @discardableResult
    public func backUp(now: Date = Date(), force: Bool = false, calendar: Calendar = .current) throws -> Bool {
        let files = FileManager.default
        let today = layout.backups.appendingPathComponent(DayStamp.string(for: now, calendar: calendar), isDirectory: true)
        let exists = files.fileExists(atPath: today.path)
        if exists, !force { return false }
        let notes = recordFiles(in: layout.notes, extensions: ["rtf", "json"])
        let boardSources = recordFiles(in: layout.boards, extensions: ["json"])
        guard !notes.isEmpty || boardSources.contains(where: isConfiguredBoard) else { return false }
        let sources = notes.isEmpty ? recordFiles(in: today, extensions: ["rtf", "json"]) : notes
        try files.createDirectory(at: layout.backups, withIntermediateDirectories: true)
        clearUnfinished()
        // Copy beside the final place first: a copy that stops half-way never looks like a backup.
        let incoming = layout.backups.appendingPathComponent(Self.unfinishedPrefix + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: incoming, withIntermediateDirectories: false)
        do {
            for source in sources {
                try files.copyItem(at: source, to: incoming.appendingPathComponent(source.lastPathComponent))
            }
            if !boardSources.isEmpty {
                let boards = incoming.appendingPathComponent(layout.boards.lastPathComponent, isDirectory: true)
                try files.createDirectory(at: boards, withIntermediateDirectories: false)
                for source in boardSources {
                    try files.copyItem(at: source, to: boards.appendingPathComponent(source.lastPathComponent))
                }
            }
            if exists {
                _ = try files.replaceItemAt(today, withItemAt: incoming)
            } else {
                try files.moveItem(at: incoming, to: today)
            }
        } catch {
            try? files.removeItem(at: incoming)
            throw error
        }
        prune()
        return true
    }

    private static let unfinishedPrefix = ".unfinished-"

    /// The dated folders, oldest first. Anything else in Backups is the owner's and is left alone.
    private func datedFolders() -> [String] {
        let files = FileManager.default
        let names = (try? files.contentsOfDirectory(atPath: layout.backups.path)) ?? []
        return names.filter { name in
            var isFolder: ObjCBool = false
            return DayStamp.isStamp(name)
                && files.fileExists(atPath: layout.backups.appendingPathComponent(name).path, isDirectory: &isFolder)
                && isFolder.boolValue
        }.sorted()
    }

    /// Only actual records belong in the backup, even if another folder or file was put beside them.
    private func recordFiles(in folder: URL, extensions: Set<String>) -> [URL] {
        guard let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              info.isDirectory == true, info.isSymbolicLink != true else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder,
                                                                 includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])) ?? []
        return urls.filter { url in
            let name = url.deletingPathExtension().lastPathComponent
            guard extensions.contains(url.pathExtension), let id = UUID(uuidString: name),
                  name == id.uuidString.lowercased(),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }

    private func isConfiguredBoard(_ url: URL) -> Bool {
        guard url.lastPathComponent == layout.board(NoteBoard.mainID).lastPathComponent else { return true }
        guard let data = try? Data(contentsOf: url), let main = try? NoteBoard.decode(data, id: NoteBoard.mainID) else {
            return true
        }
        return main.edited != main.created || main.name != "Main" || main.color != .butter
    }

    private func prune() {
        let days = datedFolders()
        guard days.count > Self.kept else { return }
        let lastNotes = days.last { name in
            !recordFiles(in: layout.backups.appendingPathComponent(name), extensions: ["rtf"]).isEmpty
        }
        for name in days.filter({ $0 != lastNotes }).prefix(days.count - Self.kept) {
            try? FileManager.default.removeItem(at: layout.backups.appendingPathComponent(name))
        }
    }

    /// A copy that a crash or a full disk left half-made.
    private func clearUnfinished() {
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: layout.backups.path)) ?? [] where name.hasPrefix(Self.unfinishedPrefix) {
            try? files.removeItem(at: layout.backups.appendingPathComponent(name))
        }
    }
}
