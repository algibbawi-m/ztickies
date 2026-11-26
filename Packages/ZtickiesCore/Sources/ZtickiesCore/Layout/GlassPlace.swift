import CoreGraphics
import Foundation

/// The place a new sticky takes when it is spoken onto the glass between the cards (design 3). The board
/// is cut into middles and gaps as for a carry (`DropZones`), but the glass has no trade: a middle gives the
/// place of its nearer gap.
public enum GlassPlace {
    /// A point on the board, in the grid's own coordinates. The grid is drawn moved up by the scroll, so
    /// the point under the pointer lies that much lower in the grid.
    public static func content(of board: CGPoint, scroll: CGFloat) -> CGPoint {
        CGPoint(x: board.x, y: board.y + scroll)
    }

    /// The place in the order of the cards shown, from 0 (the front) to the count (after the last). It is
    /// never in front of the pinned cards. `middle` is the carry's middle, as a fraction of a card's side.
    public static func index(at content: CGPoint, slots: [CGRect], pinned: Int, middle: CGFloat) -> Int {
        let place: Int
        switch DropZones(slots: slots, middle: middle).zone(at: content) {
        case .gap(let card): place = card
        case .middle(let card, let after): place = after ? card + 1 : card
        case nil: place = 0
        }
        return min(max(place, pinned), slots.count)
    }

    /// The place as a target for `NoteDrafts.newNote`: after the card before it, or before the first card
    /// for place 0. With pinned cards, place `pinned` is after the last pinned one, which `newNote` reads as
    /// the front of the unpinned ones. Nil on an empty board.
    public static func target(for index: Int, ids: [UUID]) -> MoveTarget? {
        guard !ids.isEmpty else { return nil }
        if index <= 0 { return .before(ids[0]) }
        return .after(ids[min(index, ids.count) - 1])
    }

    /// Use the visible neighbours of the gap as rank anchors even if their slots were kept during an insertion.
    public static func target(at content: CGPoint, slots: [CGRect], readingOrder order: [Int], ids: [UUID],
                              pinned: Int, middle: CGFloat) -> MoveTarget? {
        guard slots.count == ids.count, !order.isEmpty else { return nil }
        let place = index(at: content, slots: order.map { slots[$0] }, pinned: 0, middle: middle)
        if place == 0, order[0] >= pinned { return .before(ids[order[0]]) }
        if place > 0, order[place - 1] >= pinned { return .after(ids[order[place - 1]]) }
        return target(for: pinned, ids: ids)
    }
}
