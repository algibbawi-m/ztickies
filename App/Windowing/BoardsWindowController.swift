import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ZtickiesCore

@MainActor
final class BoardsWindowController {
    private let panel: NSPanel
    private let model: BoardsEditorModel

    init(navigation: BoardNavigation, changed: @escaping () -> Void) {
        model = BoardsEditorModel(navigation: navigation, changed: changed)
        panel = NSPanel(contentRect: CGRect(origin: .zero, size: CGSize(width: Theme.boardsEditorWidth,
                                                                       height: Theme.boardsEditorHeight)),
                        styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Edit Boards"
        panel.isReleasedWhenClosed = false
        // The editor belongs above the spread, including a spread over a full-screen app.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: BoardsEditorView(model: model))
    }

    func show() {
        model.reload()
        if !panel.isVisible { panel.center() }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel.orderOut(nil) }

    #if DEBUG
    func checkDelete(_ id: UUID) { model.delete(id) { _, _ in true } }
    func checkUndoDelete() { model.undoDelete() }
    /// The stills photograph the window's content, as the film does every window: drawn, but transparent and
    /// taking no click. It is never made key and the app is not brought forward.
    func checkStillPanel() -> NSWindow {
        model.reload()
        if !panel.isVisible { panel.center() }
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        return panel
    }
    func checkEndStill() {
        panel.orderOut(nil)
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false // A shown editor takes clicks again.
    }
    #endif
}

@MainActor @Observable
private final class BoardsEditorModel {
    private let navigation: BoardNavigation
    private let changed: () -> Void
    private(set) var boards: [NoteBoard] = []
    private(set) var deleted: UUID?
    private var undoTimer: Task<Void, Never>?

    init(navigation: BoardNavigation, changed: @escaping () -> Void) {
        self.navigation = navigation
        self.changed = changed
        reload()
    }

    func reload() { boards = navigation.store.orderedBoards }

    func rename(_ id: UUID, to name: String) {
        guard let board = boards.first(where: { $0.id == id }) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != board.name else { return }
        write { try navigation.store.updateBoard(id) { $0.name = name } }
    }

    func recolor(_ id: UUID, to color: NoteColor) {
        guard boards.first(where: { $0.id == id })?.color != color else { return }
        write { try navigation.store.updateBoard(id) { $0.color = color } }
    }

    func move(_ id: UUID, over other: UUID) {
        guard let from = boards.firstIndex(where: { $0.id == id }),
              let to = boards.firstIndex(where: { $0.id == other }), from != to else { return }
        write { try navigation.store.moveBoard(id, to: from < to ? .after(other) : .before(other)) }
    }

    func move(_ id: UUID, by offset: Int) {
        guard let index = boards.firstIndex(where: { $0.id == id }), boards.indices.contains(index + offset) else { return }
        move(id, over: boards[index + offset].id)
    }

