import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

/// Swap on drop (SPATIAL.md 4.5): the middle of a card trades, a gap slides in, and the board answers
/// only when the card slows down.
///
/// The board in these tests: cards 100 pt square, 150 pt apart, four to a row. Card j's centre is at
/// x = 150 × column + 50, y = 150 × row + 50. With the middle at 27 % each way, card 1's middle runs from
/// x 173 to 227, and the gap between cards 1 and 2 from 227 to 323. The keep margin is 6 pt.
struct DropZonesTests {
    private let rule = DropRule(middle: 0.27, keep: 0.06, answerSpeed: 350)

    private func board(_ count: Int, columns: Int = 4, rightToLeft: Bool = false) -> [CGRect] {
        (0..<count).map { index in
            let column = CGFloat(index % columns), row = CGFloat(index / columns)
            let x = rightToLeft ? CGFloat(columns - 1) * 150 - column * 150 : column * 150
            return CGRect(x: x, y: row * 150, width: 100, height: 100)
        }
    }

    private func answer(_ slots: [CGRect], home: Int, at x: CGFloat, _ y: CGFloat, current: DropIntent = .stay,
                        speed: Double = 0, range: ClosedRange<Int>? = nil,
                        mayTrade: (Int, Int) -> Bool = { _, _ in true }) -> DropIntent {
        Rearrange.intent(current: current, carried: CGPoint(x: x, y: y), zones: DropZones(slots: slots, middle: rule.middle),
                         moving: [home], range: range ?? 0...(slots.count - 1), speed: speed, rule: rule,
                         mayTrade: mayTrade)
    }

    // MARK: Zones and their edges

    @Test func theMiddleRunsTwentySevenPercentEachWayAndItsEdgesBelongToIt() {
        let slots = board(8)
        // Card 1's middle: 173 to 227, the edges included.
        #expect(answer(slots, home: 7, at: 173, 50) == .swap(1))
        #expect(answer(slots, home: 7, at: 200, 50) == .swap(1))
        #expect(answer(slots, home: 7, at: 227, 50) == .swap(1))
        // Just outside each edge: the gap on that side.
        #expect(answer(slots, home: 7, at: 172.5, 50) == .insert(1))
        #expect(answer(slots, home: 7, at: 227.5, 50) == .insert(2))
    }

    @Test func aGapRunsFromOneMiddleToTheNext() {
        let slots = board(8)
        // Between cards 1 and 2: the first and the last point of the gap, and its middle.
        #expect(answer(slots, home: 7, at: 227.5, 50) == .insert(2))
        #expect(answer(slots, home: 7, at: 275, 50) == .insert(2))
        #expect(answer(slots, home: 7, at: 322.5, 50) == .insert(2))
        #expect(answer(slots, home: 7, at: 323, 50) == .swap(2))
    }

    @Test func theRowStartAndRowEndGapsAreOneBoundary() {
        let slots = board(8)
        // Before the first card of the board.
        #expect(answer(slots, home: 7, at: 22.5, 50) == .insert(0))
        #expect(answer(slots, home: 7, at: -400, 50) == .insert(0))
        // After the last card of row 0, and before the first of row 1: the same place, between cards 3 and 4.
        #expect(answer(slots, home: 7, at: 527.5, 50) == .insert(4))
        #expect(answer(slots, home: 7, at: 2_000, 50) == .insert(4))
        #expect(answer(slots, home: 7, at: 22.5, 200) == .insert(4))
        #expect(answer(slots, home: 0, at: 527.5, 50) == .insert(3))
        #expect(answer(slots, home: 0, at: 22.5, 200) == .insert(3))
    }

    @Test func aMiddleTakesTheFullHeightOfItsRow() {
        let slots = board(8)
        // Rows meet half-way between their centres, at y 125; above the first row and below the last count too.
        #expect(answer(slots, home: 7, at: 200, 124.5) == .swap(1))
        #expect(answer(slots, home: 7, at: 200, 125.5) == .swap(5))
        #expect(answer(slots, home: 7, at: 200, -300) == .swap(1))
        #expect(answer(slots, home: 0, at: 200, 900) == .swap(5))
    }

    // MARK: Home

