import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Visual pass block 1: the New Board name bar sits under the shoe and stays inside the screen.
struct BoardNameBarLayoutTests {
    let size = CGSize(width: 260, height: 40)
    let screen = CGSize(width: 1440, height: 900)

    @Test func sitsUnderTheShoeOnItsLeadingEdge() {
        let shoe = CGRect(x: 510, y: 14, width: 420, height: 44)
        #expect(BoardNameBarLayout.frame(under: shoe, size: size, gap: 8, screen: screen)
            == CGRect(x: 510, y: 66, width: 260, height: 40))
    }

    @Test func staysInsideTheTrailingEdge() {
        let shoe = CGRect(x: 1300, y: 14, width: 120, height: 44)
        #expect(BoardNameBarLayout.frame(under: shoe, size: size, gap: 8, screen: screen).maxX == 1440)
    }

    @Test func staysInsideTheLeadingAndBottomEdges() {
        let shoe = CGRect(x: -20, y: 880, width: 420, height: 44)
        let frame = BoardNameBarLayout.frame(under: shoe, size: size, gap: 8, screen: screen)
        #expect(frame.minX == 0)
        #expect(frame.maxY == 900)
    }

    // Visual pass block 4: the Clear Done question sits under the shoe on its far edge, where "Clear…" is.
    @Test func canSitUnderTheShoesFarEdge() {
        let shoe = CGRect(x: 510, y: 14, width: 420, height: 44)
        let wide = CGSize(width: 360, height: 40)
        #expect(BoardNameBarLayout.frame(under: shoe, size: wide, gap: 8, screen: screen, atMaxX: true)
            == CGRect(x: 570, y: 66, width: 360, height: 40))
        // Wider than the shoe and the space before it: it stays inside the screen's leading edge.
        let narrow = CGRect(x: 100, y: 14, width: 200, height: 44)
        #expect(BoardNameBarLayout.frame(under: narrow, size: wide, gap: 8, screen: screen, atMaxX: true).minX == 0)
    }
}