    func delete(_ id: UUID, confirmation: ((NoteBoard, Int) -> Bool)? = nil) {
        guard id != NoteBoard.mainID, let board = boards.first(where: { $0.id == id }) else { return }
        let count = navigation.store.orderedNotes(on: id).count + navigation.store.doneNotes(on: id).count
        guard count == 0 || (confirmation ?? confirm)(board, count) else { return }
        write {
            try navigation.store.deleteBoard(id)
            navigation.boardDeleted(id)
            deleted = id
            undoTimer?.cancel()
            undoTimer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(Motion.undoToast)) } catch { return }
                self?.deleted = nil
            }
        }
    }

    func undoDelete() {
        guard let id = deleted else { return }
        write {
            try navigation.store.restoreBoard(id)
            undoTimer?.cancel()
            deleted = nil
        }
    }

    private func write(_ operation: () throws -> Void) {
        do {
            try operation()
            reload()
            changed()
        } catch { NSApp.presentError(error) }
    }

    private func confirm(_ board: NoteBoard, _ count: Int) -> Bool {
        let alert = NSAlert()
        let stickies = count == 1 ? "Its sticky moves" : "Its \(count) stickies move"
        alert.messageText = "Delete “\(board.name)”?"
        alert.informativeText = "\(stickies) to \(navigation.store.orderedBoards.first(where: { $0.id == NoteBoard.mainID })?.name ?? "Main")."
        alert.addButton(withTitle: "Delete Board")
        alert.addButton(withTitle: "Cancel")
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        // The alert follows the editor above full-screen apps.
        alert.window.collectionBehavior.insert(.fullScreenAuxiliary)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

private struct BoardsEditorView: View {
    let model: BoardsEditorModel
    private static let boardDrag = UTType(exportedAs: "org.ztickies.board-reorder")

    var body: some View {
        VStack {
            List(model.boards) { board in
                BoardEditorRow(board: board, model: model)
                    .onDrag {
                        let item = NSItemProvider()
                        let data = Data(board.id.uuidString.utf8)
                        item.registerDataRepresentation(forTypeIdentifier: Self.boardDrag.identifier,
                                                        visibility: .ownProcess) { complete in
                            complete(data, nil)
                            return nil
                        }
                        return item
                    }
                    .onDrop(of: [Self.boardDrag], isTargeted: nil) { providers in
                        guard let item = providers.first else { return false }
                        _ = item.loadDataRepresentation(forTypeIdentifier: Self.boardDrag.identifier) { data, _ in
                            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
                            Task { @MainActor in model.move(id, over: board.id) }
                        }
                        return true
                    }
                    .accessibilityAction(named: "Move earlier") { model.move(board.id, by: -1) }
                    .accessibilityAction(named: "Move later") { model.move(board.id, by: 1) }
            }
            if model.deleted != nil {
                HStack {
                    Text("Board deleted")
                    Button("Undo") { model.undoDelete() }
                        .accessibilityLabel("Undo board deletion")
                }
                .padding(.bottom, Theme.settingsPadding)
            }
        }
    }
}

private struct BoardEditorRow: View {
    let board: NoteBoard
    let model: BoardsEditorModel
    @State private var name = ""
    @FocusState private var editing: Bool

    var body: some View {
        HStack {
            BoardLetterBubble(name: board.name)
            TextField("Name", text: $name)
                .focused($editing)
                .onSubmit(commit)
                .onChange(of: editing) { _, active in
                    if !active { commit() }
                }
                .onAppear { name = board.name }
                .onChange(of: board.name) { _, value in name = value }
                .accessibilityLabel("Name of \(board.name)")
                // The divider under the row starts where the name's words do, not under the bubble (visual pass,
                // design review). The field draws its words from its own leading edge.
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            TintSwatches(board: board.name, selected: board.color) { model.recolor(board.id, to: $0) }
            // Main cannot be deleted: its row keeps the glyph's room, so every row's swatches line up.
            Button { model.delete(board.id) } label: {
                Image(systemName: "trash")
                    .font(.system(size: Theme.boardDeleteGlyph))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            // Each row's control names its board: VoiceOver reads a control alone, not its row (final review, Nov 25).
            .accessibilityLabel("Delete \(board.name)")
            .help("Delete board")
            .opacity(board.id == NoteBoard.mainID ? 0 : 1)
            .disabled(board.id == NoteBoard.mainID)
            .accessibilityHidden(board.id == NoteBoard.mainID)
        }
        // ...and runs to the row's trailing inset, where the row's last control ends.
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
    }

    private func commit() {
        model.rename(board.id, to: name)
        name = model.boards.first(where: { $0.id == board.id })?.name ?? board.name
    }
}

/// A board's glass tint, as seven round swatches in the colours' own order. Stone has no tint: a hollow circle.
private struct TintSwatches: View {
    /// The board's name, for VoiceOver: "Glass tint of Work".
    let board: String
    let selected: NoteColor
    let pick: (NoteColor) -> Void

    var body: some View {
        HStack(spacing: Theme.boardSwatchGap) {
            ForEach(NoteColor.allCases, id: \.self) { color in
                Button { pick(color) } label: { swatch(color) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.rawValue.capitalized)
                    .accessibilityAddTraits(color == selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Glass tint of \(board)")
        .help("Glass tint")
    }

    private func swatch(_ color: NoteColor) -> some View {
        ZStack {
            if let tint = Theme.boardTint(color) {
                Circle().fill(tint)
            } else {
                Circle().strokeBorder(Color.primary.opacity(Theme.boardSwatchStoneOpacity),
                                      lineWidth: Theme.boardSwatchStoneStroke)
            }
        }
        .frame(width: Theme.boardSwatch, height: Theme.boardSwatch)
        .overlay {
            // The chosen tint: a ring just outside the swatch.
            if color == selected {
                Circle()
                    .strokeBorder(Color.primary.opacity(Theme.boardSwatchRingOpacity), lineWidth: Theme.boardSwatchRingWidth)
                    .padding(-(Theme.boardSwatchRingOffset + Theme.boardSwatchRingWidth))
            }
        }
        .contentShape(Circle())
    }
}
