import Foundation

/// Where a moved sticky goes: directly after, or directly before, another sticky of its own side of the pinned line.
public enum MoveTarget: Equatable, Sendable {
    case after(UUID), before(UUID)
}

/// All note-file access has one owner. Later sync can use reload(id), without changing callers.
@MainActor
public final class NoteStore {
    public let layout: FileLayout
    public private(set) var notes: [UUID: Note] = [:]
    public private(set) var issues: [NoteLoadIssue] = []
    public var onChange: ((UUID) -> Void)?
    private var boards: BoardRecords
    private let files = FileManager.default
    /// Stickies whose text file was written by a save that then failed: the file may differ from `notes`.
    private var textOutOfStep: Set<UUID> = []
    // Give people a chance to restore migrated stickies when the Done limit is shorter than legacy Trash.
    private var migratedDoneAwaitingFirstCheck: Set<UUID> = []

    public init(layout: FileLayout) throws {
        self.layout = layout
        boards = BoardRecords(layout: layout)
        try files.createDirectory(at: layout.notes, withIntermediateDirectories: true)
        try boards.load()
    }

    public var orderedNotes: [Note] { ordered(notes.values.filter { $0.details.doneAt == nil }) }

    /// Export includes completed notes and ordinary notes. Completed notes stay in the live store until permanently deleted.
    public var allLiveNotes: [Note] { ordered(Array(notes.values)) }

    public var orderedBoards: [NoteBoard] { boards.ordered }

    public func boardID(for id: UUID?) -> UUID { boards.effectiveID(id) }
    public func boardID(of note: Note) -> UUID { boardID(for: note.details.board) }

    public func orderedNotes(on board: UUID) -> [Note] {
        notes.values.filter { $0.details.doneAt == nil && boardID(of: $0) == board }.sorted(by: Self.inOrder)
    }

    public func doneNotes(on board: UUID?) -> [Note] {
        let completed = notes.values.filter { $0.details.doneAt != nil }
        let grouped = Dictionary(grouping: completed, by: boardID(of:))
        let order = board.map { [$0] } ?? orderedBoards.map(\.id)
        return order.flatMap { grouped[$0, default: []].sorted(by: Self.newestDoneFirst) }
    }

    private static func newestDoneFirst(_ first: Note, _ second: Note) -> Bool {
        let a = first.details.doneAt ?? .distantPast
        let b = second.details.doneAt ?? .distantPast
        return a == b ? first.id.uuidString < second.id.uuidString : a > b
    }

    func orderedDoneNotes() -> [Note] {
        notes.values.filter { $0.details.doneAt != nil }.sorted(by: Self.newestDoneFirst)
    }

    /// All boards, or search order when the current board should come first.
    func ordered(_ notes: [Note], prioritizing board: UUID? = nil) -> [Note] {
        let grouped = Dictionary(grouping: notes, by: boardID(of:))
        var order = orderedBoards.map(\.id)
        if let board, let index = order.firstIndex(of: board) {
            order.remove(at: index)
            order.insert(board, at: 0)
        }
        return order.flatMap { grouped[$0, default: []].sorted(by: Self.inOrder) }
    }

    @discardableResult
    public func createBoard(name: String, at date: Date = Date()) throws -> NoteBoard {
        try boards.create(name: name, at: date)
    }

    public func updateBoard(_ id: UUID, at date: Date = Date(), change: (inout NoteBoard) -> Void) throws {
        try boards.update(id, at: date, change: change)
    }

    public func moveBoard(_ id: UUID, to target: MoveTarget, at date: Date = Date()) throws {
        try boards.move(id, to: target, at: date)
    }

    public func deleteBoard(_ id: UUID, at date: Date = Date()) throws {
        try boards.setDeleted(id, deleted: true, at: date)
    }

    public func restoreBoard(_ id: UUID, at date: Date = Date()) throws {
        try boards.setDeleted(id, deleted: false, at: date)
    }

