import CoreGraphics

/// The peek shelf's sizes (DESIGN.md 6). The app passes the numbers in from Theme.
public struct PeekShelfMetrics: Sendable {
    public var miniSide, miniGap, padding, plusGap, plusDiameter, minimumWidth, maximumWidth: CGFloat

    public init(miniSide: CGFloat, miniGap: CGFloat, padding: CGFloat, plusGap: CGFloat, plusDiameter: CGFloat,
                minimumWidth: CGFloat, maximumWidth: CGFloat) {
        self.miniSide = miniSide
        self.miniGap = miniGap
        self.padding = padding
        self.plusGap = plusGap
        self.plusDiameter = plusDiameter
        self.minimumWidth = minimumWidth
        self.maximumWidth = maximumWidth
    }
}

public enum PeekShelf {
    /// The shelf is as wide as its minis and the + button need, between the smallest and the largest
    /// width. Past the largest, the minis scroll beside the +.
    public static func width(minis: Int, metrics m: PeekShelfMetrics) -> CGFloat {
        let count = CGFloat(max(0, minis))
        let row = count * m.miniSide + max(0, count - 1) * m.miniGap
        return min(m.maximumWidth, max(m.minimumWidth, m.padding + row + m.plusGap + m.plusDiameter + m.padding))
    }

    /// The minis a strip of this width shows, at least partly, when scrolled by `scroll` points.
    public static func visible(count: Int, stripWidth: CGFloat, scroll: CGFloat, metrics m: PeekShelfMetrics) -> Range<Int> {
        guard count > 0, stripWidth > 0 else { return 0..<0 }
        let pitch = m.miniSide + m.miniGap
        let first = max(0, Int(((scroll - m.miniSide) / pitch).rounded(.down)) + 1)
        let last = min(count - 1, Int(((scroll + stripWidth) / pitch).rounded(.up)) - 1)
        return first <= last ? first..<(last + 1) : 0..<0
    }
}
