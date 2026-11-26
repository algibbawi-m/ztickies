import CoreGraphics
import Foundation

/// The grid rule of DESIGN.md 7.3. The app passes the numbers in from Theme.
public struct SpreadMetrics: Sendable {
    public var sizes: [CGFloat]
    public var fallbackSize, gap, sideMargin, bottomMargin, gridTopOffset, opticalCentre: CGFloat

    public init(sizes: [CGFloat], fallbackSize: CGFloat, gap: CGFloat, sideMargin: CGFloat,
                bottomMargin: CGFloat, gridTopOffset: CGFloat, opticalCentre: CGFloat) {
        self.sizes = sizes
        self.fallbackSize = fallbackSize
        self.gap = gap
        self.sideMargin = sideMargin
        self.bottomMargin = bottomMargin
        self.gridTopOffset = gridTopOffset
        self.opticalCentre = opticalCentre
    }
}

/// A consecutive group. v1 supplies singleton runs; future groups can keep a row together.
public struct SpreadRun: Sendable {
    public let count: Int
    public init(count: Int) { self.count = max(0, count) }
}

/// Card slots in screen-local points, origin top-left, y down (DESIGN.md 1). Slot order is row by row.
public struct SpreadLayout: Sendable {
    public let side: CGFloat
    public let columns: Int
    public let slots: [CGRect]
    public let gridSlots: [CGRect]
    public let scrolls: Bool
    /// Cards whose top edge is on screen before any scrolling. Only these are dealt.
    public let firstViewportCount: Int
    public let contentHeight: CGFloat
    public let viewportHeight: CGFloat

    public init(count: Int, screenSize: CGSize, topInset: CGFloat, metrics: SpreadMetrics, rightToLeft: Bool = false,
                positions: [BoardPosition?] = [], leans: [NoteLean] = [], retaining previousSlots: [CGRect?] = []) {
        self.init(runs: Array(repeating: SpreadRun(count: 1), count: max(0, count)),
                  screenSize: screenSize, topInset: topInset, metrics: metrics, rightToLeft: rightToLeft,
                  positions: positions, leans: leans, retaining: previousSlots)
    }

