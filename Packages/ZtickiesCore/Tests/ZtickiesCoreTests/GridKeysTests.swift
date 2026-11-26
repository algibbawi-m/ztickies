import Testing
@testable import ZtickiesCore

@Suite struct GridKeysTests {
    // Ten cards in rows of four:   0 1 2 3 / 4 5 6 7 / 8 9

    @Test func anArrowSelectsTheFirstCardWhenNoneIsSelected() {
        for arrow in [GridKeys.Arrow.left, .right, .up, .down] {
            #expect(GridKeys.select(from: nil, arrow, count: 10, columns: 4) == 0)
        }
        #expect(GridKeys.select(from: nil, .right, count: 0, columns: 4) == nil)
        // A selection that no longer exists starts again at the first card.
        #expect(GridKeys.select(from: 12, .left, count: 10, columns: 4) == 0)
    }

    @Test func leftAndRightStepOnePlaceAndStopAtTheEnds() {
        #expect(GridKeys.select(from: 0, .right, count: 10, columns: 4) == 1)
        // The end of a row goes on to the start of the next: places are in reading order.
        #expect(GridKeys.select(from: 3, .right, count: 10, columns: 4) == 4)
        #expect(GridKeys.select(from: 4, .left, count: 10, columns: 4) == 3)
        #expect(GridKeys.select(from: 0, .left, count: 10, columns: 4) == 0)
        #expect(GridKeys.select(from: 9, .right, count: 10, columns: 4) == 9)
    }

    @Test func upAndDownStepOneRow() {
        #expect(GridKeys.select(from: 1, .down, count: 10, columns: 4) == 5)
        #expect(GridKeys.select(from: 5, .down, count: 10, columns: 4) == 9)
        #expect(GridKeys.select(from: 5, .up, count: 10, columns: 4) == 1)
        #expect(GridKeys.select(from: 2, .up, count: 10, columns: 4) == 2)
        // Under card 6 the last row has no card: the selection goes to the last one.
        #expect(GridKeys.select(from: 6, .down, count: 10, columns: 4) == 9)
        // In the last row there is nothing below.
        #expect(GridKeys.select(from: 8, .down, count: 10, columns: 4) == 8)
        #expect(GridKeys.select(from: 9, .down, count: 10, columns: 4) == 9)
        // A full last row: straight down, and no further.
        #expect(GridKeys.select(from: 3, .down, count: 8, columns: 4) == 7)
        #expect(GridKeys.select(from: 7, .down, count: 8, columns: 4) == 7)
    }

    @Test func rightToLeftSwapsLeftAndRightOnly() {
        #expect(GridKeys.select(from: 1, .left, count: 10, columns: 4, rightToLeft: true) == 2)
        #expect(GridKeys.select(from: 1, .right, count: 10, columns: 4, rightToLeft: true) == 0)
        #expect(GridKeys.select(from: 1, .down, count: 10, columns: 4, rightToLeft: true) == 5)
        #expect(GridKeys.move(from: 5, .left, pinned: Array(repeating: false, count: 10), columns: 4, rightToLeft: true) == 6)
    }

    @Test func aCardMovesOnePlaceOrOneRow() {
        let loose = Array(repeating: false, count: 10)
        #expect(GridKeys.move(from: 5, .left, pinned: loose, columns: 4) == 4)
        #expect(GridKeys.move(from: 5, .right, pinned: loose, columns: 4) == 6)
        #expect(GridKeys.move(from: 5, .up, pinned: loose, columns: 4) == 1)
        #expect(GridKeys.move(from: 5, .down, pinned: loose, columns: 4) == 9)
        // At the ends there is nowhere to go.
        #expect(GridKeys.move(from: 0, .left, pinned: loose, columns: 4) == nil)
        #expect(GridKeys.move(from: 0, .up, pinned: loose, columns: 4) == nil)
        #expect(GridKeys.move(from: 9, .right, pinned: loose, columns: 4) == nil)
        #expect(GridKeys.move(from: 9, .down, pinned: loose, columns: 4) == nil)
        // A row down that runs off the end stops at the last place.
        #expect(GridKeys.move(from: 7, .down, pinned: loose, columns: 4) == 9)
        #expect(GridKeys.move(from: 12, .left, pinned: loose, columns: 4) == nil)
    }

    @Test func aCardNeverCrossesThePinnedLine() {
        // Three pinned, then seven loose:   P P P 3 / 4 5 6 7 / 8 9
        let pinned = [true, true, true] + Array(repeating: false, count: 7)
        #expect(GridKeys.move(from: 2, .right, pinned: pinned, columns: 4) == nil)
        #expect(GridKeys.move(from: 3, .left, pinned: pinned, columns: 4) == nil)
        #expect(GridKeys.move(from: 1, .down, pinned: pinned, columns: 4) == 2)
        #expect(GridKeys.move(from: 2, .down, pinned: pinned, columns: 4) == nil)
        #expect(GridKeys.move(from: 5, .up, pinned: pinned, columns: 4) == 3)
        #expect(GridKeys.move(from: 3, .up, pinned: pinned, columns: 4) == nil)
        #expect(GridKeys.move(from: 1, .left, pinned: pinned, columns: 4) == 0)
        // The only pinned sticky has no other place.
        #expect(GridKeys.move(from: 0, .right, pinned: [true, false, false], columns: 4) == nil)
    }
}
