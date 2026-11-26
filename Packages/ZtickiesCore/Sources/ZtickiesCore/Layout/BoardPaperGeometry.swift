import CoreGraphics
import Foundation

/// The sizes the hanging paper is placed from (plan R21 and section 8, passed in from `Theme`).
public struct BoardPaperMetrics: Sendable, Equatable {
    /// The drop's diameter.
    public var dropSize: CGFloat
    /// From the pointer's tip down to the paper's top edge, when the paper is below.
    public var belowGap: CGFloat
    /// From the paper's bottom edge up to the tip, when the paper is above.
    public var aboveGap: CGFloat
    /// Kept from the board's left, right, top and bottom edges.
    public var margin: CGFloat
    /// Kept under the toolbar, where the paper overlaps the toolbar's width.
    public var toolbarGap: CGFloat
    /// One line: the paper is never shorter.
    public var leastHeight: CGFloat

    public init(dropSize: CGFloat, belowGap: CGFloat, aboveGap: CGFloat, margin: CGFloat, toolbarGap: CGFloat,
                leastHeight: CGFloat) {
        self.dropSize = dropSize
        self.belowGap = belowGap
        self.aboveGap = aboveGap
        self.margin = margin
        self.toolbarGap = toolbarGap
        self.leastHeight = leastHeight
    }
}

/// Where the paper that hangs from the drop sits for a dictation onto the glass (design 3, plan R21). Board
/// coordinates: origin top-left, y down. The paper is a card side wide and grows from one line to the side.
/// Its side of the pointer is chosen once, for the full side, so it never jumps while it grows.
public struct BoardPaperGeometry: Sendable, Equatable {
    /// True when the paper sits above the pointer and grows up.
    public let above: Bool
    private let minX: CGFloat
    private let side: CGFloat
    /// Below: the paper's top edge. Above: its bottom edge.
    private let anchorY: CGFloat
    /// The tallest the paper may be on this side: the side, or the room there on a board too small for it.
    private let tallest: CGFloat
    private let metrics: BoardPaperMetrics

    public init(tip: CGPoint, board: CGSize, toolbar: CGRect, side: CGFloat, metrics m: BoardPaperMetrics) {
        // Centred on the pointer, moved sideways only to keep the margin. On a board too narrow for the
        // margin on both sides, the leading margin wins.
        minX = max(m.margin, min(tip.x - side / 2, board.width - m.margin - side))
        self.side = side
        self.metrics = m
        // Where the paper overlaps the toolbar's width, its top stays the gap under the toolbar; elsewhere
        // the margin under the board's top edge.
        let overlapsToolbar = minX < toolbar.maxX && minX + side > toolbar.minX
        let topLimit = overlapsToolbar ? max(m.margin, toolbar.maxY + m.toolbarGap) : m.margin
        let belowTop = max(tip.y + m.belowGap, topLimit)
        let aboveBottom = tip.y - m.aboveGap
        let roomBelow = board.height - m.margin - belowTop
        let roomAbove = aboveBottom - topLimit
        if roomBelow >= side {
            above = false
            tallest = side
        } else if roomAbove >= side {
            above = true
            tallest = side
        } else {
            above = roomAbove > roomBelow
            tallest = max(0, above ? roomAbove : roomBelow)
        }
        anchorY = above ? aboveBottom : belowTop
    }

    /// The paper for the height its words need, held between one line and the side (or the room there).
    public func paper(height: CGFloat) -> CGRect {
        let held = min(max(height, metrics.leastHeight), tallest)
        return CGRect(x: minX, y: above ? anchorY - held : anchorY, width: side, height: held)
    }

    /// The drop, centred on the middle of the paper's top edge. Below, its top is `belowGap − dropSize / 2`
    /// under the tip (18 pt with R21's values). Above, it rides the top edge up as the paper grows.
    public func drop(height: CGFloat) -> CGRect {
        let top = paper(height: height)
        return CGRect(x: top.midX - metrics.dropSize / 2, y: top.minY - metrics.dropSize / 2,
                      width: metrics.dropSize, height: metrics.dropSize)
    }
}