    @discardableResult
    public func purgeDeletedBoards(now: Date = Date()) -> [UUID] { boards.purge(now: now) }

    /// My order: pinned first, then rank. The id only breaks a tie, so the order never flickers.
    public static func inOrder(_ a: Note, _ b: Note) -> Bool {
        if a.details.pinned != b.details.pinned { return a.details.pinned }
        if a.details.rank != b.details.rank { return a.details.rank < b.details.rank }
        return a.id.uuidString < b.id.uuidString
    }

    public func load() throws {
        try boards.load()
        let liveIDs = try recordIDs(in: layout.notes)
        let trashIDs: Set<UUID>
        if files.fileExists(atPath: layout.trash.path) {
            try ensureRealDirectory(layout.trash)
            trashIDs = try recordIDs(in: layout.trash)
        } else {
            trashIDs = []
        }
        notes.removeAll()
        issues.removeAll()
        for id in liveIDs.union(trashIDs).sorted(by: { $0.uuidString < $1.uuidString }) {
            do {
                // The details file is parsed once and handed on: parsing is the larger part of a launch.
                var known: NoteDetails?
                let migrated = try migrateLegacyTrash(id, live: &known)
                if migrated || liveIDs.contains(id), let note = try readLiveNote(id, known: known) { notes[id] = note }
            } catch { issues.append(NoteLoadIssue(id: id, message: error.localizedDescription)) }
        }
    }

    @discardableResult
    public func create(text: String, color: NoteColor = .butter, at date: Date = Date(),
                       board: UUID = NoteBoard.mainID) throws -> Note {
        let id = UUID()
        let board = boards.effectiveID(board)
        let first = orderedNotes(on: board).first(where: { !$0.details.pinned })?.details.rank
        let details = NoteDetails(id: id, color: color, created: date, rank: try freeRank(nil, first),
                                  board: board == NoteBoard.mainID ? nil : board)
        let note = try Note(id: id, rtfData: RTFCodec.encode(NSAttributedString(string: text)), details: details)
        try save(note, at: date)
        return note
    }

    /// A rank between two ranks that no sticky has, pinned or not. Two stickies must never share a rank:
    /// `FractionalRank.between` refuses equal ranks, so a shared one would make the next drop between the
    /// two fail. A rank from the other side of the pinned line counts, because a sticky can cross that line
    /// with its rank. `avoiding`: ranks held by stickies that are not written yet.
    public func freeRank(_ lower: String?, _ upper: String?, avoiding extra: Set<String> = []) throws -> String {
        try Self.freeRank(lower, upper, taken: Set(notes.values.map(\.details.rank)).union(extra))
    }

    private static func freeRank(_ lower: String?, _ upper: String?, taken: Set<String>) throws -> String {
        var upper = upper
        // Each try is lower than the one before, and `taken` is finite, so this ends.
        while true {
            let rank = try FractionalRank.between(lower, upper)
            guard taken.contains(rank) else { return rank }
            upper = rank
        }
    }

    public func save(_ note: Note, at date: Date = Date()) throws {
        var note = note
        note.details.edited = date
        guard note.details.deletedAt == nil else { throw NoteStoreError.deletedNote }
        try protectRecordedDeletion(note.id)
        let details = try encodeDetails(note.details)
        _ = try RTFCodec.decode(note.rtfData)
        try ensureWritableRecord(layout.rtf(note.id))
        try ensureWritableRecord(layout.details(note.id))
        // RTF is precious: an interrupted create leaves adoptable text, never details alone.
        // The text file is left alone when its bytes are the ones already saved: its date is the
        // "text last changed" time that the date views show (see `textEdited`).
        // After a save that stopped part-way, memory no longer says what the file holds, so ask the file.
        let saved = textOutOfStep.contains(note.id)
            ? try? Data(contentsOf: layout.rtf(note.id)) : notes[note.id]?.rtfData
        if saved != note.rtfData || !files.fileExists(atPath: layout.rtf(note.id).path) {
            try note.rtfData.write(to: layout.rtf(note.id), options: .atomic)
            textOutOfStep.insert(note.id)
        }
        try details.write(to: layout.details(note.id), options: .atomic)
        textOutOfStep.remove(note.id)
        notes[note.id] = note
        onChange?(note.id)
    }

