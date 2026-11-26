import CoreGraphics
import Foundation

/// Points on a card as the board draws it (plan `docs/plans/2026-11-18-open-board-pointer-plan.md` R6). Board
/// coordinates: origin top-left, y down; a positive tilt turns clockwise on screen, as `rotationEffect` does.
public enum CardEdge {
    /// The centre of a card's top edge: where a dictation's drop sits on it. The card is grown by `scale` about
    /// its centre and raised by `rise` before it is turned by `tilt`, so the rise turns with the card, as the
    /// board's hover lift does.
    /// - center: the card's centre (its lean's centre in its slot, moved by the scroll).
    public static func topCentre(of center: CGPoint, side: CGFloat, tilt: Double, scale: CGFloat, rise: CGFloat)
        -> CGPoint {
        let reach = side / 2 * scale + rise
        let angle = tilt * .pi / 180
        // (0, -reach) turned by the tilt.
        return CGPoint(x: center.x + reach * CGFloat(sin(angle)), y: center.y - reach * CGFloat(cos(angle)))
    }
}
