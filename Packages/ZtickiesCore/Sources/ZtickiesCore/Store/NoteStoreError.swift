import Foundation

public enum NoteStoreError: Error, LocalizedError {
    case unsupportedDetails, invalidDetails, invalidRank, invalidRTF, missingNote, conflictingTrash, deletedNote, invalidMove
    case unsupportedVersion(Int), changedDoneNote
    case invalidBoard, missingBoard, permanentBoard

    public var errorDescription: String? {
        switch self {
        case .unsupportedDetails: "A sticky's details exceed what this Ztickies can read. Its files were kept unchanged."
        case .invalidDetails: "A sticky's details could not be read."
        case .invalidRank: "The sticky order is invalid."
        case .invalidRTF: "A sticky's text could not be read. Its file was kept."
        case .missingNote: "The sticky could not be found."
        case .conflictingTrash: "Two copies of a sticky file were found during migration. Both were kept."
        case .changedDoneNote: "This sticky changed and could not be permanently deleted."
        case .deletedNote: "This sticky still needs to be moved from an older version of Ztickies."
        case .invalidMove: "A sticky cannot be moved across the line between pinned stickies and the rest."
        case .unsupportedVersion: "A sticky was saved by a newer Ztickies. Its files were kept unchanged."
        case .invalidBoard: "The board could not be saved."
        case .missingBoard: "The board could not be found."
        case .permanentBoard: "The first board cannot be deleted."
        }
    }
}

public struct NoteLoadIssue: Sendable {
    public let id: UUID
    public let message: String
}