    public func saveDetails(id: UUID, details: NoteDetails, at date: Date = Date()) throws {
        var details = details
        details.edited = date
        guard var note = notes[id] else { throw NoteStoreError.missingNote }
        guard details.deletedAt == nil else { throw NoteStoreError.deletedNote }
        try protectRecordedDeletion(id)
        let bytes = try encodeDetails(details)
        try ensureWritableRecord(layout.details(id))
        try bytes.write(to: layout.details(id), options: .atomic)
        note.details = details
        notes[id] = note
        onChange?(id)
    }

    func markDone(_ id: UUID, at date: Date) throws {
        guard var details = notes[id]?.details else { throw NoteStoreError.missingNote }
        guard details.doneAt == nil else { return }
        details.doneAt = date
        details.unknownFields.removeValue(forKey: "doneAt")
        try saveDetails(id: id, details: details, at: date)
    }

    func restoreDone(_ id: UUID, avoiding extra: Set<String>, at date: Date) throws {
        guard var details = notes[id]?.details else { throw NoteStoreError.missingNote }
        guard details.doneAt != nil else { return }
        let board = boardID(for: details.board)
        let first = orderedNotes(on: board).first { $0.details.pinned == details.pinned }
        details.rank = try freeRank(nil, first?.details.rank, avoiding: extra)
        details.board = board == NoteBoard.mainID ? nil : board
        details.doneAt = nil
        try saveDetails(id: id, details: details, at: date)
    }

    func undoDoneChange(_ id: UUID, to snapshot: NoteDetails, avoiding extra: Set<String>) throws {
        guard var details = notes[id]?.details else { throw NoteStoreError.missingNote }
        // Restore the fields this action changed and keep any edits made since it.
        details.doneAt = snapshot.doneAt
        details.board = snapshot.board
        if details.rank != snapshot.rank {
            let taken = Set(notes.values.lazy.filter { $0.id != id }.map(\.details.rank)).union(extra)
            details.rank = try Self.restoredRank(snapshot.rank, taken: taken)
        }
        try saveDetails(id: id, details: details)
    }

    /// Permanently expires completed notes across every board. The caller flushes any waiting edits first.
    @discardableResult
    public func purgeExpiredDone(_ retention: DoneRetention, now: Date = Date(), excluding protected: UUID? = nil) -> [UUID] {
        let migrated = migratedDoneAwaitingFirstCheck
        migratedDoneAwaitingFirstCheck.removeAll()
        guard let cutoff = retention.cutoff(asOf: now) else { return [] }
        let candidates = Array(notes.keys)
        return candidates.filter { $0 != protected && !migrated.contains($0) && expireDone($0, cutoff: cutoff) }
    }

    /// Retries only a sticky previously left open in the editor.
    public func retryExpiredDone(_ id: UUID, retention: DoneRetention, now: Date = Date()) -> Bool {
        guard let cutoff = retention.cutoff(asOf: now) else { return false }
        return expireDone(id, cutoff: cutoff)
    }

    private func expireDone(_ id: UUID, cutoff: Date) -> Bool {
        guard let doneAt = notes[id]?.details.doneAt, doneAt <= cutoff else { return false }
        do {
            try deleteDone(id)
            return true
        } catch { return false }
    }

