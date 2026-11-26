import Foundation

/// A board is its own record, with a stable ID and no index shared by the other boards.
public struct NoteBoard: Equatable, Identifiable, Sendable {
    public static let mainID = UUID(uuidString: "219EADA5-0C74-4D19-B38D-FA3F82960916")!

    public let id: UUID
    public var name: String
    public var color: NoteColor
    public internal(set) var rank: String
    public let created: Date
    public internal(set) var edited: Date
    public internal(set) var deletedAt: Date?
    public var unknownFields: [String: JSONValue]

    init(id: UUID, name: String, color: NoteColor, rank: String, at date: Date) {
        self.id = id
        self.name = name
        self.color = color
        self.rank = rank
        created = date
        edited = date
        unknownFields = [:]
    }

    public static func decode(_ data: Data, id: UUID) throws -> NoteBoard {
        guard case .object(var fields) = try JSONValue.parse(data),
              let version = fields.removeValue(forKey: "formatVersion"),
              case .number(let versionToken) = version else { throw NoteStoreError.invalidBoard }
        guard version.isExactlyOne else { throw NoteStoreError.unsupportedVersion(Int(versionToken) ?? Int.max) }
        guard let name = fields.removeValue(forKey: "name")?.string, !name.isEmpty,
              let color = fields.removeValue(forKey: "color")?.string.flatMap(NoteColor.init(rawValue:)),
              let rank = fields.removeValue(forKey: "rank")?.string, FractionalRank.isValid(rank),
              let created = fields.removeValue(forKey: "created")?.string.flatMap(RecordTimestamp.date(from:)),
              let edited = fields.removeValue(forKey: "edited")?.string.flatMap(RecordTimestamp.date(from:))
        else { throw NoteStoreError.invalidBoard }
        var board = NoteBoard(id: id, name: name, color: color, rank: rank, at: created)
        board.edited = edited
        switch fields.removeValue(forKey: "deletedAt") {
        case nil, .null: break
        case .string(let value):
            guard let date = RecordTimestamp.date(from: value) else { throw NoteStoreError.invalidBoard }
            board.deletedAt = date
        default: throw NoteStoreError.invalidBoard
        }
        board.unknownFields = fields
        return board
    }

    func encodedData() throws -> Data {
        guard !name.isEmpty, FractionalRank.isValid(rank), created.timeIntervalSince1970.isFinite,
              edited.timeIntervalSince1970.isFinite, deletedAt?.timeIntervalSince1970.isFinite ?? true
        else { throw NoteStoreError.invalidBoard }
        var fields = unknownFields
        fields["formatVersion"] = .number("1")
        fields["name"] = .string(name)
        fields["color"] = .string(color.rawValue)
        fields["rank"] = .string(rank)
        fields["created"] = .string(RecordTimestamp.string(from: created))
        fields["edited"] = .string(RecordTimestamp.string(from: edited))
        fields["deletedAt"] = deletedAt.map { .string(RecordTimestamp.string(from: $0)) }
        return try JSONValue.object(fields).encodedData()
    }
}
