import Foundation
import ZtickiesCore

/// The real notes folder this build opens. The normal launch and the move check both ask here, so the
/// check opens exactly the folder a person's launch opens, and the one container-migration.plist moves into.
enum NotesFolder {
    static func layout() throws -> FileLayout {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        #if DEBUG
        let development = true
        #else
        let development = false
        #endif
        return FileLayout(applicationSupport: support, development: development)
    }
}
