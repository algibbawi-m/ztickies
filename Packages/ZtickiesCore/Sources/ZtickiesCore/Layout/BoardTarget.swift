import CoreGraphics
import Foundation

/// Where a dictation's words go when it starts with the board open (design 1, plan R1 and R2). Decided once,
/// at the hold, from AppKit's pointer place, never from SwiftUI hover. Every frame is in the board's own
/// coordinates: origin top-left, y down.
public enum BoardTarget {
    public enum Kind: Equatable, Sendable {
        /// A sticky is open in Focus: the words go in at its caret.
        case caret
        /// Onto the end of the card at this index of the cards passed in.
        case card(Int)
        /// A new sticky at the front, as + makes it.
        case toolbar
        /// A new sticky that takes its place in the grid. The point is the pointer, in board coordinates.
        case glass(CGPoint)
        /// The pointer is on another screen, or off the board: the closed case.
        case elsewhere
    }

    /// One card as it rests in the grid (the lift of a hovered card is not counted).
    public struct Card: Equatable, Sendable {
        /// The card's slot in the grid's own coordinates (before the scroll). Its size is the card's side.
        public var slot: CGRect
        /// The lean centre (`NoteLean.center(in:)`), in the grid's own coordinates.
        public var center: CGPoint
        /// The card's tilt in degrees. Positive turns it clockwise on the screen, as `rotationEffect` does.
        public var tilt: Double

        public init(slot: CGRect, center: CGPoint, tilt: Double) {
            self.slot = slot
            self.center = center
            self.tilt = tilt
        }

        /// Whether a board point is on this card's paper: the slot-sized square at the lean centre, moved up
        /// by the scroll and turned by the tilt. The point is turned back into the card's own upright frame.
        func contains(_ point: CGPoint, scroll: CGFloat) -> Bool {
            let dx = point.x - center.x, dy = point.y - (center.y - scroll)
            let angle = tilt * .pi / 180, cosine = cos(angle), sine = sin(angle)
            let local = CGPoint(x: dx * cosine + dy * sine, y: -dx * sine + dy * cosine)
            return CGRect(x: -slot.width / 2, y: -slot.height / 2, width: slot.width, height: slot.height)
                .contains(local)
        }
    }

    /// The order is R2's: Focus, then off the board, then the toast, the toolbar, the cards from the front
    /// one back, and the glass. A nil pointer means the pointer is on another screen. Rectangles hold their
    /// first edge and not their last, as `CGRect.contains` does.
    public static func decide(pointer: CGPoint?, board: CGRect, cards: [Card], scroll: CGFloat, toolbar: CGRect,
                              toast: CGRect?, focusOpen: Bool) -> Kind {
        if focusOpen { return .caret }
        guard let pointer, board.contains(pointer) else { return .elsewhere }
        if let toast, toast.contains(pointer) { return .glass(pointer) }
        if toolbar.contains(pointer) { return .toolbar }
        // The last card drawn is in front, so it wins where two overlap.
        if let index = cards.indices.last(where: { cards[$0].contains(pointer, scroll: scroll) }) {
            return .card(index)
        }
        return .glass(pointer)
    }
}
