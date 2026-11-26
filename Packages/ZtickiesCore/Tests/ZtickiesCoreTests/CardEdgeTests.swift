import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

/// Where the drop sits on a card during a dictation: the centre of the card's top edge, as the card is drawn,
/// with its tilt and the session's lift (plan R6). Board coordinates: origin top-left, y down; a positive tilt
/// turns clockwise on screen.
struct CardEdgeTests {
    private func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }

    @Test func anUprightCardAtRestHasItsTopCentreHalfASideAboveItsCentre() {
        let point = CardEdge.topCentre(of: CGPoint(x: 300, y: 400), side: 200, tilt: 0, scale: 1, rise: 0)
        #expect(near(point, CGPoint(x: 300, y: 300)))
    }

    @Test func theLiftGrowsTheCardAboutItsCentreAndRaisesIt() {
        // 1.03 × 100 = 103 above the centre, then 3 more.
        let point = CardEdge.topCentre(of: CGPoint(x: 300, y: 400), side: 200, tilt: 0, scale: 1.03, rise: 3)
        #expect(near(point, CGPoint(x: 300, y: 294)))
    }

    @Test func aClockwiseTiltMovesTheTopCentreToTheRight() {
        // Turned 90° clockwise, the top edge faces right.
        let point = CardEdge.topCentre(of: CGPoint(x: 300, y: 400), side: 200, tilt: 90, scale: 1, rise: 0)
        #expect(near(point, CGPoint(x: 400, y: 400)))
    }

    @Test func theRiseIsInTheCardsOwnTurnedFrame() {
        // The rise is drawn before the turn, so it turns with the card: at 90° it points right.
        let point = CardEdge.topCentre(of: CGPoint(x: 300, y: 400), side: 200, tilt: 90, scale: 1.03, rise: 3)
        #expect(near(point, CGPoint(x: 406, y: 400)))
    }

    @Test func aSmallTiltMatchesTheTurnByHand() {
        let tilt = 4.0, angle = tilt * .pi / 180, reach: CGFloat = 1.03 * 100 + 3
        let point = CardEdge.topCentre(of: CGPoint(x: 300, y: 400), side: 200, tilt: tilt, scale: 1.03, rise: 3)
        #expect(near(point, CGPoint(x: 300 + reach * sin(angle), y: 400 - reach * cos(angle))))
    }
}
