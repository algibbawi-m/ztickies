import Foundation

public struct FileLayout: Sendable {
    public let root: URL
    public var notes: URL { root.appendingPathComponent("Notes", isDirectory: true) }
    public var trash: URL { root.appendingPathComponent("Trash", isDirectory: true) }
    public var boards: URL { root.appendingPathComponent("Boards", isDirectory: true) }
    public var backups: URL { root.appendingPathComponent("Backups", isDirectory: true) }

    public init(applicationSupport: URL, development: Bool) {
        root = applicationSupport.appendingPathComponent(development ? "Ztickies-Dev" : "Ztickies", isDirectory: true)
    }

    public func rtf(_ id: UUID, inTrash: Bool = false) -> URL {
        (inTrash ? trash : notes).appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("rtf")
    }
    public func details(_ id: UUID, inTrash: Bool = false) -> URL {
        (inTrash ? trash : notes).appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("json")
    }

    public func board(_ id: UUID) -> URL {
        boards.appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("json")
    }
}
