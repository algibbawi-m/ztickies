import Foundation

/// The board files belong to NoteStore. A tombstone redirects its notes to Main in one atomic write.
struct BoardRecords {
    let layout: FileLayout
    private var records: [UUID: NoteBoard] = [:]
    private var mainUsesFutureFormat = false
    private let files = FileManager.default

    init(layout: FileLayout) { self.layout = layout }

    var ordered: [NoteBoard] {
        records.values.filter { $0.deletedAt == nil }.sorted {
            ($0.rank, $0.id.uuidString) < ($1.rank, $1.id.uuidString)
        }
    }

    func effectiveID(_ id: UUID?) -> UUID {
        guard let id, let record = records[id], record.deletedAt == nil else { return NoteBoard.mainID }
        return id
    }

    mutating func load() throws {
        let urls: [URL]
        do {
            if (try? files.attributesOfItem(atPath: layout.boards.path)) == nil {
                try files.createDirectory(at: layout.boards, withIntermediateDirectories: true)
            }
            try checkDirectory()
            urls = try files.contentsOfDirectory(at: layout.boards, includingPropertiesForKeys: nil)
        } catch {
            // Board storage can fail independently of Notes. Keep those notes reachable on Main.
            urls = []
        }
        var loaded: [UUID: NoteBoard] = [:]
        mainUsesFutureFormat = false
        for url in urls {
            guard url.pathExtension == "json",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == layout.board(id).lastPathComponent else { continue }
            do {
                try checkFile(url)
                loaded[id] = try NoteBoard.decode(Data(contentsOf: url), id: id)
            } catch NoteStoreError.unsupportedVersion {
                if id == NoteBoard.mainID { mainUsesFutureFormat = true }
            } catch {
                // Broken records outside Main stay in place. Their notes remain reachable through Main.
                continue
            }
        }
        records = loaded
        if records[NoteBoard.mainID]?.deletedAt != nil || records[NoteBoard.mainID] == nil {
            let first = records.values.map(\.rank).min()
            let main = try NoteBoard(id: NoteBoard.mainID, name: "Main", color: .butter,
                                     rank: FractionalRank.between(nil, first), at: Date())
            do {
                try write(main)
            } catch {
                records[main.id] = main
            }
        }
    }

    mutating func create(name: String, at date: Date) throws -> NoteBoard {
        let names = NoteColor.allCases
        let board = try NoteBoard(id: UUID(), name: safeName(name), color: names[records.count % names.count],
                                  rank: freeRank(after: ordered.last?.rank, before: nil), at: date)
        try write(board)
        return board
    }

    mutating func update(_ id: UUID, at date: Date, change: (inout NoteBoard) -> Void) throws {
        guard var board = records[id], board.deletedAt == nil else { throw NoteStoreError.missingBoard }
        change(&board)
        // The selected record owns the filename; a caller may edit its fields only.
        guard board.id == id else { throw NoteStoreError.invalidBoard }
        board.name = safeName(board.name)
        board.edited = date
        try write(board)
    }

    mutating func move(_ id: UUID, to target: MoveTarget, at date: Date) throws {
        let others = ordered.filter { $0.id != id }
        let anchor: UUID
        let goesAfter: Bool
        switch target {
        case .before(let id): (anchor, goesAfter) = (id, false)
        case .after(let id): (anchor, goesAfter) = (id, true)
        }
        guard let index = others.firstIndex(where: { $0.id == anchor }) else { throw NoteStoreError.invalidBoard }
        let gap = goesAfter ? index + 1 : index
        let rank = try freeRank(after: gap > 0 ? others[gap - 1].rank : nil,
                                before: gap < others.count ? others[gap].rank : nil)
        try update(id, at: date) { $0.rank = rank }
    }

    mutating func setDeleted(_ id: UUID, deleted: Bool, at date: Date) throws {
        guard id != NoteBoard.mainID else { throw NoteStoreError.permanentBoard }
        guard var board = records[id], (board.deletedAt == nil) == deleted else { throw NoteStoreError.missingBoard }
        board.deletedAt = deleted ? date : nil
        board.edited = date
        try write(board)
    }

    mutating func purge(now: Date) -> [UUID] {
        guard (try? checkDirectory()) != nil else { return [] }
        let limit = 30 * TimeInterval(86_400)
        let expired = records.values.filter { board in
            board.id != NoteBoard.mainID && board.deletedAt.map { now.timeIntervalSince($0) >= limit } == true
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        var purged: [UUID] = []
        for board in expired {
            let url = layout.board(board.id)
            // Purge only a board still carrying the tombstone we saw. A restored or replaced file stays.
            guard (try? checkFile(url)) != nil,
                  let bytes = try? Data(contentsOf: url),
                  let disk = try? NoteBoard.decode(bytes, id: board.id),
                  disk.deletedAt.map(RecordTimestamp.string(from:)) == board.deletedAt.map(RecordTimestamp.string(from:)),
                  (try? files.removeItem(at: url)) != nil else { continue }
            records[board.id] = nil
            purged.append(board.id)
        }
        return purged
    }

    private func safeName(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Untitled board" : clean
    }

    private func freeRank(after lower: String?, before upper: String?) throws -> String {
        let used = Set(records.values.map(\.rank))
        var ceiling = upper
        while true {
            let rank = try FractionalRank.between(lower, ceiling)
            guard used.contains(rank) else { return rank }
            ceiling = rank
        }
    }

    private mutating func write(_ board: NoteBoard) throws {
        guard board.id != NoteBoard.mainID || !mainUsesFutureFormat else { throw NoteStoreError.invalidBoard }
        try checkDirectory()
        let url = layout.board(board.id)
        if (try? files.attributesOfItem(atPath: url.path)) != nil { try checkFile(url) }
        try board.encodedData().write(to: url, options: .atomic)
        records[board.id] = board
    }

    private func checkDirectory() throws {
        let values = try layout.boards.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw NoteStoreError.invalidBoard }
    }

    private func checkFile(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true && values.isSymbolicLink != true else { throw NoteStoreError.invalidBoard }
    }
}
