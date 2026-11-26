import Foundation
import Synchronization

public struct NoteDetails: Equatable, Sendable {
    public var formatVersion: Int
    public var color: NoteColor
    public var pinned: Bool
    public var created: Date
    public var edited: Date
    public var rank: String
    public var lean: NoteLean
    public var deletedAt: Date?
    public var doneAt: Date?
    public var board: UUID?
    public var reminders: [Date]
    public var unknownFields: [String: JSONValue]

    public init(id: UUID, color: NoteColor = .butter, created: Date, edited: Date? = nil, rank: String, board: UUID? = nil) {
        formatVersion = 1
        self.color = color
        pinned = false
        self.created = created
        self.edited = edited ?? created
        self.rank = rank
        lean = .initial(for: id)
        deletedAt = nil
        doneAt = nil
        self.board = board
        reminders = []
        unknownFields = [:]
    }

    public func nextReminder(after date: Date) -> Date? {
        guard doneAt == nil, deletedAt == nil else { return nil }
        return reminders.lazy.filter { $0 > date }.min()
    }

    public static func decode(_ data: Data) throws -> NoteDetails {
        try NoteDetails(json: JSONValue.parse(data))
    }

    private init(json: JSONValue) throws {
        guard case .object(var object) = json, let version = object.removeValue(forKey: "formatVersion"),
              case .number(let versionToken) = version else { throw NoteStoreError.invalidDetails }
        guard version.isExactlyOne else { throw NoteStoreError.unsupportedVersion(Int(versionToken) ?? Int.max) }
        guard let colorName = object.removeValue(forKey: "color")?.string,
              let color = NoteColor(rawValue: colorName),
              let pinned = object.removeValue(forKey: "pinned")?.boolean,
              let createdString = object.removeValue(forKey: "created")?.string,
              let created = RecordTimestamp.date(from: createdString),
              let editedString = object.removeValue(forKey: "edited")?.string,
              let edited = RecordTimestamp.date(from: editedString),
              let rank = object.removeValue(forKey: "rank")?.string,
              FractionalRank.isValid(rank),
              let leanValue = object.removeValue(forKey: "lean") else { throw NoteStoreError.invalidDetails }
        let lean = try NoteLean(json: leanValue)
        let deletion = object.removeValue(forKey: "deletedAt")
        let deletedAt: Date?
        switch deletion {
        case nil, .null: deletedAt = nil
        case .string(let value):
            guard let date = RecordTimestamp.date(from: value) else { throw NoteStoreError.invalidDetails }
            deletedAt = date
        default: throw NoteStoreError.invalidDetails
        }
        formatVersion = 1
        self.color = color
        self.created = created
        self.edited = edited
        self.rank = rank
        self.pinned = pinned
        self.lean = lean
        self.deletedAt = deletedAt
        doneAt = object["doneAt"]?.string.flatMap(RecordTimestamp.date(from:))
        if doneAt != nil || object["doneAt"] == .null { object.removeValue(forKey: "doneAt") }
        board = object["board"]?.string.flatMap(UUID.init(uuidString:))
        if board != nil { object.removeValue(forKey: "board") }
        reminders = []
        switch object["reminders"] {
        case .array(let entries):
            let dates = entries.compactMap { $0.string.flatMap(RecordTimestamp.date(from:)) }
            // Leave an unfamiliar array intact for builds that know its format.
            if dates.count == entries.count {
                reminders = dates
                object.removeValue(forKey: "reminders")
            }
        case .some(.null): object.removeValue(forKey: "reminders")
        default: break
        }
        unknownFields = object
    }

    public func encodedData() throws -> Data {
        guard formatVersion == 1 else { throw NoteStoreError.unsupportedVersion(formatVersion) }
        guard FractionalRank.isValid(rank), created.timeIntervalSince1970.isFinite,
              edited.timeIntervalSince1970.isFinite,
              deletedAt?.timeIntervalSince1970.isFinite ?? true,
              doneAt?.timeIntervalSince1970.isFinite ?? true,
              reminders.allSatisfy({ $0.timeIntervalSince1970.isFinite }) else { throw NoteStoreError.invalidDetails }
        var object = unknownFields
        object["formatVersion"] = .number(String(formatVersion))
        object["color"] = .string(color.rawValue)
        object["pinned"] = .bool(pinned)
        object["created"] = .string(RecordTimestamp.string(from: created))
        object["edited"] = .string(RecordTimestamp.string(from: edited))
        object["rank"] = .string(rank)
        object["lean"] = try lean.jsonValue()
        object["deletedAt"] = deletedAt.map { .string(RecordTimestamp.string(from: $0)) } ?? .null
        if let doneAt { object["doneAt"] = .string(RecordTimestamp.string(from: doneAt)) }
        if let board { object["board"] = .string(board.uuidString.lowercased()) }
        if !reminders.isEmpty { object["reminders"] = .array(reminders.map { .string(RecordTimestamp.string(from: $0)) }) }
        return try JSONValue.object(object).encodedData()
    }
}

enum RecordTimestamp {
    /// Made once: making one for each date was a large part of reading a details file. The lock is there
    /// because the formatter is a shared object and a details file may be read from any thread.
    private static let formatter = Mutex<ISO8601DateFormatter>({
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }())
    static func date(from string: String) -> Date? { formatter.withLock { $0.date(from: string) } }
    static func string(from date: Date) -> String { formatter.withLock { $0.string(from: date) } }
}
