import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Where the listening drop, its slip and a chip sit when Ztickies is closed (INTEGRATIONS 2.3, "Closed"):
/// the drop's top `dropGap` under T, centred; the slip `slipGap` under the drop.
@Suite struct ListeningGeometryTests {
    private let metrics = ListeningMetrics(dropSize: 44, dropGap: 8, slipWidth: 320, slipGap: 8, slipMaxHeight: 132,
                                           chipHeight: 36, chipButtonWidth: 150, margin: 16)

    @Test func theDropSitsUnderTCentredOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let g = ListeningGeometry(screenFrame: screen, topInset: 32, metrics: metrics)
        #expect(g.dropFrame == CGRect(x: 842, y: 1117 - 32 - 8 - 44, width: 44, height: 44))
        #expect(g.slipFrame == CGRect(x: 704, y: g.dropFrame.minY - 8 - 132, width: 320, height: 132))
        #expect(g.chipFrame == CGRect(x: 704, y: g.slipFrame.maxY - 36, width: 320, height: 36))
        #expect(g.chipButtonFrame == CGRect(x: 874, y: g.chipFrame.minY, width: 150, height: 36))
    }

    @Test func theWindowReachesTheScreenTopAndHoldsEverythingWithItsMargin() {
        let screen = CGRect(x: -1440, y: 200, width: 1440, height: 900)
        let g = ListeningGeometry(screenFrame: screen, topInset: 24, metrics: metrics)
        #expect(g.windowFrame.maxY == screen.maxY)
        #expect(g.windowFrame.midX == screen.midX)
        #expect(g.windowFrame.width == 352)
        #expect(g.windowFrame.height == 232)
        for part in [g.dropFrame, g.slipFrame, g.chipFrame, g.chipButtonFrame] {
            #expect(g.windowFrame.contains(part))
        }
    }

    @Test func localFramesHaveATopLeftOrigin() {
        let g = ListeningGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), topInset: 0, metrics: metrics)
        #expect(g.local(g.dropFrame) == CGRect(x: 154, y: 8, width: 44, height: 44))
        #expect(g.local(g.slipFrame) == CGRect(x: 16, y: 60, width: 320, height: 132))
        #expect(g.local(g.chipFrame) == CGRect(x: 16, y: 60, width: 320, height: 36))
    }

    @Test func clicksAreTakenOnlyOverTheDropInAMenuSessionAndOverTheChipButton() {
        let g = ListeningGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), topInset: 0, metrics: metrics)
        let drop = CGPoint(x: g.dropFrame.midX, y: g.dropFrame.midY)
        let button = CGPoint(x: g.chipButtonFrame.midX, y: g.chipButtonFrame.midY)
        let chipText = CGPoint(x: g.chipFrame.minX + 10, y: g.chipFrame.midY)
        let slip = CGPoint(x: g.slipFrame.midX, y: g.slipFrame.minY + 4)
        #expect(!g.acceptsClick(at: drop, dropCancels: false, chipHasButton: false))
        #expect(g.acceptsClick(at: drop, dropCancels: true, chipHasButton: false))
        #expect(!g.acceptsClick(at: button, dropCancels: true, chipHasButton: false))
        #expect(g.acceptsClick(at: button, dropCancels: false, chipHasButton: true))
        #expect(!g.acceptsClick(at: chipText, dropCancels: true, chipHasButton: true))
        #expect(!g.acceptsClick(at: slip, dropCancels: true, chipHasButton: true))
    }

    @Test func aNarrowScreenNarrowsTheSlipAndTheChip() {
        let g = ListeningGeometry(screenFrame: CGRect(x: 0, y: 0, width: 300, height: 600), topInset: 0, metrics: metrics)
        #expect(g.slipFrame.width == 268)
        #expect(g.chipFrame.width == g.slipFrame.width)
        #expect(g.chipButtonFrame.maxX == g.chipFrame.maxX)
        #expect(g.windowFrame.width == 300)
    }

    @Test func aHeldChipSitsBelowThePointerOnItsScreen() {
        let screen = CGRect(x: -1440, y: 200, width: 1440, height: 900)
        let point = CGPoint(x: -1000, y: 800)
        let g = ListeningGeometry(screenFrame: screen, topInset: 0, metrics: metrics, chipAt: point)
        #expect(g.chipFrame == CGRect(x: -1160, y: 756, width: 320, height: 36))
        #expect(g.windowFrame.contains(g.chipFrame))
        #expect(g.local(g.chipFrame).origin == CGPoint(x: 16, y: 16))
        #expect(!g.acceptsClick(at: CGPoint(x: g.chipFrame.midX, y: g.chipFrame.midY),
                                dropCancels: false, chipHasButton: false))
    }

    @Test func aHeldChipFitsAtBothScreenEdgesAndMovesAboveThePointerAtTheBottom() {
        let screen = CGRect(x: -1440, y: -900, width: 1440, height: 900)
        let lowerLeft = ListeningGeometry(screenFrame: screen, topInset: 0, metrics: metrics,
                                          chipAt: CGPoint(x: -1439, y: -899))
        #expect(lowerLeft.chipFrame.minX == screen.minX + metrics.margin)
        #expect(lowerLeft.chipFrame.minY >= -899 + metrics.slipGap)
        #expect(screen.contains(lowerLeft.windowFrame))

        let upperRight = ListeningGeometry(screenFrame: screen, topInset: 0, metrics: metrics,
                                           chipAt: CGPoint(x: -1, y: 0))
        #expect(upperRight.chipFrame.maxX == screen.maxX - metrics.margin)
        #expect(upperRight.chipFrame.maxY <= screen.maxY - metrics.margin)
        #expect(screen.contains(upperRight.windowFrame))
    }

}
