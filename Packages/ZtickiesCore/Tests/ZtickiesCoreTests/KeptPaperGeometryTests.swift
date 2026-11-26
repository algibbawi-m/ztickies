import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Visual pass block 5: a card's picture turning into the floating sticky's paper, and the launch question's place.
@Suite struct KeptPaperGeometryTests {
    private func close(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }

    @Test func noTurnLeavesThePointWhereItIs() {
        let point = CGPoint(x: 40, y: 70)
        #expect(close(KeptPaperGeometry.turned(point, about: CGPoint(x: 10, y: 10), degrees: 0), point))
    }

    /// Top-left coordinates, y down: a positive turn is clockwise on screen, as SwiftUI's `rotationEffect`.
    @Test func aQuarterTurnIsClockwiseOnScreen() {
        let turned = KeptPaperGeometry.turned(CGPoint(x: 10, y: 0), about: .zero, degrees: 90)
        #expect(close(turned, CGPoint(x: 0, y: 10)))
    }

    @Test func anUnturnedPaperHangsAboutItsOwnMiddle() {
        let frame = CGRect(x: 100, y: 200, width: 264, height: 60)
        #expect(close(KeptPaperGeometry.hangingCentre(frame, degrees: 0), CGPoint(x: 232, y: 230)))
    }

    /// The floating paper turns about the middle of its top edge: turned a quarter clockwise, its middle is left of
    /// that point by half its height.
    @Test func aTurnedPaperHangsFromTheMiddleOfItsTopEdge() {
        let frame = CGRect(x: 100, y: 200, width: 264, height: 60)
        #expect(close(KeptPaperGeometry.hangingCentre(frame, degrees: 90), CGPoint(x: 202, y: 200)))
    }

    @Test func aSmallTiltMovesTheMiddleALittleSideways() {
        let frame = CGRect(x: 0, y: 0, width: 264, height: 100)
        let centre = KeptPaperGeometry.hangingCentre(frame, degrees: 2)
        #expect(centre.x < 132 && centre.x > 130)
        #expect(centre.y < 50 && centre.y > 49.9)
    }

    private let metrics = ListeningMetrics(dropSize: 44, dropGap: 8, slipWidth: 320, slipGap: 8, slipMaxHeight: 132,
                                           chipHeight: 36, chipButtonWidth: 150, margin: 16)

    /// The question is in the listening chip's place: its top where the chip's top is, centred on the screen.
    @Test func theQuestionSitsInTheListeningChipsPlace() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let chip = ListeningGeometry(screenFrame: screen, topInset: 32, metrics: metrics).chipFrame
        let place = KeptQuestionLayout(screenFrame: screen, topInset: 32, metrics: metrics,
                                       size: CGSize(width: 430, height: 36))
        #expect(place.capsule == CGRect(x: 649, y: chip.maxY - 36, width: 430, height: 36))
    }

    /// The window reaches the screen's top, so the capsule can drop in from the edge, and holds its shadow's margin.
    @Test func theWindowReachesTheTopAndHoldsTheCapsuleWithItsMargin() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let place = KeptQuestionLayout(screenFrame: screen, topInset: 32, metrics: metrics,
                                       size: CGSize(width: 430, height: 36))
        #expect(place.window.maxY == screen.maxY)
        #expect(place.window == CGRect(x: 649 - 16, y: place.capsule.minY - 16, width: 430 + 32,
                                       height: screen.maxY - place.capsule.minY + 16))
        #expect(place.capsule.minY - place.window.minY == 16)
    }

    @Test func aNarrowScreenKeepsTheCapsuleInsideItsMargins() {
        let screen = CGRect(x: 2000, y: 100, width: 400, height: 800)
        let place = KeptQuestionLayout(screenFrame: screen, topInset: 0, metrics: metrics,
                                       size: CGSize(width: 430, height: 36))
        #expect(place.capsule.minX == 2016)
        #expect(place.capsule.width == 368)
        #expect(place.window.minX >= screen.minX && place.window.maxX <= screen.maxX)
    }

    /// The capsule's origin within its window, top-left coordinates, as SwiftUI lays it out.
    @Test func theCapsuleIsPlacedInTheWindowsOwnPoints() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let place = KeptQuestionLayout(screenFrame: screen, topInset: 32, metrics: metrics,
                                       size: CGSize(width: 430, height: 36))
        #expect(place.local == CGRect(x: 16, y: place.window.maxY - place.capsule.maxY, width: 430, height: 36))
    }
}
