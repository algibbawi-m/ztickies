import CoreGraphics
import Foundation

/// The spread without a mouse (DESIGN.md 7.5, SPATIAL.md 4.3): where an arrow key takes the selection,
/// and where Cmd with an arrow key takes the selected card. Places are counted in reading order.
public enum GridKeys {
    public enum Arrow: Sendable, Equatable { case left, right, up, down }

    /// The place the selection goes to. With nothing selected, any arrow selects the first card.
    /// At an edge the selection stays where it is. Down from above a short last row goes to the last card.
    public static func select(from current: Int?, _ arrow: Arrow, count: Int, columns: Int,
                              rightToLeft: Bool = false) -> Int? {
        guard count > 0 else { return nil }
        guard let current, (0..<count).contains(current) else { return 0 }
        let columns = max(1, columns)
        switch step(arrow, rightToLeft) {
        case .earlier: return max(0, current - 1)
        case .later: return min(count - 1, current + 1)
        case .rowUp: return current - columns >= 0 ? current - columns : current
        case .rowDown:
            if current + columns < count { return current + columns }
            // There is a row below, but it is too short to have a card straight under this one.
            return (count - 1) / columns > current / columns ? count - 1 : current
        }
    }

    /// Select by the open board's slots when a vacancy broke the rectangular rank grid.
    public static func select(from current: Int?, _ arrow: Arrow, layout: SpreadLayout,
                              rightToLeft: Bool = false) -> Int? {
        let order = layout.readingOrder(rightToLeft: rightToLeft)
        guard let current, let place = order.firstIndex(of: current) else { return order.first }
        switch arrow {
        case .left, .right:
            let step = (arrow == .left) != rightToLeft ? -1 : 1
            let next = place + step
            return order.indices.contains(next) ? order[next] : current
        case .up, .down:
            let origin = layout.gridSlots[current]
            func distance(to index: Int) -> (CGFloat, CGFloat) {
                let slot = layout.gridSlots[index]
                let vertical = arrow == .up ? origin.midY - slot.midY : slot.midY - origin.midY
                return (vertical > 0.5 ? vertical : .infinity, abs(slot.midX - origin.midX))
            }
            guard let closest = order.min(by: { distance(to: $0) < distance(to: $1) }),
                  distance(to: closest).0.isFinite else { return current }
            return closest
        }
    }

    /// The place the card at `index` moves to: one place for left and right, one row for up and down.
    /// It stays on its own side of the line between pinned stickies and the rest. Nil: it cannot move that way.
    public static func move(from index: Int, _ arrow: Arrow, pinned: [Bool], columns: Int,
                            rightToLeft: Bool = false) -> Int? {
        guard pinned.indices.contains(index) else { return nil }
        let range = Rearrange.range(pinned: pinned, moving: [index])
        let columns = max(1, columns)
        let wanted: Int
        switch step(arrow, rightToLeft) {
        case .earlier: wanted = index - 1
        case .later: wanted = index + 1
        case .rowUp: wanted = index - columns
        case .rowDown: wanted = index + columns
        }
        // A row that would cross the wall, or run off the end, stops at the last place on this side.
        let place = min(range.upperBound, max(range.lowerBound, wanted))
        return place == index ? nil : place
    }

    private enum Step { case earlier, later, rowUp, rowDown }

    private static func step(_ arrow: Arrow, _ rightToLeft: Bool) -> Step {
        switch arrow {
        case .left: rightToLeft ? .later : .earlier
        case .right: rightToLeft ? .earlier : .later
        case .up: .rowUp
        case .down: .rowDown
        }
    }
}
