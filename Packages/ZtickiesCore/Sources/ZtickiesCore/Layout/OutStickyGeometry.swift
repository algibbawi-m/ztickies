import CoreGraphics
import Foundation

/// The sizes an out sticky is laid out from (`Theme.outStickyMetrics`; design 5.1).
public struct OutStickyMetrics: Sendable, Equatable {
    public var width, padding, line: CGFloat
    public var lines: Int
    public var dropSize, dropGap, aboveGap, margin, topGap, footHeight, hintGap, hintHeight: CGFloat
    public var awayHalfWidth, awayDepth, room, radiusShare, radiusLow, radiusHigh: CGFloat
    /// The bead's carry shape (`DESIGN.md` 5, the gather shape), where a flight up ends.
    public var beadWidth, beadHeight: CGFloat

    public init(width: CGFloat, padding: CGFloat, line: CGFloat, lines: Int, dropSize: CGFloat, dropGap: CGFloat,
                aboveGap: CGFloat, margin: CGFloat, topGap: CGFloat, footHeight: CGFloat, hintGap: CGFloat,
                hintHeight: CGFloat, awayHalfWidth: CGFloat, awayDepth: CGFloat, room: CGFloat, radiusShare: CGFloat,
                radiusLow: CGFloat, radiusHigh: CGFloat, beadWidth: CGFloat, beadHeight: CGFloat) {
        self.width = width
        self.padding = padding
        self.line = line
        self.lines = lines
        self.dropSize = dropSize
        self.dropGap = dropGap
        self.aboveGap = aboveGap
        self.margin = margin
        self.topGap = topGap
        self.footHeight = footHeight
        self.hintGap = hintGap
        self.hintHeight = hintHeight
        self.awayHalfWidth = awayHalfWidth
        self.awayDepth = awayDepth
        self.room = room
        self.radiusShare = radiusShare
        self.radiusLow = radiusLow
        self.radiusHigh = radiusHigh
        self.beadWidth = beadWidth
        self.beadHeight = beadHeight
    }
}

/// Where a dictated sticky that stays out sits (design 4.1 and 5.1): under the pointer, never on it; slid in from
/// the sides; above the pointer when there is no room below; never above T + 8. Global AppKit points (y up), as
/// `ListeningGeometry`. `topInset` is T (`ScreenResolver.topInset(of:)`).
public enum OutStickyGeometry {
    public enum Growth: String, Codable, Sendable { case down, up }

    /// Where the paper hangs. `edgeY` is the paper's top when it grows down and its bottom, above its foot, when it
    /// grows up; `maxHeight` is the tallest the paper with its foot may be there. The foot always comes below.
    public struct Placement: Sendable, Equatable {
        public var centreX: CGFloat
        public var edgeY: CGFloat
        public var grows: Growth
        public var maxHeight: CGFloat

        public init(centreX: CGFloat, edgeY: CGFloat, grows: Growth, maxHeight: CGFloat) {
            self.centreX = centreX
            self.edgeY = edgeY
            self.grows = grows
            self.maxHeight = maxHeight
        }
    }

    /// One to `lines` lines of words with the padding above and below; the foot adds its line.
    public static func paperHeight(lines: Int, foot: Bool = false, metrics m: OutStickyMetrics) -> CGFloat {
        let shown = min(max(lines, 1), m.lines)
        return CGFloat(shown) * m.line + 2 * m.padding + (foot ? m.footHeight : 0)
    }

    /// The tallest paper with its foot.
    static func tallest(_ m: OutStickyMetrics) -> CGFloat { paperHeight(lines: m.lines, foot: true, metrics: m) }

    public static func radius(height: CGFloat, metrics m: OutStickyMetrics) -> CGFloat {
        min(m.radiusHigh, max(m.radiusLow, height * m.radiusShare))
    }

    /// A of `DESIGN.md` 1: the top middle of the screen, under the notch where there is one.
    public static func anchor(screen: CGRect, notchInset: CGFloat) -> CGPoint {
        CGPoint(x: screen.midX, y: screen.maxY - notchInset)
    }

    /// The highest the paper's top may be: the drop, centred on that edge, keeps its top at T + 8.
    static func paperTopLimit(screen: CGRect, topInset: CGFloat, _ m: OutStickyMetrics) -> CGFloat {
        screen.maxY - topInset - m.topGap - m.dropSize / 2
    }

