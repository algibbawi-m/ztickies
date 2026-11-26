import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

/// Where the words go when a dictation starts with the board open (design 1, plan R2).
///
/// The board in these tests is 1000 × 800, origin top-left, y down. The toolbar is the rectangle x 400 to 600,
/// y 10 to 60. Every card is 100 pt square. A card's paper is the square around its lean centre, moved up by
/// the scroll and turned by its tilt. A positive tilt turns the card clockwise on the screen, as SwiftUI's
/// `rotationEffect` does in a y-down space.
struct BoardTargetTests {
    private let board = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let toolbar = CGRect(x: 400, y: 10, width: 200, height: 50)

    /// A card whose slot is the 100 pt square at the centre, unless a lean moves the centre off it.
    private func card(_ x: CGFloat, _ y: CGFloat, tilt: Double = 0, slotCentre: CGPoint? = nil) -> BoardTarget.Card {
        let slot = slotCentre ?? CGPoint(x: x, y: y)
        return BoardTarget.Card(slot: CGRect(x: slot.x - 50, y: slot.y - 50, width: 100, height: 100),
                                center: CGPoint(x: x, y: y), tilt: tilt)
    }

    private func decide(_ pointer: CGPoint?, cards: [BoardTarget.Card] = [], scroll: CGFloat = 0,
                        toast: CGRect? = nil, focusOpen: Bool = false) -> BoardTarget.Kind {
        BoardTarget.decide(pointer: pointer, board: board, cards: cards, scroll: scroll, toolbar: toolbar,
                           toast: toast, focusOpen: focusOpen)
    }

    @Test func focusWinsOverAll() {
        let cards = [card(150, 150)]
        #expect(decide(CGPoint(x: 150, y: 150), cards: cards, focusOpen: true) == .caret)
        #expect(decide(CGPoint(x: 500, y: 30), cards: cards, focusOpen: true) == .caret)
        #expect(decide(nil, cards: cards, focusOpen: true) == .caret)
    }

    @Test func aPointerOnAnotherScreenGivesElsewhere() {
        #expect(decide(nil, cards: [card(150, 150)]) == .elsewhere)
    }

    @Test func aPointOutsideTheBoardGivesElsewhere() {
        #expect(decide(CGPoint(x: -1, y: 300)) == .elsewhere)
        #expect(decide(CGPoint(x: 1200, y: 300)) == .elsewhere)
        #expect(decide(CGPoint(x: 300, y: 801)) == .elsewhere)
    }

    @Test func theBoardsFirstEdgeIsInsideAndItsLastEdgeIsNot() {
        #expect(decide(CGPoint(x: 0, y: 0)) == .glass(CGPoint(x: 0, y: 0)))
        #expect(decide(CGPoint(x: 1000, y: 300)) == .elsewhere)
        #expect(decide(CGPoint(x: 300, y: 800)) == .elsewhere)
        #expect(decide(CGPoint(x: 999, y: 799)) == .glass(CGPoint(x: 999, y: 799)))
    }

    @Test func aToastOverACardGivesGlass() {
        // The card's paper runs x 100 to 200, y 100 to 200; the toast covers y 120 to 150 of it.
        let toast = CGRect(x: 100, y: 120, width: 100, height: 30)
        #expect(decide(CGPoint(x: 150, y: 130), cards: [card(150, 150)], toast: toast) == .glass(CGPoint(x: 150, y: 130)))
        // Just under the toast, the card again.
        #expect(decide(CGPoint(x: 150, y: 150), cards: [card(150, 150)], toast: toast) == .card(0))
    }

    @Test func aToastOverTheToolbarGivesGlass() {
        let toast = CGRect(x: 450, y: 20, width: 100, height: 20)
        #expect(decide(CGPoint(x: 500, y: 30), toast: toast) == .glass(CGPoint(x: 500, y: 30)))
    }

    @Test func theToolbarOverACardGivesToolbar() {
        // The card's paper runs x 400 to 500, y 0 to 100; the toolbar covers y 10 to 60 of it.
        let cards = [card(450, 50)]
        #expect(decide(CGPoint(x: 450, y: 30), cards: cards) == .toolbar)
        // The toolbar's first edge is in it, its last edge is not.
        #expect(decide(CGPoint(x: 400, y: 10), cards: cards) == .toolbar)
        #expect(decide(CGPoint(x: 450, y: 60), cards: cards) == .card(0))
        #expect(decide(CGPoint(x: 600, y: 30)) == .glass(CGPoint(x: 600, y: 30)))
    }

