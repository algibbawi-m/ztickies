import CoreGraphics
import Foundation

/// Drag to rearrange (SPATIAL.md 4), as rules with no drawing in them.
/// Written for a group of cards that move as one; v1 always moves a single card.
public enum Rearrange {
    /// The order while `moving` is carried with its first card at place `gap`:
    /// for each place, the index (in the order before the drag) of the card shown there.
    public static func order(count: Int, moving: [Int], gap: Int) -> [Int] {
        let rest = (0..<max(0, count)).filter { !moving.contains($0) }
        let at = min(max(0, gap), rest.count)
        return Array(rest[..<at]) + moving + Array(rest[at...])
    }

    /// The place each card takes while `moving` is carried: the inverse of `order`.
    public static func places(count: Int, moving: [Int], gap: Int) -> [Int] {
        var places = Array(repeating: 0, count: max(0, count))
        for (place, index) in order(count: count, moving: moving, gap: gap).enumerated() where places.indices.contains(index) {
            places[index] = place
        }
        return places
    }

    /// The places the group's first card may take. Pinned stickies come first, and the line between
    /// them and the rest is a wall: a drag never pins or unpins (SPATIAL.md 4.2).
    public static func range(pinned: [Bool], moving: [Int]) -> ClosedRange<Int> {
        guard let first = moving.first, pinned.indices.contains(first) else { return 0...0 }
        let side = pinned[first]
        let lower = pinned.firstIndex(of: side) ?? first
        let upper = pinned.lastIndex(of: side) ?? first
        return lower...max(lower, upper - (moving.count - 1))
    }

    // Which place a carried card is over, a gap or the middle of a card, is in DropZones.swift (SPATIAL.md 4.5).

    /// The lean a drop leaves (SPATIAL.md 4.1), within the loose-paper limits.
    /// - offset: how far from the slot's centre the card was let go, as a fraction of its side.
    /// - tilt: a share of the swing at release, plus up to `grabTilt` from how far off-centre it was held.
    ///   `grab` runs from -1 (held at the left edge) to 1 (the right edge): paper held right of its middle
    ///   hangs anticlockwise.
    /// Every card tilts (owner, Nov 11): a drop never lands flatter than the smallest tilt. It then keeps
    /// the side it leaned to, or the side it had before.
    /// `loose`: the Loose paper setting the card is drawn with. What is stored is divided by what that
    /// setting multiplies, so the card comes to rest where it was let go; the stored limits stay the same.
    public static func lean(carried: CGPoint, slot: CGRect, swing: Double, grab: Double, previousTilt: Double,
                            swingShare: Double, grabTilt: Double, loose: LoosePaper = .aLittle) -> NoteLean {
        func limited(_ value: Double, _ limit: Double) -> Double { min(limit, max(-limit, value)) }
        // With loose paper off nothing is drawn, so the lean is kept as "A little" would keep it.
        let offsetScale = loose == .off ? 1 : loose.offsetFactor
        let tiltScale = loose == .off ? 1 : loose.tiltFactor
        let side = max(1, Double(slot.width))
        let offsetX = limited(Double(carried.x - slot.midX) / side / offsetScale, PaperTilt.maximumOffset)
        let offsetY = limited(Double(carried.y - slot.midY) / max(1, Double(slot.height)) / offsetScale,
                              PaperTilt.maximumOffset)
        var tilt = limited((swing * swingShare - limited(grab, 1) * grabTilt) / tiltScale, PaperTilt.maximumDegrees)
        if abs(tilt) < PaperTilt.minimumDegrees {
            let negative = tilt == 0 ? previousTilt < 0 : tilt < 0
            tilt = negative ? -PaperTilt.minimumDegrees : PaperTilt.minimumDegrees
        }
        return NoteLean(offsetX: offsetX, offsetY: offsetY, tiltDegrees: tilt)
    }
}
