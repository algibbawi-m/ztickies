import CoreGraphics
import Testing
@testable import ZtickiesCore

private let metrics = HotZoneMetrics(notchPadding: 20, plainWidth: 220, edgeHeight: 2, stackedHeight: 6)
private let laptop = ScreenGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), notchInset: 37, notchWidth: 180)
private let plain = ScreenGeometry(id: 2, frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080))

@Test func notchUsesHardwareDimensionsAndIncludesExactTopEdge() {
    let zone = HotZoneGeometry.zones(for: [laptop], metrics: metrics)[0]
    #expect(zone.rect == CGRect(x: 754, y: 1080, width: 220, height: 37))
    #expect(!zone.requiresSlowPointer)
    #expect(zone.contains(CGPoint(x: 754, y: 1080)))
    #expect(zone.contains(CGPoint(x: 864, y: 1117)))
    #expect(!zone.contains(CGPoint(x: 974, y: 1117)))
    #expect(!zone.contains(CGPoint(x: 864, y: 1079)))
    #expect(!zone.contains(CGPoint(x: 864, y: 1118)))
}

@Test func plainScreenUsesTwoPointTopBandAtNegativeOrigin() {
    let zone = HotZoneGeometry.zones(for: [plain], metrics: metrics)[0]
    #expect(zone.rect == CGRect(x: -1070, y: 878, width: 220, height: 2))
    #expect(zone.contains(CGPoint(x: -960, y: 880)))
    #expect(zone.contains(CGPoint(x: -960, y: 878)))
    #expect(!zone.contains(CGPoint(x: -960, y: 877.99)))
    #expect(!zone.requiresSlowPointer)
}

@Test func stackedScreenRequiresSlowDwellAcrossTheTriggerWidth() {
    let lower = ScreenGeometry(id: 3, frame: CGRect(x: 200, y: -900, width: 1400, height: 900))
    let above = ScreenGeometry(id: 4, frame: CGRect(x: 850, y: 0, width: 1200, height: 800))
    let zones = HotZoneGeometry.zones(for: [lower, above], metrics: metrics)
    #expect(zones[0].rect == CGRect(x: 790, y: -6, width: 220, height: 6))
    #expect(zones[0].requiresSlowPointer)
    #expect(!zones[1].requiresSlowPointer)
}

@Test func notchScreenWithADisplayAboveRequiresSlowDwellAndKeepsTheNotchSize() {
    let above = ScreenGeometry(id: 5, frame: CGRect(x: 0, y: 1117, width: 2560, height: 1440))
    let zones = HotZoneGeometry.zones(for: [laptop, above], metrics: metrics)
    #expect(zones[0].rect == CGRect(x: 754, y: 1080, width: 220, height: 37))
    #expect(zones[0].requiresSlowPointer)
    #expect(!zones[1].requiresSlowPointer)
    // The same laptop alone: no screen above, so a plain hover still opens.
    #expect(!HotZoneGeometry.zones(for: [laptop], metrics: metrics)[0].requiresSlowPointer)
}

@Test func sideBySideCornerContactAndGapsAreNotStacked() {
    let base = ScreenGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
    let others = [
        ScreenGeometry(id: 2, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800)),
        ScreenGeometry(id: 3, frame: CGRect(x: 610, y: 800, width: 1000, height: 800)),
        ScreenGeometry(id: 4, frame: CGRect(x: 0, y: 801, width: 1000, height: 800))
    ]
    #expect(!HotZoneGeometry.zones(for: [base] + others, metrics: metrics)[0].requiresSlowPointer)
}

@Test func zonesStayIndependentAcrossMixedScreenArrangements() {
    let zones = HotZoneGeometry.zones(for: [laptop, plain], metrics: metrics)
    #expect(zones.map(\.screenID) == [1, 2])
    #expect(zones.filter { $0.contains(CGPoint(x: -960, y: 880)) }.map(\.screenID) == [2])
    #expect(HotZoneGeometry.zones(for: [], metrics: metrics).isEmpty)
}