    @Test func homesOwnMiddleAndBothGapsBesideItChangeNothing() {
        let slots = board(8)
        #expect(answer(slots, home: 2, at: 350, 50) == .stay)
        #expect(answer(slots, home: 2, at: 250, 50) == .stay)
        #expect(answer(slots, home: 2, at: 400, 50) == .stay)
        // Coming back to home from elsewhere: its own middle is "stay", never a trade with itself.
        #expect(answer(slots, home: 2, at: 350, 50, current: .swap(5)) == .stay)
        #expect(answer(slots, home: 2, at: 350, 50, current: .insert(5)) == .stay)
        // Their outer edges, and just past them (from another answer, so the keep margin plays no part).
        #expect(answer(slots, home: 2, at: 227.5, 50, current: .swap(5)) == .stay)
        #expect(answer(slots, home: 2, at: 227, 50, current: .swap(5)) == .swap(1))
        #expect(answer(slots, home: 2, at: 472.5, 50, current: .swap(5)) == .stay)
        #expect(answer(slots, home: 2, at: 473, 50, current: .swap(5)) == .swap(3))
        // Carried out from home, the answer changes only 6 pt past those edges.
        #expect(answer(slots, home: 2, at: 222, 50) == .stay)
        #expect(answer(slots, home: 2, at: 220, 50) == .swap(1))
        #expect(answer(slots, home: 2, at: 478, 50) == .stay)
        #expect(answer(slots, home: 2, at: 480, 50) == .swap(3))
    }

    // MARK: Far from home

    @Test func aFarGapGivesThePlaceBetweenItsTwoCardsInBothDirections() {
        let slots = board(8)
        // Carried back from place 5 to between cards 1 and 2: it becomes the third card.
        let back = answer(slots, home: 5, at: 275, 50)
        #expect(back == .insert(2))
        #expect(Rearrange.order(count: 8, moving: [5], gap: 2) == [0, 1, 5, 2, 3, 4, 6, 7])
        // Carried on from place 1 to between cards 5 and 6.
        let on = answer(slots, home: 1, at: 275, 200)
        #expect(on == .insert(5))
        #expect(Rearrange.order(count: 8, moving: [1], gap: 5) == [0, 2, 3, 4, 5, 1, 6, 7])
        // While a place is open the cards between slide one place along.
        #expect(Rearrange.places(count: 8, moving: [5], intent: back) == [0, 1, 3, 4, 5, 2, 6, 7])
    }

    @Test func theMiddleOfAFarCardTradesAndNothingElseMoves() {
        let slots = board(8)
        let intent = answer(slots, home: 1, at: 350, 200)
        #expect(intent == .swap(6))
        // Until the drop, every card keeps its place: the ready card is drawn from its own.
        #expect(Rearrange.places(count: 8, moving: [1], intent: intent) == Array(0..<8))
        #expect(Rearrange.places(count: 8, moving: [1], intent: .stay) == Array(0..<8))
    }

    // MARK: The keep margin

    @Test func leavingAGapKeepsTheAnswerForSixPercentOfTheSide() {
        let slots = board(8)
        // Over the gap between 1 and 2 (place 2 open), then into card 1's middle.
        #expect(answer(slots, home: 5, at: 222, 50, current: .insert(2)) == .insert(2))
        #expect(answer(slots, home: 5, at: 220, 50, current: .insert(2)) == .swap(1))
        // Without the earlier answer the same point is card 1's middle.
        #expect(answer(slots, home: 5, at: 222, 50) == .swap(1))
        // Down into the next row, within the margin and past it.
        #expect(answer(slots, home: 5, at: 275, 130, current: .insert(2)) == .insert(2))
        #expect(answer(slots, home: 5, at: 275, 132, current: .insert(2)) == .stay)
    }

    @Test func theOpenPlaceAndItsGapKeepTheAnswer() {
        let slots = board(8)
        // Place 2 is open: it shows where card 2 was. Over it, the answer stays, not "trade with card 2".
        #expect(answer(slots, home: 5, at: 350, 50, current: .insert(2)) == .insert(2))
        #expect(answer(slots, home: 5, at: 377, 50, current: .insert(2)) == .insert(2))
        // Past the open place by less than the margin, then by more.
        #expect(answer(slots, home: 5, at: 382, 50, current: .insert(2)) == .insert(2))
        #expect(answer(slots, home: 5, at: 384, 50, current: .insert(2)) == .insert(3))
        // The open place is on the home side of the gap: carried on (home 1, gap between 5 and 6) it is card 5's.
        #expect(answer(slots, home: 1, at: 200, 200, current: .insert(5)) == .insert(5))
        #expect(answer(slots, home: 1, at: 350, 200, current: .insert(5)) == .swap(6))
    }