    @Test func aPointInsideACardTurnedByFourDegreesButOutsideItsUprightSquareGivesThatCard() {
        // Centre (500, 400). The point is 52 right of the centre and 40 up: past the upright square's right
        // edge (50). In the card's own frame, turned back by 4°: x = 52 cos 4° + (−40) sin 4° = 51.873 − 2.790
        // = 49.08, y = −52 sin 4° + (−40) cos 4° = −3.627 − 39.903 = −43.53. Both are inside ±50.
        let point = CGPoint(x: 552, y: 360)
        #expect(decide(point, cards: [card(500, 400, tilt: 4)]) == .card(0))
        #expect(decide(point, cards: [card(500, 400, tilt: 0)]) == .glass(point))
    }

    @Test func aPointInsideTheUprightSquareButOutsideTheTurnedCardGivesGlass() {
        // 48 left of the centre and 48 up: inside the upright square. Turned back by 4°:
        // x = (−48) cos 4° + (−48) sin 4° = −47.883 − 3.348 = −51.23, past the left edge (−50).
        let point = CGPoint(x: 452, y: 352)
        #expect(decide(point, cards: [card(500, 400, tilt: 4)]) == .glass(point))
        #expect(decide(point, cards: [card(500, 400, tilt: 0)]) == .card(0))
    }

    @Test func twoOverlappingCardsGiveTheLaterOne() {
        // Card 0 runs x 150 to 250, card 1 runs x 210 to 310.
        let cards = [card(200, 200), card(260, 200)]
        #expect(decide(CGPoint(x: 230, y: 200), cards: cards) == .card(1))
        #expect(decide(CGPoint(x: 160, y: 200), cards: cards) == .card(0))
        #expect(decide(CGPoint(x: 300, y: 200), cards: cards) == .card(1))
    }

    @Test func theLeanCentreNotTheSlotPlacesThePaper() {
        // The slot is x 100 to 200; the lean moves the paper to x 120 to 220.
        let cards = [card(170, 150, slotCentre: CGPoint(x: 150, y: 150))]
        #expect(decide(CGPoint(x: 210, y: 150), cards: cards) == .card(0))
        #expect(decide(CGPoint(x: 110, y: 150), cards: cards) == .glass(CGPoint(x: 110, y: 150)))
    }

    @Test func aScrolledGridGivesTheCardUnderThePointerAfterTheScroll() {
        // The card sits at y 300 to 400 in the grid. Scrolled by 150 it shows at y 150 to 250.
        let cards = [card(150, 350)]
        #expect(decide(CGPoint(x: 150, y: 200), cards: cards, scroll: 150) == .card(0))
        #expect(decide(CGPoint(x: 150, y: 200), cards: cards, scroll: 0) == .glass(CGPoint(x: 150, y: 200)))
        #expect(decide(CGPoint(x: 150, y: 350), cards: cards, scroll: 150) == .glass(CGPoint(x: 150, y: 350)))
    }

    @Test func aCardsFirstEdgeIsOnItAndItsLastEdgeIsNot() {
        // Scrolled by 150, the card's paper runs y 150 to 250 and x 100 to 200.
        let cards = [card(150, 350)]
        #expect(decide(CGPoint(x: 150, y: 150), cards: cards, scroll: 150) == .card(0))
        #expect(decide(CGPoint(x: 150, y: 250), cards: cards, scroll: 150) == .glass(CGPoint(x: 150, y: 250)))
        #expect(decide(CGPoint(x: 100, y: 200), cards: cards, scroll: 150) == .card(0))
        #expect(decide(CGPoint(x: 200, y: 200), cards: cards, scroll: 150) == .glass(CGPoint(x: 200, y: 200)))
    }

    @Test func aPointInAGapGivesGlassAtThatBoardPoint() {
        // Card 0 runs x 100 to 200, card 1 x 250 to 350. The glass point stays in board coordinates.
        let cards = [card(150, 150), card(300, 150)]
        #expect(decide(CGPoint(x: 225, y: 150), cards: cards) == .glass(CGPoint(x: 225, y: 150)))
        #expect(decide(CGPoint(x: 225, y: 150), cards: cards, scroll: 40) == .glass(CGPoint(x: 225, y: 150)))
    }
}
