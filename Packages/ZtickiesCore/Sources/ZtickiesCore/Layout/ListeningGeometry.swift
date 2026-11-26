import CoreGraphics
import Foundation

/// The sizes the listening window is laid out from (`Theme.listeningMetrics`).
public struct ListeningMetrics: Sendable, Equatable {
    public var dropSize, dropGap, slipWidth, slipGap, slipMaxHeight, chipHeight, chipButtonWidth, margin: CGFloat

    public init(dropSize: CGFloat, dropGap: CGFloat, slipWidth: CGFloat, slipGap: CGFloat, slipMaxHeight: CGFloat,
                chipHeight: CGFloat, chipButtonWidth: CGFloat, margin: CGFloat) {
        self.dropSize = dropSize
        self.dropGap = dropGap
        self.slipWidth = slipWidth
        self.slipGap = slipGap
        self.slipMaxHeight = slipMaxHeight
        self.chipHeight = chipHeight
        self.chipButtonWidth = chipButtonWidth
        self.margin = margin
    }
}

/// Where the listening drop, its slip and a chip sit when Ztickies is closed (INTEGRATIONS 2.3, "Closed"):
/// the drop centred, its top `dropGap` under T (the top inset); the slip `slipGap` under the drop; a chip in
/// the slip's place, its button at the trailing end. A held refusal has only its chip, by the pointer.
/// Global AppKit points (y up), as `OverlayGeometry`.
public struct ListeningGeometry: Sendable, Equatable {
    public let windowFrame: CGRect
    public let dropFrame: CGRect
    /// The slip at its tallest; it grows down from its top.
    public let slipFrame: CGRect
    public let chipFrame: CGRect
    public let chipButtonFrame: CGRect

    public init(screenFrame: CGRect, topInset: CGFloat, metrics m: ListeningMetrics, chipAt pointer: CGPoint? = nil) {
        let slipWidth = min(m.slipWidth, max(0, screenFrame.width - 2 * m.margin))
        if let pointer {
            let bounds = screenFrame.insetBy(dx: m.margin, dy: m.margin)
            let height = min(m.chipHeight, bounds.height)
            let x = min(max(pointer.x - slipWidth / 2, bounds.minX), bounds.maxX - slipWidth)
            let below = pointer.y - m.slipGap - height
            let y = below >= bounds.minY ? below : pointer.y + m.slipGap
            chipFrame = CGRect(x: x, y: min(max(y, bounds.minY), bounds.maxY - height),
                               width: slipWidth, height: height)
            windowFrame = chipFrame.insetBy(dx: -m.margin, dy: -m.margin)
            dropFrame = .zero
            slipFrame = .zero
            chipButtonFrame = .zero
            return
        }
        let width = min(max(slipWidth, m.dropSize) + 2 * m.margin, screenFrame.width)
        let height = topInset + m.dropGap + m.dropSize + m.slipGap + m.slipMaxHeight + m.margin
        // The window reaches the screen's top, so a drop can come down from the edge.
        windowFrame = CGRect(x: screenFrame.midX - width / 2, y: screenFrame.maxY - height, width: width, height: height)
        dropFrame = CGRect(x: screenFrame.midX - m.dropSize / 2, y: screenFrame.maxY - topInset - m.dropGap - m.dropSize,
                           width: m.dropSize, height: m.dropSize)
        slipFrame = CGRect(x: screenFrame.midX - slipWidth / 2, y: dropFrame.minY - m.slipGap - m.slipMaxHeight,
                           width: slipWidth, height: m.slipMaxHeight)
        chipFrame = CGRect(x: slipFrame.minX, y: slipFrame.maxY - m.chipHeight, width: slipWidth, height: m.chipHeight)
        let button = min(m.chipButtonWidth, slipWidth)
        chipButtonFrame = CGRect(x: chipFrame.maxX - button, y: chipFrame.minY, width: button, height: m.chipHeight)
    }

    /// A rectangle in the window's own points, origin at its top-left, as SwiftUI lays out.
    public func local(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX - windowFrame.minX, y: windowFrame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The window takes a click only over the drop during a menu session (a click there cancels) and over the
    /// chip's button. Everywhere else, and at all other times, clicks pass through to the app underneath.
    public func acceptsClick(at point: CGPoint, dropCancels: Bool, chipHasButton: Bool) -> Bool {
        (dropCancels && dropFrame.contains(point)) || (chipHasButton && chipButtonFrame.contains(point))
    }
}