    public static func birth(tip: CGPoint, screen: CGRect, visible: CGRect, topInset: CGFloat,
                             metrics m: OutStickyMetrics) -> Placement {
        let half = m.width / 2
        let centreX = min(max(tip.x, visible.minX + m.margin + half), visible.maxX - m.margin - half)
        let topLimit = paperTopLimit(screen: screen, topInset: topInset, m)
        // Down: the drop's top `dropGap` under the tip, so the paper's top half a drop lower; pushed down under T + 8.
        let downTop = min(tip.y - m.dropGap - m.dropSize / 2, topLimit)
        let downRoom = downTop - (visible.minY + m.margin)
        // Up: the paper's bottom `aboveGap` over the tip, and high enough that its foot, which comes below that
        // bottom, keeps the margin over the visible area's bottom (the Dock); its top may reach the T + 8 limit.
        let upBottom = max(tip.y + m.aboveGap, visible.minY + m.margin + m.footHeight)
        let upRoom = topLimit - (upBottom - m.footHeight)
        let full = tallest(m)
        let down = Placement(centreX: centreX, edgeY: downTop, grows: .down, maxHeight: full)
        let up = Placement(centreX: centreX, edgeY: upBottom, grows: .up, maxHeight: full)
        if downRoom >= full { return down }
        if upRoom >= full { return up }
        // Neither side holds 13 lines and the foot: the side with more room, cut to it (planner's call 11).
        var cut = downRoom >= upRoom ? down : up
        cut.maxHeight = max(0, max(downRoom, upRoom))
        return cut
    }

    /// Place kept paper against a card's top edge, with room for at least the first line and the foot.
    public static func keptAtCard(_ card: CGRect, visible: CGRect, metrics m: OutStickyMetrics) -> Placement {
        let half = m.width / 2
        let left = visible.minX + m.margin + half
        let right = visible.maxX - m.margin - half
        let x = left <= right ? min(max(card.midX, left), right) : visible.midX
        let bottom = visible.minY + m.margin
        let highest = visible.maxY - m.margin
        let lowest = min(highest, bottom + paperHeight(lines: 1, foot: true, metrics: m))
        let edge = min(max(card.maxY, lowest), highest)
        return Placement(centreX: x, edgeY: edge, grows: .down, maxHeight: min(tallest(m), max(0, edge - bottom)))
    }

    /// Position the body under the release point, leaving room below it to reveal the foot.
    public static func centredKeptFrame(at centre: CGPoint, height: CGFloat, visible: CGRect,
                                       metrics m: OutStickyMetrics) -> CGRect {
        let height = min(height, max(0, visible.height - 2 * m.margin - m.footHeight))
        let left = visible.minX + m.margin
        let right = visible.maxX - m.margin - m.width
        let x = left <= right ? min(max(centre.x - m.width / 2, left), right) : visible.midX - m.width / 2
        let bottom = visible.minY + m.margin + m.footHeight
        let top = max(bottom, visible.maxY - m.margin - height)
        let y = min(max(centre.y - height / 2, bottom), top)
        return CGRect(x: x, y: y, width: m.width, height: height)
    }

    /// Restore the paper's original edge so a saved sticky can continue growing in the same direction.
    public static func keptAtFrame(_ frame: CGRect, growth: Growth, visible: CGRect, metrics m: OutStickyMetrics) -> Placement {
        let edge = growth == .down ? frame.maxY : frame.minY
        let room = growth == .down ? edge - visible.minY - m.margin : visible.maxY - m.margin - edge + m.footHeight
        return Placement(centreX: frame.midX, edgeY: edge, grows: growth,
                         maxHeight: min(tallest(m), max(frame.height + m.footHeight, room)))
    }

    /// The paper at `height`, without its foot, never taller than the placement allows less the foot's line.
    public static func paperFrame(_ p: Placement, height: CGFloat, metrics m: OutStickyMetrics) -> CGRect {
        let h = min(max(0, height), max(0, p.maxHeight - m.footHeight))
        let y = p.grows == .down ? p.edgeY - h : p.edgeY
        return CGRect(x: p.centreX - m.width / 2, y: y, width: m.width, height: h)
    }

    /// The paper at `height`, with its foot when `foot`. In both directions the foot comes below the paper's
    /// bottom edge, so its top edge, its words and its drop stay where they are when the foot shows.
    public static func paperFrame(_ p: Placement, height: CGFloat, foot: Bool, metrics m: OutStickyMetrics) -> CGRect {
        let paper = paperFrame(p, height: height, metrics: m)
        guard foot else { return paper }
        return CGRect(x: paper.minX, y: paper.minY - m.footHeight, width: paper.width, height: paper.height + m.footHeight)
    }

    /// The drop: a circle centred on the paper's top edge, half over it.
    public static func dropFrame(_ paper: CGRect, metrics m: OutStickyMetrics) -> CGRect {
        CGRect(x: paper.midX - m.dropSize / 2, y: paper.maxY - m.dropSize / 2, width: m.dropSize, height: m.dropSize)
    }