    public init(runs: [SpreadRun], screenSize: CGSize, topInset: CGFloat, metrics: SpreadMetrics, rightToLeft: Bool = false,
                positions: [BoardPosition?] = [], leans: [NoteLean] = [], retaining previousSlots: [CGRect?] = []) {
        let count = runs.reduce(0) { $0 + $1.count }
        let gridTop = topInset + metrics.gridTopOffset
        let availableWidth = max(0, screenSize.width - 2 * metrics.sideMargin)
        let availableHeight = max(0, screenSize.height - gridTop - metrics.bottomMargin)
        func fit(_ size: CGFloat) -> (columns: Int, rows: Int) {
            (max(1, Int(((availableWidth + metrics.gap) / (size + metrics.gap)).rounded(.down))),
             Int(((availableHeight + metrics.gap) / (size + metrics.gap)).rounded(.down)))
        }

        let retained = previousSlots.compactMap { $0 }
        let previousSide = retained.first?.width
        var chosen: CGFloat?
        var columns = 1
        for size in previousSide.map({ [$0] }) ?? metrics.sizes {
            let grid = fit(size)
            let occupied = Self.indices(for: runs, columns: min(grid.columns, max(1, count)))
            if (occupied.last.map { $0 / min(grid.columns, max(1, count)) + 1 } ?? 0) <= grid.rows {
                chosen = size
                columns = grid.columns
                break
            }
        }
        let gridScrolls = chosen == nil
        side = chosen ?? previousSide ?? metrics.fallbackSize
        if gridScrolls { columns = fit(side).columns }
        self.columns = min(columns, max(1, count))

        let indices = Self.indices(for: runs, columns: self.columns)
        let cols = self.columns
        let rows = indices.last.map { $0 / cols + 1 } ?? 0
        let blockWidth = CGFloat(self.columns) * side + CGFloat(self.columns - 1) * metrics.gap
        let blockHeight = rows == 0 ? 0 : CGFloat(rows) * side + CGFloat(rows - 1) * metrics.gap
        let left = (screenSize.width - blockWidth) / 2
        let top = blockHeight < availableHeight
            ? gridTop + metrics.opticalCentre * (availableHeight - blockHeight)
            : gridTop
        let pitch = side + metrics.gap
        let cardSide = self.side
        let grid: [CGRect] = indices.map { index in
            let column = index % cols
            let shown = rightToLeft ? cols - 1 - column : column
            return CGRect(x: left + CGFloat(shown) * pitch, y: top + CGFloat(index / cols) * pitch,
                          width: cardSide, height: cardSide)
        }
        let saved = grid.indices.map { index in
            guard positions.indices.contains(index), leans.indices.contains(index) else { return nil as CGRect? }
            return positions[index]?.slot(side: cardSide, width: screenSize.width, lean: leans[index])
        }
        let automatic: [CGRect]
        if let anchor = retained.first, previousSlots.count == grid.count {
            let left = anchor.minX - max(0, ((anchor.minX - metrics.sideMargin) / pitch).rounded(.down)) * pitch
            let top = retained.map(\.minY).min() ?? anchor.minY
            let columns = max(1, Int(((screenSize.width - metrics.sideMargin - left + metrics.gap) / pitch).rounded(.down)))
            var assigned = previousSlots
            func footprint(_ slot: CGRect, at index: Int) -> CGRect {
                guard leans.indices.contains(index) else { return slot }
                let center = leans[index].center(in: slot)
                return slot.offsetBy(dx: center.x - slot.midX, dy: center.y - slot.midY)
            }
            var occupied = assigned.indices.flatMap { index in
                [assigned[index], saved[index]].compactMap { $0.map { footprint($0, at: index) } }
            }
            // Fill open slots on the existing rows, then add rows if necessary. The old paper never moves or shrinks.
            var candidate = 0
            for index in assigned.indices where assigned[index] == nil {
                while true {
                    let column = candidate % columns
                    let x = left + CGFloat(rightToLeft ? columns - 1 - column : column) * pitch
                    let y = top + CGFloat(candidate / columns) * pitch
                    candidate += 1
                    let slot = CGRect(x: x, y: y, width: cardSide, height: cardSide)
                    let frame = footprint(slot, at: index)
                    guard !occupied.contains(where: { $0.intersects(frame) }) else { continue }
                    assigned[index] = slot
                    occupied.append(frame)
                    break
                }
            }
            automatic = assigned.compactMap { $0 }
        } else {
            automatic = grid
        }
        gridSlots = automatic
        let placed = automatic.indices.map { saved[$0] ?? automatic[$0] }
        slots = placed
        firstViewportCount = placed.filter { $0.minY < screenSize.height }.count
        viewportHeight = screenSize.height
        let bottom = placed.map(\.maxY).max() ?? 0
        contentHeight = max(screenSize.height, bottom + metrics.bottomMargin)
        scrolls = gridScrolls || bottom > screenSize.height
    }

    /// An insertion can put the next-ranked sticky in a vacancy on either side of its neighbours.
    public func readingOrder(rightToLeft: Bool) -> [Int] {
        gridSlots.indices.sorted { first, second in
            let left = gridSlots[first], right = gridSlots[second]
            if left.minY != right.minY { return left.minY < right.minY }
            return rightToLeft ? left.minX > right.minX : left.minX < right.minX
        }
    }

    /// Strict intersections exclude a row that only touches a viewport edge.
    public func visibleIndices(scrollOffset: CGFloat, leans: [NoteLean] = [], padding: CGFloat = 0) -> [Int] {
        slots.indices.filter { index in
            let slot = slots[index]
            let center = index < leans.count ? leans[index].center(in: slot) : CGPoint(x: slot.midX, y: slot.midY)
            return center.y + side / 2 + padding > scrollOffset
                && center.y - side / 2 - padding < scrollOffset + viewportHeight
        }
    }

    private static func indices(for runs: [SpreadRun], columns: Int) -> [Int] {
        var next = 0
        var result: [Int] = []
        for run in runs where run.count > 0 {
            let remaining = columns - next % columns
            // A run wider than a row wraps normally; smaller runs may leave empty slots.
            if run.count <= columns, run.count > remaining { next += remaining }
            result.append(contentsOf: next..<(next + run.count))
            next += run.count
        }
        return result
    }
}
