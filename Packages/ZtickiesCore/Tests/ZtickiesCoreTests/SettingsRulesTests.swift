import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

@Suite struct SettingsRulesTests {
    private let zone = HotZone(screenID: 7, rect: CGRect(x: 0, y: 98, width: 220, height: 2), requiresSlowPointer: false)

    @Test func hoverWaitsForTheChosenDelay() {
        var dwell = HoverDwell(delay: 1, maximumSpeed: 200)
        #expect(dwell.update(zone: zone, at: 10) == nil)
        #expect(dwell.update(zone: zone, at: 10.5) == nil)
        #expect(dwell.update(zone: zone, at: 10.99) == nil)
        #expect(dwell.update(zone: zone, at: 11) == 7)
    }

    @Test func aNewDelayAppliesToTheNextRest() {
        var dwell = HoverDwell(delay: 0.25, maximumSpeed: 200)
        dwell.delay = 1
        #expect(dwell.update(zone: zone, at: 0) == nil)
        #expect(dwell.update(zone: zone, at: 0.25) == nil)
        #expect(dwell.deadline == 1)
        #expect(dwell.update(zone: zone, at: 1) == 7)
    }

    @Test func noDelayOpensAtOnce() {
        var dwell = HoverDwell(delay: 0, maximumSpeed: 200)
        #expect(dwell.update(zone: zone, at: 3) == 7)
    }

    @Test func hoverDelayStaysOnItsSteps() {
        #expect(HoverDelay.snapped(-1) == 0)
        #expect(HoverDelay.snapped(0) == 0)
        #expect(HoverDelay.snapped(0.26) == 0.25)
        #expect(HoverDelay.snapped(0.28) == 0.30)
        #expect(HoverDelay.snapped(1) == 1)
        #expect(HoverDelay.snapped(4) == 1)
        #expect(HoverDelay.standard == 0.25)
        #expect(HoverDelay.label(0.25) == "0.25 s")
        #expect(HoverDelay.label(1) == "1.00 s")
    }

    @Test func loosePaperOffDrawsEveryStickySquare() {
        let lean = NoteLean(offsetX: 0.035, offsetY: -0.02, tiltDegrees: -2.5)
        let drawn = LoosePaper.off.drawn(lean)
        #expect(drawn.offsetX == 0 && drawn.offsetY == 0 && drawn.tiltDegrees == 0)
    }

    @Test func loosePaperALittleDrawsWhatIsStored() {
        let lean = NoteLean(offsetX: 0.035, offsetY: -0.02, tiltDegrees: -2.5)
        #expect(LoosePaper.aLittle.drawn(lean) == lean)
    }

    @Test func loosePaperALotReachesFourDegreesAndTwelvePoints() {
        // SPATIAL.md 3: "A lot (±4°, ±12 pt)" at a 232 pt card, from the stored limits of ±2.5° and ±3.5 %.
        let drawn = LoosePaper.aLot.drawn(NoteLean(offsetX: PaperTilt.maximumOffset, offsetY: -PaperTilt.maximumOffset,
                                                   tiltDegrees: -PaperTilt.maximumDegrees))
        #expect(abs(drawn.tiltDegrees + 4) < 0.0001)
        #expect(abs(drawn.offsetX * 232 - 12) < 0.2)
        #expect(abs(drawn.offsetY * 232 + 12) < 0.2)
    }

    @Test func aDropUnderALotLandsWhereItWasLetGo() {
        let slot = CGRect(x: 100, y: 100, width: 232, height: 232)
        // Let go 10 pt right of the slot's centre: more than "A little" allows (8 pt), less than "A lot" (12 pt).
        let carried = CGPoint(x: slot.midX + 10, y: slot.midY)
        let little = Rearrange.lean(carried: carried, slot: slot, swing: 0, grab: 0, previousTilt: 1,
                                    swingShare: 1, grabTilt: 1)
        #expect(abs(LoosePaper.aLittle.drawn(little).offsetX * 232 - 232 * PaperTilt.maximumOffset) < 0.001)
        let lot = Rearrange.lean(carried: carried, slot: slot, swing: 0, grab: 0, previousTilt: 1,
                                 swingShare: 1, grabTilt: 1, loose: .aLot)
        #expect(abs(LoosePaper.aLot.drawn(lot).offsetX * 232 - 10) < 0.001)
        // What is stored never leaves the limits every other setting reads.
        #expect(abs(lot.offsetX) <= PaperTilt.maximumOffset)
    }

    @Test func aDropUnderALotKeepsItsSwing() {
        let slot = CGRect(x: 0, y: 0, width: 232, height: 232)
        let lot = Rearrange.lean(carried: CGPoint(x: slot.midX, y: slot.midY), slot: slot, swing: 3.2, grab: 0,
                                 previousTilt: 1, swingShare: 1, grabTilt: 1, loose: .aLot)
        #expect(abs(LoosePaper.aLot.drawn(lot).tiltDegrees - 3.2) < 0.0001)
        #expect(abs(lot.tiltDegrees) <= PaperTilt.maximumDegrees)
    }

    @Test func aDropWithLoosePaperOffIsStoredAsUsual() {
        let slot = CGRect(x: 0, y: 0, width: 232, height: 232)
        let carried = CGPoint(x: slot.midX + 4, y: slot.midY - 4)
        let off = Rearrange.lean(carried: carried, slot: slot, swing: 1, grab: 0, previousTilt: 1,
                                 swingShare: 1, grabTilt: 1, loose: .off)
        let little = Rearrange.lean(carried: carried, slot: slot, swing: 1, grab: 0, previousTilt: 1,
                                    swingShare: 1, grabTilt: 1)
        #expect(off == little)
    }
}