    /// The foot is the paper's bottom line: "Put away" at the leading end, Done at the trailing end, and Undo between
    /// them while it is offered. Done's target is its word (`doneWidth`: the glyph, the gap and "Done") with the
    /// padding on both sides, so the word sits as far in from the trailing edge as "Put away" from the leading one
    /// (visual pass block 4); never under a square of the foot's height.
    public static func footFrames(_ paper: CGRect, rightToLeft: Bool, showsUndo: Bool = false, doneWidth: CGFloat,
                                  metrics m: OutStickyMetrics) -> (putAway: CGRect, undo: CGRect, done: CGRect) {
        let height = m.footHeight
        let doneSide = max(height, doneWidth + 2 * m.padding)
        let doneX = rightToLeft ? paper.minX : paper.maxX - doneSide
        let remaining = paper.width - doneSide
        let undoWidth = showsUndo ? remaining / 2 : 0
        let putAwayX = rightToLeft ? paper.minX + doneSide + undoWidth : paper.minX
        let undoX = rightToLeft ? paper.minX + doneSide : doneX - undoWidth
        return (CGRect(x: putAwayX, y: paper.minY, width: remaining - undoWidth, height: height),
                CGRect(x: undoX, y: paper.minY, width: undoWidth, height: height),
                CGRect(x: doneX, y: paper.minY, width: doneSide, height: height))
    }

    /// `hintGap` under the paper when it grows down and the hint stays `margin` above the visible area's bottom;
    /// otherwise `hintGap` above the drop's top (planner's call 12).
    public static func hintFrame(_ p: Placement, paper: CGRect, visible: CGRect,
                                 metrics m: OutStickyMetrics) -> CGRect {
        let under = paper.minY - m.hintGap - m.hintHeight
        let y = p.grows == .down && under >= visible.minY + m.margin
            ? under : dropFrame(paper, metrics: m).maxY + m.hintGap
        return CGRect(x: paper.midX - m.width / 2, y: y, width: m.width, height: m.hintHeight)
    }

    /// The panel: the tallest paper, its drop and its hint, with `room` on every side for the shadow and the
    /// swing. It never resizes (planner's call 4).
    public static func windowFrame(_ p: Placement, visible: CGRect, metrics m: OutStickyMetrics) -> CGRect {
        let paper = paperFrame(p, height: p.maxHeight, foot: true, metrics: m)
        return paper.union(dropFrame(paper, metrics: m)).union(hintFrame(p, paper: paper, visible: visible, metrics: m))
            .insetBy(dx: -m.room, dy: -m.room)
    }

    /// A paper frame slid inside the visible area by the margin, its drop's top no higher than T + 8. When the
    /// paper is taller than the room, the top limit wins, so the drop never goes under the menu bar.
    public static func clamped(_ frame: CGRect, visible: CGRect, screen: CGRect, topInset: CGFloat,
                               metrics m: OutStickyMetrics) -> CGRect {
        let x = min(max(frame.minX, visible.minX + m.margin), visible.maxX - m.margin - frame.width)
        let topLimit = paperTopLimit(screen: screen, topInset: topInset, m)
        let y = min(max(frame.minY, visible.minY + m.margin), topLimit - frame.height)
        return CGRect(x: x, y: y, width: frame.width, height: frame.height)
    }

    /// A carry there sends the sticky up when it is put down (design 5.1, "Away zone").
    public static func inAwayZone(pointer: CGPoint, screen: CGRect, topInset: CGFloat,
                                  metrics m: OutStickyMetrics) -> Bool {
        abs(pointer.x - screen.midX) <= m.awayHalfWidth && pointer.y >= screen.maxY - topInset - m.awayDepth
    }

    /// How far the top's water leans toward a sticky (round 4): points sideways per point of depth, positive
    /// toward the screen's right. Global AppKit points, y up: `anchor` is the centre of the top edge where the
    /// water hangs (`anchor(screen:notchInset:)`), `paperCentre` the sticky paper's centre. The paper's drop under
    /// the edge is held at `minDrop` or more, so a paper at or above the edge stays finite. The size grows with the
    /// angle and never reaches `max`: `max × r / √(1 + r²)`, with r = (dx / dy) / max.
    public static func topLean(anchor: CGPoint, paperCentre: CGPoint, max limit: CGFloat, minDrop: CGFloat) -> CGFloat {
        guard limit > 0 else { return 0 }
        let dx = paperCentre.x - anchor.x
        let dy = Swift.max(anchor.y - paperCentre.y, minDrop)
        let r = (dx / dy) / limit
        return limit * r / (1 + r * r).squareRoot()
    }

    /// A flight's panel: the sticky where it starts and the bead's shape under `to`, with room, cut to the screen.
    public static func flightFrame(from: CGRect, to: CGPoint, screen: CGRect, metrics m: OutStickyMetrics) -> CGRect {
        let bead = CGRect(x: to.x - m.beadWidth / 2, y: to.y - m.beadHeight, width: m.beadWidth, height: m.beadHeight)
        return from.union(bead).insetBy(dx: -m.room, dy: -m.room).intersection(screen)
    }
}
