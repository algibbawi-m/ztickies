import CoreGraphics

/// Where the New Board name bar sits (visual pass block 1: making and editing boards): a gap under the shoe, its
/// leading edge on the shoe's leading edge, and never past the edge of the screen. Top-left coordinates.
public enum BoardNameBarLayout {
    /// `atMaxX`: on the shoe's far (right) edge instead of its left one; the deletion prompt uses the same edge.
    public static func frame(under shoe: CGRect, size: CGSize, gap: CGFloat, screen: CGSize,
                             atMaxX: Bool = false) -> CGRect {
        let x = min(max(0, atMaxX ? shoe.maxX - size.width : shoe.minX), max(0, screen.width - size.width))
        let y = min(max(0, shoe.maxY + gap), max(0, screen.height - size.height))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}
