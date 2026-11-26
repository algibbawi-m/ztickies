import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

/// The place a new sticky takes when it is spoken onto the glass: the nearest place in the order, cut the
/// way a carry cuts the board, but with no trade (design 3, plan R12).
///
/// The board in these tests is the one of `DropZonesTests`: cards 100 pt square, 150 pt apart, four to a
/// row, seven cards. Card j's centre is at x = 150 × column + 50, y = 150 × row + 50. With the middle at
/// 27 % each way, card 1's middle runs from x 173 to 227, and the gap between cards 1 and 2 from 227 to 323.
/// Row 0 holds cards 0 to 3, row 1 cards 4 to 6. The rows' bands meet half-way, at y 125.
struct GlassPlaceTests {
    private let middle: CGFloat = 0.27

    private func board(_ count: Int = 7, columns: Int = 4) -> [CGRect] {
        (0..<count).map { index in
            CGRect(x: CGFloat(index % columns) * 150, y: CGFloat(index / columns) * 150, width: 100, height: 100)
        }
    }

    private func place(_ x: CGFloat, _ y: CGFloat, pinned: Int = 0, slots: [CGRect]? = nil) -> Int {
        GlassPlace.index(at: CGPoint(x: x, y: y), slots: slots ?? board(), pinned: pinned, middle: middle)
    }

    @Test func aGapBetweenCardsOneAndTwoGivesTwo() {
        #expect(place(275, 50) == 2)
    }

    @Test func aMiddleGivesThePlaceOfItsNearerGap() {
        // Card 1's centre is at x 200. On its later side the nearer gap is the one before card 2.
        #expect(place(210, 50) == 2)
        // On its earlier side, the gap before card 1.
        #expect(place(190, 50) == 1)
    }

    @Test func theSideMarginsGiveTheRowsEnds() {
        // Left of row 1's first card: before card 4.
        #expect(place(-40, 200) == 4)
        // Right of row 0's last card (its middle ends at 527): after card 3, which is before card 4.
        #expect(place(640, 50) == 4)
    }

    @Test func betweenRowsTheNearerRowAnswers() {
        // Above y 125 is row 0's band: between cards 1 and 2.
        #expect(place(275, 120) == 2)
        // Below it is row 1's: x 275 is between card 5's middle (ends at 227) and card 6's (starts at 323).
        #expect(place(275, 130) == 6)
    }

    @Test func theEmptyPartAfterTheLastCardGivesTheLastPlace() {
        // Card 6's middle ends at x 377; past it, in its row, is the place after the last card.
        #expect(place(500, 200) == 7)
    }

    @Test func belowTheLastRowTheLastRowAnswers() {
        // The last row's band is open at the bottom of the board.
        #expect(place(500, 600) == 7)
        // Under card 4's middle, on its earlier side: before card 4.
        #expect(place(40, 600) == 4)
    }

    @Test func aScrollOfOneRowMovesTheAnswerOneRow() {
        // The same point on the board, with the grid scrolled up by one row (150 pt).
        let point = CGPoint(x: 275, y: 50)
        #expect(GlassPlace.index(at: GlassPlace.content(of: point, scroll: 0), slots: board(), pinned: 0,
                                 middle: middle) == 2)
        #expect(GlassPlace.content(of: point, scroll: 150) == CGPoint(x: 275, y: 200))
        #expect(GlassPlace.index(at: GlassPlace.content(of: point, scroll: 150), slots: board(), pinned: 0,
                                 middle: middle) == 6)
    }

    @Test func withTwoPinnedThePlaceIsNeverBeforeThem() {
        // Before card 0, and between cards 0 and 1: both are in front of the pinned ones.
        #expect(place(-40, 50, pinned: 2) == 2)
        #expect(place(125, 50, pinned: 2) == 2)
        // After the pinned ones the place is as without them.
        #expect(place(275, 50, pinned: 2) == 2)
        #expect(place(425, 50, pinned: 2) == 3)
    }

    @Test func anEmptyBoardGivesPlaceZeroAndNoTarget() {
        #expect(place(275, 50, slots: []) == 0)
        #expect(GlassPlace.target(for: 0, ids: []) == nil)
    }

    @Test func placeZeroIsBeforeTheFirstCard() {
        let ids = (0..<3).map { _ in UUID() }
        #expect(GlassPlace.target(for: 0, ids: ids) == .before(ids[0]))
    }

    @Test func anyOtherPlaceIsAfterTheCardBeforeIt() {
        let ids = (0..<3).map { _ in UUID() }
        #expect(GlassPlace.target(for: 1, ids: ids) == .after(ids[0]))
        // With two pinned, place 2 is after the last pinned card: the front of the unpinned ones.
        #expect(GlassPlace.target(for: 2, ids: ids) == .after(ids[1]))
        // The place after the last card.
        #expect(GlassPlace.target(for: 3, ids: ids) == .after(ids[2]))
    }
}