    func deleteDone(_ id: UUID) throws {
        guard let note = notes[id] else { throw NoteStoreError.missingNote }
        guard let doneAt = note.details.doneAt else { throw NoteStoreError.changedDoneNote }
        let record = layout.details(id)
        let text = layout.rtf(id)
        for directory in [layout.root, layout.notes] { try ensureRealDirectory(directory) }
        try ensureRegularRecord(record)
        try ensureRegularRecord(text)
        let details = try decodeDetails(Data(contentsOf: record))
        // A Finder edit or a restored note must not be erased using an older in-memory copy.
        guard let details, details.deletedAt == nil,
              let savedDoneAt = details.doneAt,
              RecordTimestamp.string(from: savedDoneAt) == RecordTimestamp.string(from: doneAt),
              try Data(contentsOf: text) == note.rtfData else { throw NoteStoreError.changedDoneNote }

        // If cleanup stops after removing the text, load cannot resurrect the sticky from details alone.
        try files.removeItem(at: text)
        try? files.removeItem(at: record)
        textOutOfStep.remove(id)
        notes.removeValue(forKey: id)
        onChange?(id)
    }

    /// Changes only the requested record. A failed read keeps the last readable in-memory value.
    @discardableResult
    public func reload(_ id: UUID) throws -> Note? {
        var known: NoteDetails?
        try migrateLegacyTrash(id, live: &known)
        let note = try readLiveNote(id, known: known)
        notes[id] = note
        onChange?(id)
        return note
    }

    /// A copy with its own id and tilt, placed right after the original among its pinned or unpinned neighbours.
    @discardableResult
    public func duplicate(_ id: UUID, at date: Date = Date()) throws -> Note {
        guard let original = notes[id] else { throw NoteStoreError.missingNote }
        let board = boardID(of: original)
        let group = orderedNotes(on: board).filter { $0.details.pinned == original.details.pinned }
        // The next sticky with a later rank: one that shares the original's rank leaves no room before it.
        let next = group.first { $0.details.rank > original.details.rank }
        let copyID = UUID()
        var details = NoteDetails(id: copyID, color: original.details.color, created: date,
                                  rank: try freeRank(original.details.rank, next?.details.rank),
                                  board: board == NoteBoard.mainID ? nil : board)
        details.pinned = original.details.pinned
        let copy = try Note(id: copyID, rtfData: original.rtfData, details: details)
        try save(copy, at: date)
        return copy
    }

    public func moveToBoard(_ id: UUID, board: UUID, at date: Date = Date()) throws {
        guard let note = notes[id] else { throw NoteStoreError.missingNote }
        guard boards.effectiveID(board) == board else { throw NoteStoreError.missingBoard }
        guard boardID(of: note) != board else { return }
        let first = orderedNotes(on: board).first { $0.details.pinned == note.details.pinned }
        var details = note.details
        details.board = board == NoteBoard.mainID ? nil : board
        details.rank = try freeRank(nil, first?.details.rank)
        try saveDetails(id: id, details: details, at: date)
    }

    func restoreBoardMove(_ id: UUID, board: UUID?, rank: String, avoiding extra: Set<String>) throws {
        guard var details = notes[id]?.details else { throw NoteStoreError.missingNote }
        let taken = Set(notes.values.lazy.filter { $0.id != id }.map(\.details.rank)).union(extra)
        details.board = board
        details.rank = try Self.restoredRank(rank, taken: taken)
        try saveDetails(id: id, details: details)
    }

    private static func restoredRank(_ original: String, taken: Set<String>) throws -> String {
        guard taken.contains(original) else { return original }
        return try freeRank(original, taken.filter { $0 > original }.min(), taken: taken)
    }

