#if DEBUG
import Foundation
import ZtickiesCore

@MainActor
enum SampleNotes {
    static func addTwelve(to store: NoteStore) throws {
        for index in 0..<12 {
            _ = try store.create(text: "Sample sticky \(index + 1)\nThis is a sample note for testing storage.",
                                 color: NoteColor.allCases[index % NoteColor.allCases.count])
        }
    }
}
#endif
