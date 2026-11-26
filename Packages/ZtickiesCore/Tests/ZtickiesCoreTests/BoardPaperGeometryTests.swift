import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

/// Where the paper that hangs from the drop sits for a dictation onto the glass (design 3, plan R21).
///
/// The board in these tests is 1000 × 800, origin top-left, y down, unless a test says otherwise. The toolbar
/// is the rectangle x 400 to 600, y 10 to 60. The card side is 200. The values are R21's: the paper's top 32
/// under the tip, its bottom 12 over the tip when above, 16 from the board's edges, 8 under the toolbar, a
/// least height of 42, and a 28 pt drop.
struct BoardPaperGeometryTests {
    private let metrics = BoardPaperMetrics(dropSize: 28, belowGap: 32, aboveGap: 12, margin: 16, toolbarGap: 8,
                                            leastHeight: 42)
    private let toolbar = CGRect(x: 400, y: 10, width: 200, height: 50)

    private func geometry(_ x: CGFloat, _ y: CGFloat, board: CGSize = CGSize(width: 1000, height: 800))
        -> BoardPaperGeometry {
        BoardPaperGeometry(tip: CGPoint(x: x, y: y), board: board, toolbar: toolbar, side: 200, metrics: metrics)
    }

    @Test func belowByDefaultWithItsTop32UnderTheTip() {
        // Centred on x 300: x 200 to 400. Its top at 300 + 32.
        let g = geometry(300, 300)
        #expect(!g.above)
        #expect(g.paper(height: 42) == CGRect(x: 200, y: 332, width: 200, height: 42))
    }

    @Test func theDropsTopIs18UnderTheTipAndItsCentreOnThePapersTopEdge() {
        // The drop's centre is the paper's top-edge centre (300, 332); its top 332 − 14 = 318 = 300 + 18.
        let g = geometry(300, 300)
        #expect(g.drop(height: 42) == CGRect(x: 286, y: 318, width: 28, height: 28))
        #expect(g.drop(height: 200) == CGRect(x: 286, y: 318, width: 28, height: 28))
    }

    @Test func nearTheRightEdgeItSlidesToKeep16() {
        // Centred on 950 it would run to 1050; the last place that keeps 16 starts at 1000 − 16 − 200 = 784.
        let g = geometry(950, 300)
        #expect(g.paper(height: 42).minX == 784)
        #expect(g.paper(height: 42).maxX == 984)
        #expect(g.drop(height: 42).midX == 884)
        // The slide's last edge: centred on 884 it starts at 784 and does not move; at 885 it is held there.
        #expect(geometry(884, 300).paper(height: 42).minX == 784)
        #expect(geometry(885, 300).paper(height: 42).minX == 784)
    }

    @Test func nearTheLeftEdgeItSlidesToKeep16() {
        #expect(geometry(50, 300).paper(height: 42).minX == 16)
        // The slide's first edge: centred on 116 it starts at 16 and does not move; at 115 it is held there.
        #expect(geometry(116, 300).paper(height: 42).minX == 16)
        #expect(geometry(115, 300).paper(height: 42).minX == 16)
        #expect(geometry(117, 300).paper(height: 42).minX == 17)
    }

    @Test func nearTheBottomItSitsAboveWithItsBottom12OverTheTip() {
        // Below, 700 + 32 + 200 + 16 = 948 is past 800. Above, the bottom is at 700 − 12 = 688.
        let g = geometry(300, 700)
        #expect(g.above)
        #expect(g.paper(height: 42) == CGRect(x: 200, y: 646, width: 200, height: 42))
    }

    @Test func aboveItGrowsUpAndTheDropRidesItsTopEdge() {
        let g = geometry(300, 700)
        #expect(g.paper(height: 100) == CGRect(x: 200, y: 588, width: 200, height: 100))
        #expect(g.paper(height: 200) == CGRect(x: 200, y: 488, width: 200, height: 200))
        #expect(g.drop(height: 100) == CGRect(x: 286, y: 574, width: 28, height: 28))
    }

    @Test func theSideIsChosenForTheFullSideAndDoesNotChangeWithTheHeight() {
        // The last tip that fits below: 552 + 32 + 200 + 16 = 800.
        let fits = geometry(300, 552)
        #expect(!fits.above)
        #expect(fits.paper(height: 42).minY == 584)
        #expect(fits.paper(height: 200).maxY == 784)
        // One point lower, the full side would not fit below, though a one-line paper would. It goes above
        // and stays there at every height: its bottom is at 553 − 12 = 541.
        let over = geometry(300, 553)
        #expect(over.above)
        #expect(over.paper(height: 42).maxY == 541)
        #expect(over.paper(height: 200).maxY == 541)
    }

    @Test func underTheToolbarItKeeps8() {
        // A tip beside the toolbar, high up. The paper runs x 550 to 750 and overlaps the toolbar's width, so
        // its top is held at 60 + 8 = 68, not 20 + 32 = 52. The drop rides that top edge.
        let g = geometry(650, 20)
        #expect(!g.above)
        #expect(g.paper(height: 42) == CGRect(x: 550, y: 68, width: 200, height: 42))
        #expect(g.drop(height: 42).midY == 68)
        // Away from the toolbar's width, the top is 32 under the tip.
        #expect(geometry(900, 20).paper(height: 42).minY == 52)
    }

    @Test func theToolbarsGapAppliesOnlyWhereThePaperOverlapsItsWidth() {
        // Centred on 300 the paper ends at x 400, the toolbar's first edge: no overlap.
        #expect(geometry(300, 20).paper(height: 42).minY == 52)
        // Centred on 301 it ends at 401: an overlap.
        #expect(geometry(301, 20).paper(height: 42).minY == 68)
        // On the toolbar's far side: centred on 700 it starts at 600, its last edge; centred on 699, at 599.
        #expect(geometry(700, 20).paper(height: 42).minY == 52)
        #expect(geometry(699, 20).paper(height: 42).minY == 68)
    }

    @Test func aBoardTooSmallForBothSidesTakesTheSideWithMoreRoomAndCapsTheHeight() {
        let short = CGSize(width: 1000, height: 300)
        // Tip (500, 250), under the toolbar's width. Below: 300 − 16 − 282 = 2. Above: 238 − 68 = 170.
        let up = geometry(500, 250, board: short)
        #expect(up.above)
        #expect(up.paper(height: 200) == CGRect(x: 400, y: 68, width: 200, height: 170))
        #expect(up.paper(height: 42) == CGRect(x: 400, y: 196, width: 200, height: 42))
        // Tip (150, 80), away from the toolbar. Below: 300 − 16 − 112 = 172. Above: 68 − 16 = 52.
        let down = geometry(150, 80, board: short)
        #expect(!down.above)
        #expect(down.paper(height: 200) == CGRect(x: 50, y: 112, width: 200, height: 172))
        #expect(down.paper(height: 42) == CGRect(x: 50, y: 112, width: 200, height: 42))
    }

    @Test func thePapersHeightRunsFrom42ToTheSide() {
        let g = geometry(300, 300)
        #expect(g.paper(height: 10).height == 42)
        #expect(g.paper(height: 42).height == 42)
        #expect(g.paper(height: 120).height == 120)
        #expect(g.paper(height: 200).height == 200)
        #expect(g.paper(height: 500).height == 200)
    }
}