    /// Drag to rearrange: `ids`, in this order, go directly after or before another sticky. Each moved
    /// sticky gets a new rank between its new neighbours, so a move rewrites only the moved stickies' own
    /// details files and nothing shared (SPATIAL.md 4.5). With no target only the lean changes.
    /// Every rule is checked before the first write.
    public func move(_ ids: [UUID], to target: MoveTarget?, leans: [UUID: NoteLean] = [:], at date: Date = Date()) throws {
        let moving = try ids.map { id -> Note in
            guard let note = notes[id] else { throw NoteStoreError.missingNote }
            return note
        }
        var resettled = moving
        var ranks = moving.map(\.details.rank)
        if let target {
            let anchorID: UUID
            switch target {
            case .after(let id), .before(let id): anchorID = id
            }
            guard let anchor = notes[anchorID] else { throw NoteStoreError.missingNote }
            let board = boardID(of: anchor)
            // The line between pinned stickies and the rest is a wall (SPATIAL.md 4.2).
            guard !ids.contains(anchorID), Set(ids).count == ids.count,
                  moving.allSatisfy({ $0.details.pinned == anchor.details.pinned && boardID(of: $0) == board })
            else { throw NoteStoreError.invalidMove }
            let group = orderedNotes(on: board).filter { $0.details.pinned == anchor.details.pinned && !ids.contains($0.id) }
            guard let at = group.firstIndex(where: { $0.id == anchorID }) else { throw NoteStoreError.missingNote }
            let lower: String?, gap: Int
            switch target {
            case .after: (lower, gap) = (group[at].details.rank, at + 1)
            case .before: (lower, gap) = (at > 0 ? group[at - 1].details.rank : nil, at)
            }
            // A notes folder written before ranks were kept apart can hold stickies that share one. Those
            // that come after the gap with the same rank as the sticky before it leave no room, so they
            // get new ranks too, in the order they are in.
            let followers = Array(group[gap...].prefix { $0.details.rank == lower })
            let upper = gap + followers.count < group.count ? group[gap + followers.count].details.rank : nil
            resettled = moving + followers
            let ids = Set(resettled.map(\.id))
            let taken = Set(notes.values.filter { !ids.contains($0.id) }.map(\.details.rank))
            var last = lower
            ranks = try resettled.map { _ in
                let rank = try Self.freeRank(last, upper, taken: taken)
                last = rank
                return rank
            }
        }
        for (note, rank) in zip(resettled, ranks) {
            var details = note.details
            details.rank = rank
            if var lean = leans[note.id] {
                lean.unknownFields = details.lean.unknownFields
                details.lean = lean
            }
            try saveDetails(id: note.id, details: details, at: date)
        }
    }

    /// "Arrange by date": My order becomes `order`. Each side of the pinned line deals its own ranks out
    /// again, so no rank is made and a sticky that keeps its rank is not rewritten.
    /// `order` must name every sticky on the board once. The rules are checked before the first write.
    public func arrange(_ order: [UUID], board: UUID = NoteBoard.mainID, at date: Date = Date()) throws {
        let boardNotes = orderedNotes(on: board)
        guard order.count == boardNotes.count, Set(order) == Set(boardNotes.map(\.id)) else { throw NoteStoreError.invalidMove }
        var changes: [(id: UUID, details: NoteDetails)] = []
        for pinned in [true, false] {
            let ranks = boardNotes.filter { $0.details.pinned == pinned }.map(\.details.rank)
            let side = order.compactMap { notes[$0] }.filter { $0.details.pinned == pinned }
            for (note, rank) in zip(side, ranks) where note.details.rank != rank {
                var details = note.details
                details.rank = rank
                changes.append((note.id, details))
            }
        }
        for change in changes { try saveDetails(id: change.id, details: change.details, at: date) }
    }

    /// When this sticky's text last changed: the date of its text file. `edited` in the record is the
    /// time of any change (a move, a pin, a colour), which is what sync needs but not what "last edited" means
    /// to a reader. Derived, like tags; nothing is added to the file format.
    public func textEdited(_ id: UUID) -> Date {
        // The date alone. `attributesOfItem` also looks up the file's owner and group names, which asks
        // another process and waits for it: 9 ms and more, on the main thread, when a card's footer appeared.
        let date = try? layout.rtf(id).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return date ?? notes[id]?.details.edited ?? .distantPast
    }