    @Test func leavingAMiddleKeepsTheAnswerForSixPercentOfTheSide() {
        let slots = board(8)
        #expect(answer(slots, home: 7, at: 232, 50, current: .swap(1)) == .swap(1))
        #expect(answer(slots, home: 7, at: 234, 50, current: .swap(1)) == .insert(2))
        #expect(answer(slots, home: 7, at: 168, 50, current: .swap(1)) == .swap(1))
        #expect(answer(slots, home: 7, at: 166, 50, current: .swap(1)) == .insert(1))
    }

    // MARK: Speed

    @Test func aboveTheSpeedLimitTheLastAnswerIsHeld() {
        let slots = board(8)
        #expect(answer(slots, home: 1, at: 350, 200, current: .insert(3), speed: 351) == .insert(3))
        #expect(answer(slots, home: 1, at: 350, 200, current: .stay, speed: 2_000) == .stay)
        #expect(answer(slots, home: 1, at: 350, 200, current: .insert(3), speed: 350) == .swap(6))
        // At rest the board answers.
        #expect(answer(slots, home: 1, at: 350, 200, current: .insert(3), speed: 0) == .swap(6))
    }

    @Test func aReleaseDecidesByPositionWhateverTheSpeed() {
        let zones = DropZones(slots: board(8), middle: rule.middle)
        func drop(_ x: CGFloat, _ y: CGFloat, _ held: DropIntent) -> DropIntent {
            Rearrange.dropIntent(current: held, carried: CGPoint(x: x, y: y), zones: zones, moving: [1], range: 0...7,
                                 rule: rule, mayTrade: { _, _ in true })
        }
        // A quick flick: the board still holds "stay" from the pick-up.
        #expect(drop(350, 200, .stay) == .swap(6))
        #expect(drop(275, 200, .stay) == .insert(5))
        #expect(drop(250, 50, .swap(6)) == .stay)
    }

    // MARK: The pinned wall and "may these two trade?"

    @Test func thereIsNoTradeAcrossThePinnedWallAndTheGapStopsThere() {
        let slots = board(8)
        let pinned = [true, true, false, false, false, false, false, false]
        let sameSide = Rearrange.sameSide(pinned: pinned)
        let unpinned = Rearrange.range(pinned: pinned, moving: [4])
        // An unpinned card over a pinned card's middle, or a gap among the pinned: first among the unpinned.
        #expect(answer(slots, home: 4, at: 50, 50, range: unpinned, mayTrade: sameSide) == .insert(2))
        #expect(answer(slots, home: 4, at: 200, 50, range: unpinned, mayTrade: sameSide) == .insert(2))
        #expect(answer(slots, home: 4, at: 125, 50, range: unpinned, mayTrade: sameSide) == .insert(2))
        // A pinned card over the unpinned: last among the pinned, which for card 1 is home.
        let pinnedRange = Rearrange.range(pinned: pinned, moving: [0])
        #expect(answer(slots, home: 0, at: 350, 200, range: pinnedRange, mayTrade: sameSide) == .insert(1))
        #expect(answer(slots, home: 1, at: 350, 200, range: 0...1, mayTrade: sameSide) == .stay)
        // Two pinned cards may trade, and so may two unpinned.
        #expect(answer(slots, home: 1, at: 50, 50, range: 0...1, mayTrade: sameSide) == .swap(0))
        #expect(answer(slots, home: 4, at: 350, 200, range: unpinned, mayTrade: sameSide) == .swap(6))
    }

    @Test func aMiddleThatMayNotTradeActsAsTheNearerGap() {
        let slots = board(8)
        let never: (Int, Int) -> Bool = { _, _ in false }
        #expect(answer(slots, home: 7, at: 190, 50, mayTrade: never) == .insert(1))
        #expect(answer(slots, home: 7, at: 210, 50, mayTrade: never) == .insert(2))
        // The question is asked about the carried card and the card under it.
        var asked: [[Int]] = []
        _ = answer(slots, home: 7, at: 200, 50, mayTrade: { asked.append([$0, $1]); return true })
        #expect(asked == [[7, 1]])
    }

