import CoreGraphics
import Testing
@testable import ZtickiesCore

private let zone = HotZone(screenID: 1, rect: CGRect(x: 0, y: 98, width: 220, height: 2), requiresSlowPointer: false)
private let stacked = HotZone(screenID: 2, rect: CGRect(x: 0, y: 94, width: 220, height: 6), requiresSlowPointer: true)

@Test func dwellFiresAtQuarterSecondOnlyOnceUntilExit() {
    var dwell = HoverDwell(delay: 0.25, maximumSpeed: 200)
    #expect(dwell.update(zone: zone, at: 0) == nil)
    #expect(dwell.deadline == 0.25)
    #expect(dwell.update(zone: zone, at: 0.249) == nil)
    #expect(dwell.update(zone: zone, at: 0.25) == 1)
    #expect(dwell.deadline == nil)
    #expect(dwell.update(zone: zone, at: 2) == nil)
    #expect(dwell.update(zone: nil, at: 3) == nil)
    #expect(dwell.update(zone: zone, at: 4) == nil)
    #expect(dwell.update(zone: zone, at: 4.25) == 1)
}

@Test func fastCrossingAndChangingScreensCancelTheOldDwell() {
    var dwell = HoverDwell(delay: 0.25, maximumSpeed: 200)
    _ = dwell.update(zone: zone, at: 0)
    #expect(dwell.update(zone: nil, at: 0.1) == nil)
    #expect(dwell.deadline == nil)
    _ = dwell.update(zone: zone, at: 1)
    #expect(dwell.update(zone: stacked, at: 1.24) == nil)
    #expect(dwell.update(zone: stacked, at: 1.49) == 2)
}

@Test(arguments: [true, false]) func suppressionOrAnyMouseButtonCancelsDwell(button: Bool) {
    var dwell = HoverDwell(delay: 0.25, maximumSpeed: 200)
    _ = dwell.update(zone: zone, at: 0)
    #expect(dwell.update(zone: zone, at: 0.2, buttonsDown: button, isSuppressed: !button) == nil)
    #expect(dwell.deadline == nil)
    #expect(dwell.update(zone: zone, at: 0.3) == nil)
    #expect(dwell.update(zone: zone, at: 0.55) == 1)
}

@Test func stackedDwellMustStayBelowSpeedLimit() {
    var dwell = HoverDwell(delay: 0.25, maximumSpeed: 200)
    #expect(dwell.update(zone: stacked, at: 0, speed: 199) == nil)
    #expect(dwell.update(zone: stacked, at: 0.2, speed: 200) == nil)
    #expect(dwell.deadline == nil)
    #expect(dwell.update(zone: stacked, at: 0.25, speed: 0) == nil)
    #expect(dwell.update(zone: stacked, at: 0.5, speed: 199) == 2)
}

@Test func physicalTopEdgeDoesNotApplyStackedSpeedRule() {
    var dwell = HoverDwell(delay: 0, maximumSpeed: 200)
    #expect(dwell.update(zone: zone, at: 0, speed: 900) == 1)
}

@Test func resetForScreenChangesDiscardsPendingAndFiredState() {
    var dwell = HoverDwell(delay: 0.25, maximumSpeed: 200)
    _ = dwell.update(zone: zone, at: 0)
    dwell.reset()
    #expect(dwell.deadline == nil)
    #expect(!dwell.isTracking)
    #expect(dwell.update(zone: zone, at: 1) == nil)
    #expect(dwell.update(zone: zone, at: 1.25) == 1)
    dwell.reset()
    #expect(dwell.update(zone: zone, at: 2) == nil)
}
