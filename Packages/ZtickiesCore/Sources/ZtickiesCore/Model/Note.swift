import Foundation

public struct Note: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let rtfData: Data
    public let plainText: String
    public var details: NoteDetails

    @MainActor
    public init(id: UUID, rtfData: Data, details: NoteDetails) throws {
        self.id = id
        self.rtfData = rtfData
        plainText = try RTFCodec.decode(rtfData).string
        self.details = details
    }

    /// For the store, which has just read `plainText` out of `rtfData` itself.
    init(id: UUID, rtfData: Data, plainText: String, details: NoteDetails) {
        self.id = id
        self.rtfData = rtfData
        self.plainText = plainText
        self.details = details
    }

    @MainActor
    public func replacingRTF(_ data: Data) throws -> Note {
        try Note(id: id, rtfData: data, details: details)
    }
}