    @Test func aGroupNeverTrades() {
        // A carried group (a whole string, later): a card's middle is the nearer gap, and the group's own middles stay.
        let zones = DropZones(slots: board(8), middle: rule.middle)
        func group(at x: CGFloat, _ y: CGFloat) -> DropIntent {
            Rearrange.intent(current: .stay, carried: CGPoint(x: x, y: y), zones: zones, moving: [1, 2], range: 0...6,
                             speed: 0, rule: rule, mayTrade: { _, _ in true })
        }
        #expect(group(at: 340, 200) == .insert(4))
        #expect(group(at: 360, 200) == .insert(5))
        #expect(group(at: 350, 50) == .stay)
    }

    // MARK: Boards of every shape

    @Test func theFirstAndTheLastCard() {
        let slots = board(8)
        #expect(answer(slots, home: 0, at: 0, 50) == .stay)
        #expect(answer(slots, home: 0, at: 125, 50) == .stay)
        #expect(answer(slots, home: 0, at: 500, 50) == .swap(3))
        #expect(answer(slots, home: 0, at: 0, 200) == .insert(3))
        #expect(answer(slots, home: 7, at: 2_000, 200) == .stay)
        #expect(answer(slots, home: 7, at: 425, 200) == .stay)
        #expect(answer(slots, home: 7, at: 275, 200) == .insert(6))
        #expect(answer(slots, home: 7, at: 50, 50) == .swap(0))
    }

    @Test func aShortLastRow() {
        let slots = board(6)
        // Row 1 has cards 4 and 5. Where cards 6 and 7 would be, the gap after the last card.
        #expect(answer(slots, home: 0, at: 350, 200) == .insert(5))
        #expect(answer(slots, home: 0, at: 1_000, 200) == .insert(5))
        #expect(answer(slots, home: 0, at: 200, 200) == .swap(5))
        #expect(answer(slots, home: 5, at: 350, 200) == .stay)
        #expect(answer(slots, home: 5, at: 350, 50) == .swap(2))
    }

    @Test func aOneRowBoard() {
        let slots = board(3)
        #expect(answer(slots, home: 0, at: 350, 600) == .swap(2))
        #expect(answer(slots, home: 0, at: 500, -600) == .insert(2))
        #expect(answer(slots, home: 2, at: -50, 50) == .insert(0))
    }

    @Test func aBoardOfTwoCards() {
        let slots = board(2)
        #expect(answer(slots, home: 0, at: 200, 50) == .swap(1))
        #expect(answer(slots, home: 0, at: 125, 50) == .stay)
        #expect(answer(slots, home: 0, at: 300, 50) == .insert(1))
        #expect(answer(slots, home: 1, at: -30, 50) == .insert(0))
        #expect(answer(slots, home: 1, at: 50, 50) == .swap(0))
        #expect(Rearrange.intent(current: .stay, carried: .zero, zones: DropZones(slots: [], middle: 0.27), moving: [0],
                                 range: 0...0, speed: 0, rule: rule, mayTrade: { _, _ in true }) == .stay)
    }

    @Test func rightToLeftSlotsReadFromTheRight() {
        // Card 0 is on the right; card 1 is to its left.
        let slots = board(8, rightToLeft: true)
        #expect(answer(slots, home: 7, at: 200, 50) == .swap(2))
        #expect(answer(slots, home: 7, at: 300, 50) == .insert(2))  // between card 1 (middle 323–377) and card 2
        #expect(answer(slots, home: 7, at: 425, 50) == .insert(1))
        #expect(answer(slots, home: 7, at: 600, 50) == .insert(0))
        #expect(answer(slots, home: 7, at: -30, 50) == .insert(4))
        #expect(answer(slots, home: 7, at: 600, 200) == .insert(4))
        #expect(answer(slots, home: 5, at: 275, 200) == .stay)
        // The open place (card 1's) and its gap, with the margin, run from x 317 to 479.
        #expect(answer(slots, home: 5, at: 320, 50, current: .insert(1)) == .insert(1))
        #expect(answer(slots, home: 5, at: 315, 50, current: .insert(1)) == .insert(2))
        // A row of one card takes the direction of the others.
        let lonely = board(5, rightToLeft: true)
        #expect(answer(lonely, home: 0, at: 300, 200) == .insert(4))
        #expect(answer(lonely, home: 0, at: 600, 200) == .insert(3))
    }
}
