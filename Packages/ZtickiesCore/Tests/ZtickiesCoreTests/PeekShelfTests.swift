import CoreGraphics
import Testing
@testable import ZtickiesCore

/// M8: the shelf fits its minis (DESIGN.md 6: 108 pt minis, 10 pt gap, 14 pt padding, a 40 pt + with 12 pt before it).
struct PeekShelfTests {
    private let metrics = PeekShelfMetrics(miniSide: 108, miniGap: 10, padding: 14, plusGap: 12, plusDiameter: 40,
                                           minimumWidth: 280, maximumWidth: 720)

    @Test func theShelfFitsItsMinisBetweenTheLimits() {
        // Empty state and one mini: the smallest panel.
        #expect(PeekShelf.width(minis: 0, metrics: metrics) == 280)
        #expect(PeekShelf.width(minis: 1, metrics: metrics) == 280)
        // 14 + 2 × 108 + 10 + 12 + 40 + 14.
        #expect(PeekShelf.width(minis: 2, metrics: metrics) == 306)
        #expect(PeekShelf.width(minis: 5, metrics: metrics) == 660)
        // Six would need 778: the largest panel, and the minis scroll.
        #expect(PeekShelf.width(minis: 6, metrics: metrics) == 720)
        #expect(PeekShelf.width(minis: 500, metrics: metrics) == 720)
        #expect(PeekShelf.width(minis: -3, metrics: metrics) == 280)
    }

    @Test func onlyMinisInsideTheStripAreShown() {
        // The largest panel's strip: 720 − 14 − 14 − 40 − 12 = 640 pt; a mini every 118 pt.
        #expect(PeekShelf.visible(count: 20, stripWidth: 640, scroll: 0, metrics: metrics) == 0..<6)
        // Mini 0 ends at 108: scrolled 107 pt, 1 pt of it still shows; at 108 it is gone.
        #expect(PeekShelf.visible(count: 20, stripWidth: 640, scroll: 107, metrics: metrics).lowerBound == 0)
        #expect(PeekShelf.visible(count: 20, stripWidth: 640, scroll: 108, metrics: metrics).lowerBound == 1)
        // Mini 6 starts at 708: it shows once the strip's right edge passes that.
        #expect(PeekShelf.visible(count: 20, stripWidth: 640, scroll: 68, metrics: metrics).upperBound == 6)
        #expect(PeekShelf.visible(count: 20, stripWidth: 640, scroll: 69, metrics: metrics).upperBound == 7)
        #expect(PeekShelf.visible(count: 3, stripWidth: 640, scroll: 0, metrics: metrics) == 0..<3)
        #expect(PeekShelf.visible(count: 0, stripWidth: 640, scroll: 0, metrics: metrics).isEmpty)
    }
}
