import CoreGraphics
import Testing
@testable import ZtickiesCore

private let metrics = OverlayMetrics(windowWidth: 800, windowDepth: 420, peekWidth: 280,
                                     peekHeight: 136, peekGap: 8, screenMargin: 160,
                                     keepAlivePadding: 16, beadWidth: 36, beadHeight: 4)

@Test func overlayUsesGlobalPointsAndNotchBottom() {
    let screen = CGRect(x: -1728, y: 100, width: 1728, height: 1117)
    let geometry = OverlayGeometry(screenFrame: screen, topInset: 32, hasNotch: true, metrics: metrics)
    #expect(geometry.windowFrame == CGRect(x: -1264, y: 765, width: 800, height: 452))
    #expect(geometry.peekFrame == CGRect(x: -1004, y: 1041, width: 280, height: 136))
    #expect(geometry.beadFrame.maxY == screen.maxY - 32)
    #expect(geometry.beadFrame.height == 4)
}

@Test func openPeekAcceptsTriggerAndBridgeButKeepsPaddingPassive() {
    let geometry = OverlayGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800),
                                   topInset: 0, hasNotch: false, metrics: metrics)
    let hotZone = CGRect(x: 530, y: 798, width: 220, height: 2)
    #expect(geometry.keepsPeekAlive(at: CGPoint(x: 640, y: 800), hotZone: hotZone))
    #expect(geometry.keepsPeekAlive(at: CGPoint(x: 640, y: 796), hotZone: hotZone))
    #expect(geometry.keepsPeekAlive(at: CGPoint(x: 484, y: 640), hotZone: hotZone))
    #expect(!geometry.keepsPeekAlive(at: CGPoint(x: 483, y: 640), hotZone: hotZone))
    #expect(geometry.acceptsPeekClick(at: CGPoint(x: 640, y: 796), hotZone: hotZone, isOpen: true))
    #expect(geometry.acceptsPeekClick(at: CGPoint(x: 640, y: 800), hotZone: hotZone, isOpen: true))
    #expect(geometry.acceptsPeekClick(at: CGPoint(x: 640, y: 700), hotZone: hotZone, isOpen: true))
    #expect(!geometry.acceptsPeekClick(at: CGPoint(x: 484, y: 700), hotZone: hotZone, isOpen: true))
    #expect(!geometry.acceptsPeekClick(at: CGPoint(x: 529, y: 796), hotZone: hotZone, isOpen: true))
    #expect(geometry.beadFrame.maxY == 802)
}

@Test func restingBeadAndTriggerNeverAcceptClicks() {
    let geometry = OverlayGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
                                   topInset: 32, hasNotch: true, metrics: metrics)
    let hotZone = CGRect(x: 751.5, y: 1085, width: 225, height: 32)
    for point in [CGPoint(x: 864, y: 1117), CGPoint(x: 864, y: 1083), CGPoint(x: 864, y: 1000)] {
        #expect(!geometry.acceptsPeekClick(at: point, hotZone: hotZone, isOpen: false))
        #expect(geometry.acceptsPeekClick(at: point, hotZone: hotZone, isOpen: true))
    }
    #expect(geometry.triggerClickFrame(hotZone: hotZone) == CGRect(x: 751.5, y: 1077, width: 225, height: 40))
}

@Test func smallScreenCapsPeekAndScreenLookupIncludesTopEdge() {
    let geometry = OverlayGeometry(screenFrame: CGRect(x: 0, y: 0, width: 400, height: 800),
                                   topInset: 24, hasNotch: false, metrics: metrics)
    #expect(geometry.peekFrame.width == 240)
    let screens: [UInt32: CGRect] = [1: CGRect(x: -100, y: -800, width: 1280, height: 800),
                                    2: CGRect(x: -100, y: 0, width: 1280, height: 800)]
    #expect(OverlayGeometry.screenID(at: CGPoint(x: 500, y: 800), frames: screens) == 2)
    #expect(OverlayGeometry.screenID(at: CGPoint(x: 500, y: 0), frames: screens) == 2)
    #expect(OverlayGeometry.screenID(at: CGPoint(x: -101, y: 0), frames: screens) == nil)
}
