import CoreGraphics
import Foundation

/// Which board bubbles show in a row with room for `capacity` items (visual pass block 1: workspace bubbles).
/// The toolbar has room for 6, the peek for 4.
public enum BoardBubbleLayout {
    public enum Item: Equatable, Hashable, Sendable {
        /// The board at this index in the boards' order.
        case board(Int)
        /// "All boards".
        case all
        /// Opens the board menu for the boards that have no bubble.
        case more
        /// Starts a new board. The toolbar's row ends with it; the peek has none.
        case add
    }

    /// `selected` is the open board's index, or nil while "All boards" is open.
    /// One board: only it. Boards that fit: each in order, then All. More than fit: the first `capacity − 1`,
    /// with the open board in the last of those slots when it would be hidden, then All and More.
    /// `add`: the row ends with the New Board bubble, which takes none of the `capacity`. No boards: no row.
    public static func items(count: Int, selected: Int?, capacity: Int, add: Bool = false) -> [Item] {
        guard count > 0 else { return [] }
        return boards(count: count, selected: selected, capacity: capacity) + (add ? [.add] : [])
    }

    private static func boards(count: Int, selected: Int?, capacity: Int) -> [Item] {
        guard count > 1 else { return [.board(0)] }
        guard count > capacity else { return (0..<count).map { .board($0) } + [.all] }
        let slots = max(1, capacity - 1)
        var boards = (0..<slots).map { Item.board($0) }
        if let selected, selected >= slots, selected < count { boards[slots - 1] = .board(selected) }
        return boards + [.all, .more]
    }

    /// Where a card moved to the board at `board` flies (visual pass block 1: switching workspaces): that board's
    /// bubble, or More when the board has none. Nil when neither shows.
    public static func target(forBoard board: Int, in items: [Item]) -> Item? {
        if items.contains(.board(board)) { return .board(board) }
        return items.contains(.more) ? .more : nil
    }

    /// Each item's centre, measured from the leading edge of a row of items this wide, `gap` apart.
    public static func centres(widths: [CGFloat], gap: CGFloat) -> [CGFloat] {
        var leading: CGFloat = 0
        return widths.map { width in
            defer { leading += width + gap }
            return leading + width / 2
        }
    }

    /// The first character of a board's name, uppercased, for its bubble. A name with no character shows "•".
    public static func letter(for name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first else { return "•" }
        return String(first).uppercased()
    }
}
