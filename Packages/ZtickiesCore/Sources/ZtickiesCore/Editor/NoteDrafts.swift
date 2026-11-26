import Foundation

/// The newest editor value must remain reachable even when a disk write fails.
/// The store remains the only file reader/writer; this is an in-memory draft overlay.
/// It also holds a new sticky until it has text, so an empty one never reaches the disk.
@MainActor
public final class NoteDrafts {
    private let store: NoteStore
    private let autosaver: Autosaver
    private var drafts: [UUID: Note] = [:]
    /// New stickies that exist only here. One leaves this set when its first save lands.
    private var unsaved: Set<UUID> = []

    public init(store: NoteStore, autosaver: Autosaver) {
        self.store = store
        self.autosaver = autosaver
    }

    public func note(_ id: UUID) -> Note? {
        let saved = store.notes[id]
        // The Done pile can expire a saved record while a copy of its last edit is still cached.
        guard saved != nil || unsaved.contains(id) else { return nil }
        return drafts[id] ?? saved
    }

    public var orderedNotes: [Note] { store.ordered(activeNotes) }

    public func orderedNotes(on board: UUID) -> [Note] {
        activeNotes.filter { store.boardID(of: $0) == board }.sorted(by: NoteStore.inOrder)
    }

    public func orderedNotes(prioritizing board: UUID?) -> [Note] {
        store.ordered(activeNotes, prioritizing: board)
    }

    /// Search shows active boards first and then completed notes by completion time across boards.
    public func searchNotes(prioritizing board: UUID?) -> [Note] {
        orderedNotes(prioritizing: board) + store.orderedDoneNotes().map { drafts[$0.id] ?? $0 }
    }

    public func tags(on board: UUID?) -> [TagCount] {
        let notes = board.map { orderedNotes(on: $0) } ?? orderedNotes
        return TagParser.list(in: notes.map(\.plainText))
    }

    private var activeNotes: [Note] {
        var active = store.notes.filter { $0.value.details.doneAt == nil }.mapValues { drafts[$0.id] ?? $0 }
        for id in unsaved where store.notes[id] == nil { active[id] = drafts[id] }
        return Array(active.values)
    }

    public func doneNotes(on board: UUID?) -> [Note] { store.doneNotes(on: board) }

    /// True while a new sticky has never been written.
    public func isUnsaved(_ id: UUID) -> Bool { unsaved.contains(id) && store.notes[id] == nil }

    /// True when the sticky has no text beyond spaces and line breaks.
    public func isBlank(_ id: UUID) -> Bool {
        note(id)?.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
    }

    /// A new sticky at the front of the unpinned ones, or at `placement` among them. Nothing is written
    /// until it has text. The rank is set here, so the first save is the sticky's only write, not a write
    /// and a move.
    @discardableResult
    public func newNote(color: NoteColor, at date: Date = Date(), placement: MoveTarget? = nil,
                        board: UUID = NoteBoard.mainID) throws -> Note {
        let id = UUID()
        let board = store.boardID(for: board)
        let (lower, upper) = neighbours(placement, on: board)
        let rank = try store.freeRank(lower, upper, avoiding: Set(drafts.values.map(\.details.rank)))
        let details = NoteDetails(id: id, color: color, created: date, rank: rank,
                                  board: board == NoteBoard.mainID ? nil : board)
        let note = try Note(id: id, rtfData: RTFCodec.encode(NSAttributedString(string: "")), details: details)
        drafts[id] = note
        unsaved.insert(id)
        return note
    }

    /// The ranks a new unpinned sticky goes between. The front of the unpinned ones when there is no
    /// placement, when the sticky named is pinned (after the last pinned one is that same front) or gone,
    /// and when the two neighbours share a rank: an old notes folder can hold such a pair, and there is no
    /// room between them.
    private func neighbours(_ placement: MoveTarget?, on board: UUID) -> (String?, String?) {
        let unpinned = orderedNotes(on: board).filter { !$0.details.pinned }
        let front: (String?, String?) = (nil, unpinned.first?.details.rank)
        guard let placement else { return front }
        let lower: String?, upper: String?
        switch placement {
        case .after(let id):
            guard let at = unpinned.firstIndex(where: { $0.id == id }) else { return front }
            lower = unpinned[at].details.rank
            upper = at + 1 < unpinned.count ? unpinned[at + 1].details.rank : nil
        case .before(let id):
            guard let at = unpinned.firstIndex(where: { $0.id == id }) else { return front }
            lower = at > 0 ? unpinned[at - 1].details.rank : nil
            upper = unpinned[at].details.rank
        }
        return lower != nil && lower == upper ? front : (lower, upper)
    }

