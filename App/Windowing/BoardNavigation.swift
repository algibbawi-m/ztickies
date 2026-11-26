import Foundation
import ZtickiesCore

enum BoardCommand {
    case select(UUID?)
    case makeDefault(UUID)
    case new
    case edit
}

struct BoardMenuState: Equatable {
    let boards: [NoteBoard]
    let selected: UUID?

    var name: String {
        guard let selected else { return "All boards" }
        return boards.first(where: { $0.id == selected })?.name ?? "Main"
    }
}

@MainActor
final class BoardNavigation {
    let store: NoteStore
    private var showsAll = false
    private var openBoard: UUID?

    init(store: NoteStore) {
        self.store = store
    }

    private var first: UUID { store.orderedBoards.first?.id ?? NoteBoard.mainID }

    var destination: UUID { openBoard ?? first }

    var selection: UUID? { showsAll ? nil : destination }

    var arrangement: NoteArrangement {
        get { Preferences.arrangement(on: selection) }
        set { Preferences.setArrangement(newValue, on: selection) }
    }

    var menu: BoardMenuState { BoardMenuState(boards: store.orderedBoards, selected: selection) }

    func select(_ id: UUID?) {
        if let id, store.orderedBoards.contains(where: { $0.id == id }) {
            openBoard = id
            showsAll = false
        } else if id == nil {
            showsAll = true
        }
    }

    func makeDefault(_ id: UUID) throws {
        guard id != first else { return }
        try store.moveBoard(id, to: .before(first))
    }

    func boardDeleted(_ id: UUID) {
        if openBoard == id { openBoard = NoteBoard.mainID }
    }

    func open() {
        if openBoard == nil { openBoard = first }
    }

    func close() {
        openBoard = nil
        showsAll = false
    }

    /// Scope an ordinary opening to one board. Search includes every board, with the current board first.
    func ordered(_ drafts: NoteDrafts, searching: Bool) -> [Note] {
        let notes = if searching { drafts.searchNotes(prioritizing: selection) }
            else if let selection { drafts.orderedNotes(on: selection) }
            else { drafts.orderedNotes }
        let arrangement = self.arrangement
        guard arrangement.isDateView else { return notes }
        let active = notes.prefix { $0.details.doneAt == nil }
        let groups = Dictionary(grouping: active, by: store.boardID(of:))
        var seen: Set<UUID> = []
        let order = active.map(store.boardID(of:)).filter { seen.insert($0).inserted }
        let arranged = order.flatMap { arrangement.arranged(groups[$0, default: []], textEdited: drafts.textEdited) }
        return arranged + notes.dropFirst(active.count)
    }

    func cards(_ notes: [Note], searching: Bool, showPositions: Bool = true) -> [SpreadCard] {
        let names = Dictionary(uniqueKeysWithValues: store.orderedBoards.map { ($0.id, $0.name) })
        let selected = selection
        let positions = if let selected, showPositions, !searching, !arrangement.isDateView {
            Preferences.boardPositions[selected] ?? [:]
        } else { [UUID: BoardPosition]() }
        return notes.map { note in
            let board = store.boardID(of: note)
            let label = (searching || selected == nil) && board != selected ? names[board] : nil
            var card = SpreadCard(note: note, boardID: board, boardName: label)
            if !card.isDone { card.boardPosition = positions[note.id] }
            return card
        }
    }
}
