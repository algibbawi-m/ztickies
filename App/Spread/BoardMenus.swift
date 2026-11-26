import AppKit
import SwiftUI
import ZtickiesCore

/// The board menus (visual pass block 1: workspace bubbles). AppKit menus, because they must also open from the
/// peek's panel, which never takes the keyboard.
@MainActor
final class BoardMenus: NSObject {
    var state: BoardMenuState
    var action: (BoardCommand) -> Void

    init(state: BoardMenuState, action: @escaping (BoardCommand) -> Void) {
        self.state = state
        self.action = action
    }

    /// The pill's and More's menu: every board, All boards, then Make Default (for the open board), New, Edit.
    func boardMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, board) in state.boards.enumerated() {
            let row = item(board.name, command: .select(board.id))
            row.state = board.id == state.selected ? .on : .off
            if index < 9 { hint(row, String(index + 1)) }
            menu.addItem(row)
        }
        let all = item("All boards", command: .select(nil))
        all.state = state.selected == nil ? .on : .off
        hint(all, "0")
        menu.addItem(all)
        menu.addItem(.separator())
        let open = state.selected.flatMap { id in state.boards.first { $0.id == id } }
        let defaults = item("Make Default", command: open.map { .makeDefault($0.id) })
        defaults.isEnabled = open != nil && open?.id != state.boards.first?.id
        menu.addItem(defaults)
        menu.addItem(item("New Board…", command: .new))
        menu.addItem(item("Edit Boards…", command: .edit))
        return menu
    }

    /// A right-click, or a click on the open pill: on a board, Make Default for that board, then New and Edit;
    /// on All, More or New Board, New and Edit.
    func contextMenu(for item: BoardBubbleLayout.Item) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if case .board(let index) = item, state.boards.indices.contains(index) {
            let board = state.boards[index]
            let defaults = self.item("Make Default", command: .makeDefault(board.id))
            defaults.isEnabled = index != 0
            menu.addItem(defaults)
            menu.addItem(.separator())
        }
        menu.addItem(self.item("New Board…", command: .new))
        menu.addItem(self.item("Edit Boards…", command: .edit))
        return menu
    }

    /// The key that picks this row in the spread, shown on the row.
    private func hint(_ row: NSMenuItem, _ key: String) {
        row.keyEquivalent = key
        row.keyEquivalentModifierMask = .command
    }

    private func item(_ title: String, command: BoardCommand?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = command
        return item
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let command = item.representedObject as? BoardCommand else { return }
        action(command)
    }
}

/// The click target over one bubble: a transparent AppKit button, so a click works in the peek's non-key panel
/// and a right-click opens that bubble's menu. SwiftUI draws the bubble under it.
struct BoardBubbleHit: NSViewRepresentable {
    struct Speech: Equatable {
        var label: String
        var value: String?
        var hint: String?
        var selected = false
        var tip: String?
    }

    let item: BoardBubbleLayout.Item
    let state: BoardMenuState
    /// A click opens this item's own menu instead of choosing it: the toolbar's open pill.
    let opensMenu: Bool
    let speech: Speech
    let action: (BoardCommand) -> Void
    var tracking: (Bool) -> Void = { _ in }
    let pressed: (Bool) -> Void
    /// Nil where the bubble has no hover (the peek: a hover there must never be tracked by SwiftUI, nor matter).
    var hovered: ((Bool) -> Void)?

    func makeNSView(context: Context) -> BoardBubbleButton {
        let button = BoardBubbleButton(menus: BoardMenus(state: state, action: action))
        update(button)
        return button
    }

    func updateNSView(_ button: BoardBubbleButton, context: Context) { update(button) }

    private func update(_ button: BoardBubbleButton) {
        button.menus.state = state
        button.menus.action = action
        button.item = item
        button.opensMenu = opensMenu
        button.tracking = tracking
        button.pressed = pressed
        button.hovered = hovered
        button.setAccessibilityLabel(speech.label)
        button.setAccessibilityValue(speech.value)
        button.setAccessibilityHelp(speech.hint)
        button.setAccessibilitySelected(speech.selected)
        button.toolTip = speech.tip
    }
}

@MainActor
final class BoardBubbleButton: NSButton {
    let menus: BoardMenus
    var item = BoardBubbleLayout.Item.all
    var opensMenu = false
    var tracking: (Bool) -> Void = { _ in }
    var pressed: (Bool) -> Void = { _ in }
    var hovered: ((Bool) -> Void)? {
        didSet { if (hovered == nil) != (oldValue == nil) { updateTrackingAreas() } }
    }
    private var hoverArea: NSTrackingArea?

    init(menus: BoardMenus) {
        self.menus = menus
        super.init(frame: .zero)
        title = ""
        isBordered = false
        isTransparent = true // SwiftUI draws the bubble; this only takes the click.
        refusesFirstResponder = true // A bubble never takes the keyboard, in the peek above all.
        focusRingType = .none
        setButtonType(.momentaryChange)
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The first click in the peek's panel, which is never key, must act, not only bring the window forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed(true)
        super.mouseDown(with: event)
        pressed(false)
    }

    @objc private func clicked() {
        pressed(false)
        if opensMenu { openOwnMenu() } else { choose() }
    }

    private func choose() {
        switch item {
        case .board(let index):
            guard menus.state.boards.indices.contains(index) else { return }
            menus.action(.select(menus.state.boards[index].id))
        case .all: menus.action(.select(nil))
        case .more: openBoardMenu()
        case .add: menus.action(.new)
        }
    }

