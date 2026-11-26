import Testing
@testable import ZtickiesCore

/// A saved slip stays, then goes up (orchestrator's ruling 10): at `max(saved + keep, lastPointerOver + grace)`,
/// never while the pointer rests on it.
@Suite struct KeptSlipTests {
    @Test func theRuleIsTheLaterOfTheKeepAndTheGraceAfterThePointerLeft() {
        #expect(KeptSlip.goesUp(saved: 10, keep: 6, lastPointerOver: nil, grace: 1) == 16)
        #expect(KeptSlip.goesUp(saved: 10, keep: 6, lastPointerOver: 12, grace: 1) == 16)
        #expect(KeptSlip.goesUp(saved: 10, keep: 6, lastPointerOver: 15.5, grace: 1) == 16.5)
        #expect(KeptSlip.goesUp(saved: 10, keep: 6, lastPointerOver: 20, grace: 1) == 21)
    }

    @Test func withThePointerNeverOnItItGoesUpAfterTheKeep() {
        var slip = KeptSlip(saved: 100, keep: 6, grace: 1)
        slip.pointer(over: false, at: 103)
        #expect(!slip.isDue(at: 105.9))
        #expect(slip.isDue(at: 106))
        #expect(slip.goesUp == 106)
    }

    @Test func aPointerRestingOnItHoldsItForAsLongAsItRests() {
        var slip = KeptSlip(saved: 100, keep: 6, grace: 1)
        slip.pointer(over: true, at: 104)
        slip.pointer(over: true, at: 110)
        #expect(slip.goesUp == nil)
        #expect(!slip.isDue(at: 130))
        slip.pointer(over: false, at: 130)
        #expect(!slip.isDue(at: 130.9))
        #expect(slip.isDue(at: 131))
    }

    @Test func aPointerThatLeftEarlyDoesNotHoldItPastTheKeep() {
        var slip = KeptSlip(saved: 100, keep: 6, grace: 1)
        slip.pointer(over: true, at: 101)
        slip.pointer(over: false, at: 102)
        #expect(slip.goesUp == 106)
    }

    @Test func thePointerLeavingNearTheEndGivesTheGrace() {
        var slip = KeptSlip(saved: 100, keep: 6, grace: 1)
        slip.pointer(over: true, at: 105.8)
        slip.pointer(over: false, at: 105.85)
        #expect(!slip.isDue(at: 106.5))
        #expect(slip.isDue(at: 106.85))
    }

    // Back to work (design 4.3, plan task 1): once `quiet` seconds have passed since the save, the first change in
    // the other-input count sends it up `backToWork` seconds later. Values: saved 100, keep 6, grace 1, quiet 2,
    // back to work 1.
    private func working() -> KeptSlip { KeptSlip(saved: 100, keep: 6, grace: 1, quiet: 2, backToWork: 1) }

    @Test func theFirstReadAtTheEndOfTheQuietTimeSetsTheBaseline() {
        var slip = working()
        slip.otherInput(count: 5, at: 101.999)
        slip.otherInput(count: 5, at: 102.0)
        slip.otherInput(count: 6, at: 103)
        #expect(slip.goesUp == 104)
        #expect(!slip.isDue(at: 103.999))
        #expect(slip.isDue(at: 104))
    }

    @Test func inputOnlyInsideTheQuietTimeDoesNotCount() {
        var slip = working()
        slip.otherInput(count: 5, at: 100.5)
        slip.otherInput(count: 9, at: 101.9)
        slip.otherInput(count: 9, at: 102.0)
        slip.otherInput(count: 9, at: 105)
        #expect(slip.goesUp == 106)
    }

    @Test func backToWorkLaterThanTheKeepLeavesTheKeep() {
        var slip = working()
        slip.otherInput(count: 5, at: 102)
        slip.otherInput(count: 6, at: 105.5)
        #expect(slip.goesUp == 106)
    }

    @Test func thePointerHoldsItAfterBackToWorkAndGivesTheGrace() {
        var slip = working()
        slip.otherInput(count: 5, at: 102)
        slip.otherInput(count: 6, at: 103.5)
        slip.pointer(over: true, at: 104)
        #expect(slip.goesUp == nil)
        slip.pointer(over: false, at: 104.2)
        #expect(slip.goesUp == 105.2)
    }

    @Test func onlyTheFirstChangeCounts() {
        var slip = working()
        slip.otherInput(count: 5, at: 102)
        slip.otherInput(count: 6, at: 103)
        slip.otherInput(count: 7, at: 103.5)
        #expect(slip.goesUp == 104)
    }

    @Test func withBackToWorkOffInputChangesNothing() {
        var slip = KeptSlip(saved: 100, keep: 6, grace: 1)
        slip.otherInput(count: 5, at: 102)
        slip.otherInput(count: 7, at: 103)
        #expect(slip.goesUp == 106)
    }
}