    /// Two stickies trade places (owner, Nov 13): each takes the other's rank, so only their own two
    /// details files are rewritten. They must be on the same side of the pinned line.
    public func swap(_ first: UUID, _ second: UUID, leans: [UUID: NoteLean] = [:], at date: Date = Date()) throws {
        guard let a = notes[first], let b = notes[second] else { throw NoteStoreError.missingNote }
        guard first != second, a.details.pinned == b.details.pinned, boardID(of: a) == boardID(of: b)
        else { throw NoteStoreError.invalidMove }
        for (note, rank) in [(a, b.details.rank), (b, a.details.rank)] {
            var details = note.details
            details.rank = rank
            if var lean = leans[note.id] {
                lean.unknownFields = details.lean.unknownFields
                details.lean = lean
            }
            try saveDetails(id: note.id, details: details, at: date)
        }
    }

    private func recordIDs(in directory: URL) throws -> Set<UUID> {
        let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return Set(urls.compactMap { url in
            guard ["rtf", "json"].contains(url.pathExtension),
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.deletingPathExtension().lastPathComponent == id.uuidString.lowercased() else { return nil }
            return id
        })
    }

    private func readLiveNote(_ id: UUID, known: NoteDetails? = nil) throws -> Note? {
        let textURL = layout.rtf(id)
        let detailsURL = layout.details(id)
        guard files.fileExists(atPath: textURL.path) else {
            if files.fileExists(atPath: detailsURL.path) {
                try ensureRegularRecord(detailsURL)
                try files.removeItem(at: detailsURL)
            }
            return nil
        }
        try ensureRegularRecord(textURL)
        let text = try Data(contentsOf: textURL)
        // Read once: this both proves the file is a sticky and gives its words. Reading it a second
        // time for the words made a launch with many stickies take twice as long.
        let plain = try RTFCodec.decode(text).string
        let details: NoteDetails
        if files.fileExists(atPath: detailsURL.path) {
            try ensureRegularRecord(detailsURL)
            if let known {
                details = known
            } else if let bytes = try? Data(contentsOf: detailsURL), let decoded = try decodeDetails(bytes) {
                details = decoded
            } else {
                details = try rebuiltDetails(id, textURL: textURL)
                try encodeDetails(details).write(to: detailsURL, options: .atomic)
            }
        } else {
            details = try rebuiltDetails(id, textURL: textURL)
            try encodeDetails(details).write(to: detailsURL, options: .atomic)
        }
        guard details.deletedAt == nil else { throw NoteStoreError.deletedNote }
        return Note(id: id, rtfData: text, plainText: plain, details: details)
    }

    private func rebuiltDetails(_ id: UUID, textURL: URL) throws -> NoteDetails {
        let attributes = try files.attributesOfItem(atPath: textURL.path)
        let modified = attributes[.modificationDate] as? Date ?? Date()
        let created = attributes[.creationDate] as? Date ?? modified
        let rank = try FractionalRank.between(notes.values.map(\.details.rank).max(), nil)
        return NoteDetails(id: id, created: created, edited: modified, rank: rank)
    }

    private func encodeDetails(_ details: NoteDetails) throws -> Data { try details.encodedData() }

    private func decodeDetails(_ bytes: Data) throws -> NoteDetails? {
        do { return try NoteDetails.decode(bytes) }
        catch NoteStoreError.unsupportedVersion(let version) { throw NoteStoreError.unsupportedVersion(version) }
        catch NoteStoreError.unsupportedDetails { throw NoteStoreError.unsupportedDetails }
        catch { return nil }
    }