    public func update(id: UUID, rtfData: Data) throws {
        guard let current = note(id) else { throw NoteStoreError.missingNote }
        let changed = try current.replacingRTF(rtfData)
        drafts[id] = changed
        if isUnsaved(id), isBlank(id) { autosaver.cancel(id) } else { autosaver.schedule(changed) }
    }

    /// Pin, colour and the like. Waiting text edits are written first, so their older copy of the
    /// details cannot overwrite this change afterwards.
    public func updateDetails(_ id: UUID, _ change: (inout NoteDetails) -> Void) throws {
        if isUnsaved(id), var draft = drafts[id] {
            change(&draft.details)
            drafts[id] = draft
            return
        }
        try autosaver.flush()
        guard var details = store.notes[id]?.details else { throw NoteStoreError.missingNote }
        change(&details)
        try store.saveDetails(id: id, details: details)
        prune()
    }

    public func markDone(_ id: UUID, at date: Date = Date()) throws {
        // Clear the saved draft first so the store's synchronous observers see the new completion.
        try flush()
        try store.markDone(id, at: date)
    }

    public func deleteDone(_ id: UUID) throws {
        try flush()
        try store.deleteDone(id)
    }

    public func restoreDone(_ id: UUID, at date: Date = Date()) throws {
        try flush()
        try store.restoreDone(id, avoiding: unsavedRanks, at: date)
    }

    public func undoDoneChange(_ id: UUID, to details: NoteDetails) throws {
        try flush()
        try store.undoDoneChange(id, to: details, avoiding: unsavedRanks)
    }

    private var unsavedRanks: Set<String> { Set(unsaved.compactMap { drafts[$0]?.details.rank }) }

    @discardableResult
    public func duplicate(_ id: UUID) throws -> Note {
        try autosaver.flush()
        prune()
        return try store.duplicate(id)
    }

    /// Drag to rearrange. Waiting text edits are written first, as for pin and colour.
    public func move(_ ids: [UUID], to target: MoveTarget?, leans: [UUID: NoteLean] = [:]) throws {
        try autosaver.flush()
        try store.move(ids, to: target, leans: leans)
        prune()
    }

    public func moveToBoard(_ id: UUID, board: UUID) throws {
        try autosaver.flush()
        try store.moveToBoard(id, board: board)
        prune()
    }

    public func restoreBoardMove(_ id: UUID, board: UUID?, rank: String) throws {
        try flush()
        try store.restoreBoardMove(id, board: board, rank: rank, avoiding: unsavedRanks)
    }

    /// Two stickies trade places. Waiting text edits are written first.
    public func swap(_ first: UUID, _ second: UUID, leans: [UUID: NoteLean] = [:]) throws {
        try autosaver.flush()
        try store.swap(first, second, leans: leans)
        prune()
    }

    /// "Arrange by date": My order becomes `order`. Waiting text edits are written first.
    public func arrange(_ order: [UUID], board: UUID = NoteBoard.mainID) throws {
        try autosaver.flush()
        try store.arrange(order, board: board)
        prune()
    }

    /// When the sticky's text last changed. Text that is waiting to be saved changed just now.
    public func textEdited(_ id: UUID) -> Date {
        if let draft = drafts[id], draft.rtfData != store.notes[id]?.rtfData { return Date() }
        return store.textEdited(id)
    }

    /// Drop an unwritten draft. If it already had a saved copy, that copy remains recoverable in Done.
    public func discard(_ id: UUID) throws {
        autosaver.cancel(id)
        if store.notes[id] != nil { try store.markDone(id, at: Date()) }
        drafts[id] = nil
        unsaved.remove(id)
    }

    public func flush() throws {
        try autosaver.flush()
        prune()
    }

    private func prune() {
        unsaved = unsaved.filter { store.notes[$0] == nil }
        drafts = drafts.filter { unsaved.contains($0.key) || store.notes[$0.key].map { $0.rtfData != drafts[$0.id]?.rtfData } == true }
    }
}