    /// The board menu opens under the bubble.
    private func openBoardMenu() {
        let menu = menus.boardMenu()
        tracking(true)
        defer { tracking(false) }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: isFlipped ? bounds.maxY : bounds.minY), in: self)
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = menus.contextMenu(for: item)
        tracking(true)
        defer { tracking(false) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        openOwnMenu()
        return true
    }

    /// This item's own menu opens under the bubble: the open pill's click, and VoiceOver's Show Menu.
    private func openOwnMenu() {
        let menu = menus.contextMenu(for: item)
        tracking(true)
        defer { tracking(false) }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: isFlipped ? bounds.maxY : bounds.minY), in: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = nil
        guard hovered != nil else { return }
        // Active always: the shoe's window is key, but the hover must not depend on which app is in front.
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovered?(true) }
    override func mouseExited(with event: NSEvent) { hovered?(false) }

    #if DEBUG
    /// The menus a person's click and right-click would open, for the on-screen checks.
    var checkBoardMenu: NSMenu { menus.boardMenu() }
    var checkContextMenu: NSMenu { menus.contextMenu(for: item) }
    #endif
}

/// The shoe's strip, measured once per board change in AppKit (visual pass block 1).
struct BoardStripMetrics: Equatable {
    /// The open item's pill, and the room its name gets in it.
    var pillWidth: CGFloat = Theme.bubble
    var nameWidth: CGFloat = 0
    /// The bubbles, the divider after them and the spacing on each side of it.
    var room: CGFloat = 0
    /// The shoe's items in order, and each one's centre from the strip's leading edge (visual pass block 1:
    /// switching workspaces): where a card moved to another board flies.
    var items: [BoardBubbleLayout.Item] = []
    var centres: [CGFloat] = []

    /// How far from the strip's leading edge this item's centre is; nil when it has no bubble.
    func centre(of item: BoardBubbleLayout.Item) -> CGFloat? {
        items.firstIndex(of: item).flatMap { centres.indices.contains($0) ? centres[$0] : nil }
    }

    static func measure(_ menu: BoardMenuState?) -> BoardStripMetrics {
        guard let menu else { return BoardStripMetrics() }
        let font = NSFont.systemFont(ofSize: Theme.bubblePillFont, weight: .semibold)
        let name = min(Theme.bubblePillNameMax, ceil((menu.name as NSString).size(withAttributes: [.font: font]).width))
        let pill = 2 * Theme.bubblePillPadding + name
        let items = menu.shoeItems
        let widths = items.map { menu.isOpen($0) ? pill : Theme.bubble }
        let bubbles = widths.reduce(0, +) + CGFloat(max(0, items.count - 1)) * Theme.bubbleGap
        return BoardStripMetrics(pillWidth: pill, nameWidth: name,
                                 room: bubbles + 2 * Theme.shoeControlSpacing + Theme.bubbleDividerWidth,
                                 items: items, centres: BoardBubbleLayout.centres(widths: widths, gap: Theme.bubbleGap))
    }
}

extension BoardMenuState {
    var selectedIndex: Int? { selected.flatMap { id in boards.firstIndex { $0.id == id } } }

    var shoeItems: [BoardBubbleLayout.Item] {
        BoardBubbleLayout.items(count: boards.count, selected: selectedIndex, capacity: Theme.bubbleShoeCapacity,
                                add: true)
    }

    var peekItems: [BoardBubbleLayout.Item] {
        BoardBubbleLayout.items(count: boards.count, selected: selectedIndex, capacity: Theme.bubblePeekCapacity)
    }

    /// The peek shows no board control with one board.
    var showsPeekBubbles: Bool { boards.count > 1 }

    /// The item for the board that is open, or All boards while that is open.
    func isOpen(_ item: BoardBubbleLayout.Item) -> Bool {
        switch item {
        case .board(let index): selected != nil && index == selectedIndex
        case .all: selected == nil
        case .more, .add: false
        }
    }

    func name(of item: BoardBubbleLayout.Item) -> String {
        switch item {
        case .board(let index): boards.indices.contains(index) ? boards[index].name : ""
        case .all: "All boards"
        case .more: "More boards"
        case .add: "New Board"
        }
    }

    /// What a person hears and reads on a bubble. `shortcuts`: the toolbar names Command-1…9 and Command-0.
    func speech(for item: BoardBubbleLayout.Item, shortcuts: Bool) -> BoardBubbleHit.Speech {
        let name = name(of: item)
        switch item {
        case .board(let index):
            let value = "Board \(index + 1) of \(boards.count)"
            if isOpen(item) && shortcuts {
                return .init(label: "Board: \(name)", value: value, hint: "Opens this board's options",
                             selected: true, tip: "\(name): board options")
            }
            let tip = shortcuts && index < 9 ? "\(name) (⌘\(index + 1))" : name
            return .init(label: name, value: value, selected: isOpen(item), tip: tip)
        case .all:
            if isOpen(item) && shortcuts {
                return .init(label: "Board: \(name)", hint: "Opens the board options", selected: true,
                             tip: "\(name): board options")
            }
            return .init(label: name, selected: isOpen(item), tip: shortcuts ? "\(name) (⌘0)" : name)
        case .more:
            return .init(label: name, hint: "Opens the board menu", tip: name)
        case .add:
            return .init(label: name, hint: "Names a new board", tip: name)
        }
    }
}