    private func protectRecordedDeletion(_ id: UUID) throws {
        for inTrash in [false, true] {
            let url = layout.details(id, inTrash: inTrash)
            if files.fileExists(atPath: url.path) {
                try ensureRegularRecord(url)
                let bytes = try Data(contentsOf: url)
                if let details = try decodeDetails(bytes), details.deletedAt != nil {
                    throw NoteStoreError.deletedNote
                }
            }
        }
        if files.fileExists(atPath: layout.rtf(id, inTrash: true).path) { throw NoteStoreError.deletedNote }
    }

    private func ensureRegularRecord(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw NoteStoreError.invalidDetails }
    }

    private func ensureWritableRecord(_ url: URL) throws {
        if files.fileExists(atPath: url.path) { try ensureRegularRecord(url) }
    }

    /// The old delete and restore paths could leave either half in either directory. Keep the
    /// deletion timestamp on disk until both files are backed up and in Notes, so a retry can
    /// recognize every intermediate state.
    @discardableResult
    private func migrateLegacyTrash(_ id: UUID, live: inout NoteDetails?) throws -> Bool {
        let liveRecord = layout.details(id)
        let trashRecord = layout.details(id, inTrash: true)
        let liveText = layout.rtf(id)
        let trashText = layout.rtf(id, inTrash: true)
        let hasTrashRecord = files.fileExists(atPath: trashRecord.path)
        let hasTrashText = files.fileExists(atPath: trashText.path)
        if files.fileExists(atPath: liveRecord.path) {
            try ensureRegularRecord(liveRecord)
            if let bytes = try? Data(contentsOf: liveRecord) { live = try decodeDetails(bytes) }
        }
        guard hasTrashRecord || hasTrashText || live?.deletedAt != nil else { return false }
        for directory in [layout.root, layout.notes, layout.trash] where files.fileExists(atPath: directory.path) {
            try ensureRealDirectory(directory)
        }
        try checkTrashDestinations(id)
        let record = hasTrashRecord ? trashRecord : liveRecord
        let text = hasTrashText ? trashText : liveText
        try ensureRegularRecord(record)
        try ensureRegularRecord(text)
        let original = try Data(contentsOf: record)
        let words = try Data(contentsOf: text)
        guard var details = try decodeDetails(original), let deletedAt = details.deletedAt else {
            throw NoteStoreError.invalidDetails
        }
        _ = try RTFCodec.decode(words)

        let backup = layout.backups.appendingPathComponent("Before Done migration", isDirectory: true)
        for directory in [layout.backups, backup] {
            if !files.fileExists(atPath: directory.path) {
                try files.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            try ensureRealDirectory(directory)
        }
        try backUpLegacyFile(words, at: backup.appendingPathComponent(text.lastPathComponent))
        try backUpLegacyFile(original, at: backup.appendingPathComponent(record.lastPathComponent))

        if hasTrashText { try files.moveItem(at: trashText, to: liveText) }
        if hasTrashRecord { try files.moveItem(at: trashRecord, to: liveRecord) }
        details.deletedAt = nil
        details.doneAt = deletedAt
        details.unknownFields.removeValue(forKey: "doneAt")
        try encodeDetails(details).write(to: liveRecord, options: .atomic)
        live = details
        migratedDoneAwaitingFirstCheck.insert(id)
        return true
    }

    private func backUpLegacyFile(_ bytes: Data, at url: URL) throws {
        if files.fileExists(atPath: url.path) {
            try ensureRegularRecord(url)
            guard try Data(contentsOf: url) == bytes else { throw NoteStoreError.conflictingTrash }
        } else {
            try bytes.write(to: url, options: .atomic)
        }
    }

    private func ensureRealDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw NoteStoreError.invalidDetails }
    }

    private func checkTrashDestinations(_ id: UUID) throws {
        for (source, destination) in [(layout.rtf(id), layout.rtf(id, inTrash: true)),
                                      (layout.details(id), layout.details(id, inTrash: true))] {
            if files.fileExists(atPath: source.path), files.fileExists(atPath: destination.path) {
                throw NoteStoreError.conflictingTrash
            }
        }
    }


}
