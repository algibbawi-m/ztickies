import Foundation
import ZtickiesCore

/// Immutable presentation data. Grid cards never hold an editor or write back to storage.
struct SpreadCard: Identifiable, Hashable {
    let id: String
    let title: String
    let text: String
    /// The text as a card draws it: set as written, lists and tags marked.
    let lines: [CardLine]
    let colorIndex: Int
    let pinned: Bool
    private(set) var isDone = false
    /// When the sticky was marked Done: the hover footer in the pile says "Done yesterday" (visual pass block 4).
    private(set) var doneAt: Date?
    private(set) var reminderDate: Date?
    let offsetX: Double
    let offsetY: Double
    let tilt: Double
    var boardID: UUID? = nil
    var boardName: String? = nil
    var boardPosition: BoardPosition? = nil

    /// `loose`: the Loose paper setting. The stored lean is not changed by it.
    init(note: Note, loose: LoosePaper = Preferences.loosePaper, boardID: UUID? = nil, boardName: String? = nil) {
        self.boardID = boardID
        self.boardName = boardName
        id = note.id.uuidString
        let lines = note.plainText.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        title = String(lines.first ?? "")
        text = lines.count > 1 ? String(lines[1]) : ""
        self.lines = CardText.lines(of: note)
        colorIndex = Preferences.shownIndex(of: note)
        pinned = note.details.pinned
        isDone = note.details.doneAt != nil
        doneAt = note.details.doneAt
        reminderDate = note.details.nextReminder(after: Date())
        let lean = loose.drawn(note.details.lean)
        offsetX = lean.offsetX
        offsetY = lean.offsetY
        tilt = lean.tiltDegrees
    }

    /// A made-up sticky, for the sample in Settings.
    init(sample text: String, colorIndex: Int, lean: NoteLean) {
        id = "settings-sample"
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        title = String(parts.first ?? "")
        self.text = parts.count > 1 ? String(parts[1]) : ""
        lines = CardText.plain(text)
        self.colorIndex = colorIndex
        pinned = false
        offsetX = lean.offsetX
        offsetY = lean.offsetY
        tilt = lean.tiltDegrees
    }

    #if DEBUG
    init(sample: FakeCard) {
        id = "motion-\(sample.id)"
        title = sample.title
        text = sample.body
        lines = CardText.plain(sample.title + "\n" + sample.body)
        colorIndex = sample.colorIndex
        pinned = false
        offsetX = 0
        offsetY = 0
        tilt = sample.tilt
    }
    #endif

    var lean: NoteLean { NoteLean(offsetX: offsetX, offsetY: offsetY, tiltDegrees: tilt) }
    var accessibilityName: String {
        let name = "\(Theme.paperNames[colorIndex]) sticky\(pinned ? ", pinned" : "")\(isDone ? ", done" : ""). \(title)"
        let board = boardName.map { "\(name), board \($0)" } ?? name
        guard let reminderDate else { return board }
        return "\(board). Has a reminder, \(Self.reminderTime(reminderDate))."
    }

    /// "Fri 10 AM": the toast and VoiceOver read a reminder's time as the bar's chips do.
    static func reminderTime(_ date: Date) -> String { ReminderTimeText.short(date) }
}
