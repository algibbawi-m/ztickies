import Foundation
import CoreGraphics

/// The centre of a placed sticky in the board's scrolling coordinates, measured from its top-left corner.
public struct BoardPosition: Codable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let canvasWidth: Double
    public let layer: Int

    public init(center: CGPoint, canvasWidth: CGFloat, layer: Int) {
        x = center.x
        y = center.y
        self.canvasWidth = canvasWidth
        self.layer = layer
    }

    func slot(side: CGFloat, width: CGFloat, lean: NoteLean) -> CGRect? {
        guard x.isFinite, y.isFinite, canvasWidth.isFinite, canvasWidth > 0, layer > 0 else { return nil }
        // If the board moves to a smaller display, keep a grabbable part of the sticky in view.
        // The stored point stays the same, so the exact position returns on the original display.
        let inset = min(side / 4, width / 2)
        let centerX = width < canvasWidth ? min(max(inset - side / 2, x), width - inset + side / 2) : x
        return CGRect(x: centerX - side / 2 - lean.offsetX * side,
                      y: y - side / 2 - lean.offsetY * side, width: side, height: side)
    }
}
