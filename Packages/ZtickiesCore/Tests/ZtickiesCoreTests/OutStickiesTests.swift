import Foundation
import Testing
@testable import ZtickiesCore

/// The out stickies' states (design 5.3; plan task 3), with keep 6, grace 1, quiet 2 and back to work 1 (design
/// 4.3). Expected actions come from the design's table and the plan's list, not from the code.
@Suite struct OutStickiesTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    private func rules() -> OutStickies { OutStickies(keep: 6, grace: 1, quiet: 2, backToWork: 1) }

    private func phase(_ id: OutStickies.ID, in out: OutStickies) -> OutStickies.Phase? {
        out.stickies.first { $0.id == id }?.phase
    }

    /// A sticky saved at `time` with `note`, on `screen`: fresh.
    private func fresh(_ out: inout OutStickies, note: UUID? = nil, on screen: UInt32 = 1,
                       at time: TimeInterval = 100) -> OutStickies.ID {
        let id = out.arrive(on: screen).id
        _ = out.saved(id, note: note ?? a, at: time)
        return id
    }

    /// A sticky saved and pressed: staying.
    private func staying(_ out: inout OutStickies, note: UUID? = nil, on screen: UInt32 = 1) -> OutStickies.ID {
        let id = fresh(&out, note: note, on: screen)
        _ = out.press(id)
        return id
    }

    @Test func aBoardStickyStaysUntilPutAwayOrDeleted() {
        var out = rules()
        let id = out.bringOut(note: a, on: 1).id
        #expect(out.stickies.first?.note == a)
        #expect(out.stickies.first?.phase == .staying)
        #expect(out.stickies.first?.spaceScope == .oneSpace)
        #expect(out.nextTick == nil)
        #expect(out.boardOrPeekOpened().isEmpty)
        #expect(out.markDone(id) == [.markDone(a)])
        #expect(out.markDoneFailed(id) == [.toFront(id)])
        #expect(out.putAway(id) == [.goUp(id)])
    }

    @Test func markingDoneKeepsOnlyTheToast() {
        var out = rules()
        let id = out.bringOut(note: a, on: 1).id
        #expect(out.markDone(id) == [.markDone(a)])
        #expect(out.noteGone(a).isEmpty)
        #expect(!out.anyOut && phase(id, in: out) == .done)
        #expect(out.toastEnded(id) == [.remove(id)])
        #expect(out.stickies.isEmpty)
    }

    @Test func bringingOutAnExistingStickyMovesItAndKeepsOneWindow() {
        var out = rules()
        let first = out.bringOut(note: a, on: 1).id
        let second = out.bringOut(note: b, on: 1).id
        let moved = out.bringOut(note: a, on: 2)
        #expect(moved.id == first)
        #expect(moved.actions == [.moveHere(first)])
        #expect(out.stickies.map(\.id) == [second, first])
        #expect(out.stickies.last?.screen == 2)
        #expect(out.noteGone(a) == [.remove(first)])
        #expect(out.stickies.map(\.id) == [second])
    }

    @Test func freshDictationUsesAllSpacesUntilKept() {
        var out = rules()
        let id = fresh(&out)
        #expect(out.stickies.first?.spaceScope == .allSpaces)
        _ = out.press(id)
        #expect(out.stickies.first?.spaceScope == .oneSpace)
        _ = out.carry(id, on: 2, inAwayZone: false)
        #expect(out.stickies.first?.spaceScope == .oneSpace)
        _ = out.putDown(id)
        _ = out.markDone(id)
        #expect(out.stickies.first?.spaceScope == .oneSpace)
    }

    @Test func bringingOutWhileTheOldWindowLeavesReplacesIt() {
        var out = rules()
        let old = fresh(&out)
        #expect(out.boardOrPeekOpened() == [.goUp(old)])
        let replacement = out.bringOut(note: a, on: 1)
        #expect(replacement.id != old)
        #expect(replacement.actions == [.remove(old)])
        #expect(out.stickies.map(\.id) == [replacement.id])
    }

    @Test func aSessionStartsANewStickyThatIsNotYetOut() {
        var out = rules()
        let (id, actions) = out.arrive(on: 1)
        #expect(id == 1)
        #expect(actions == [])
        #expect(phase(1, in: out) == .dictating)
        #expect(out.anyOut == false)
        #expect(out.hasFresh == false)
        #expect(out.nextTick == nil)
    }

    @Test func savedItIsFreshAndGoesUpAfterTheKeep() {
        var out = rules()
        let id = out.arrive(on: 1).id
        #expect(out.saved(id, note: a, at: 100) == [])
        #expect(phase(1, in: out) == .fresh)
        #expect(out.stickies.first?.note == a)
        #expect(out.anyOut)
        #expect(out.hasFresh)
        #expect(out.nextTick == 106)
        #expect(out.tick(at: 105.9) == [])
        #expect(out.tick(at: 106) == [.goUp(1)])
        #expect(phase(1, in: out) == .goingUp)
        #expect(out.anyOut == false)
        #expect(out.landed(1) == [.remove(1)])
        #expect(out.stickies.isEmpty)
    }

    @Test func thePointerOnItHoldsItAndLeavingGivesTheGrace() {
        var out = rules()
        _ = fresh(&out)
        out.pointer(on: 1, at: 104)
        #expect(out.nextTick == nil)
        #expect(out.tick(at: 110) == [])
        out.pointer(on: nil, at: 110)
        #expect(out.nextTick == 111)
    }

    @Test func backToWorkSendsItUpOneSecondAfterTheFirstInput() {
        var out = rules()
        _ = fresh(&out)
        out.otherInput(count: 5, at: 101)
        out.otherInput(count: 5, at: 102)
        out.otherInput(count: 6, at: 103)
        #expect(out.nextTick == 104)
        #expect(out.tick(at: 104) == [.goUp(1)])
    }

    @Test func aPressKeepsItWithNoClock() {
        var out = rules()
        _ = fresh(&out)
        #expect(out.press(1) == [.toFront(1)])
        #expect(phase(1, in: out) == .staying)
        #expect(out.stickies.first?.clock == nil)
        #expect(out.nextTick == nil)
        #expect(out.hasFresh == false)
        #expect(out.anyOut)
        #expect(out.tick(at: 1000) == [])
        #expect(out.press(1) == [.toFront(1)])
        #expect(phase(1, in: out) == .staying)
    }

    @Test func dictatingMoreKeepsOnlyTheNamedPaperAndSendsAnotherFreshOneAway() {
        var out = rules()
        let first = staying(&out, note: a)
        let other = fresh(&out, note: b)
        #expect(out.beginAddition(first) == [.goUp(other), .toFront(first)])
        #expect(out.stickies.last?.note == a)
        #expect(phase(first, in: out) == .staying)
        #expect(phase(other, in: out) == .goingUp)
        #expect(out.nextTick == nil)
        #expect(out.beginAddition(other) == [])

        var single = rules()
        let one = fresh(&single)
        #expect(single.beginAddition(one) == [.toFront(one)])
        #expect(single.tick(at: 1000) == [])
        #expect(phase(one, in: single) == .staying)
    }

    @Test func aPressBringsThatStickyToTheFront() {
        var out = rules()
        _ = staying(&out)
        _ = staying(&out)
        #expect(out.stickies.map(\.id) == [1, 2])
        #expect(out.press(1) == [.toFront(1)])
        #expect(out.stickies.map(\.id) == [2, 1])
    }

    @Test func onlyOneFreshAtATime() {
        var out = rules()
        _ = fresh(&out)
        let next = out.arrive(on: 1)
        #expect(next.id == 2)
        #expect(next.actions == [.goUp(1)])
        #expect(phase(1, in: out) == .goingUp)

        var kept = rules()
        _ = staying(&kept)
        let again = kept.arrive(on: 1)
        #expect(again.id == 2)
        #expect(again.actions == [])
        #expect(phase(1, in: kept) == .staying)
    }

    @Test func aCarryMakesTheBeadSwellOpenInTheZoneAndFollowTheScreen() {
        var out = rules()
        _ = staying(&out)
        #expect(out.carry(1, on: 1, inAwayZone: false) == [.bead(1, .swollen)])
        #expect(phase(1, in: out) == .carried(ready: false))
        #expect(out.carry(1, on: 1, inAwayZone: false) == [])
        #expect(out.carry(1, on: 1, inAwayZone: true) == [.bead(1, .open)])
        #expect(phase(1, in: out) == .carried(ready: true))
        #expect(out.carry(1, on: 1, inAwayZone: false) == [.bead(1, .swollen)])
        #expect(out.carry(1, on: 2, inAwayZone: false) == [.bead(1, .rest), .bead(2, .swollen)])
        #expect(out.anyOut)
        #expect(out.putDown(1) == [.bead(2, .rest)])
        #expect(phase(1, in: out) == .staying)
        #expect(out.stickies.first?.screen == 2)
    }

    @Test func putDownInTheAwayZoneItGoesUpAndRemainsActive() {
        var out = rules()
        _ = staying(&out)
        #expect(out.carry(1, on: 1, inAwayZone: true) == [.bead(1, .open)])
        #expect(out.putDown(1) == [.goUp(1)])
        #expect(phase(1, in: out) == .goingUp)
        #expect(out.stickies.first?.beadOpen == true)
        #expect(out.landed(1) == [.bead(1, .rest), .remove(1)])
        #expect(out.stickies.isEmpty)
    }

    @Test func aClickOnTheDropSendsAFreshStickyUpAndDoesNothingOnAStayingOne() {
        var out = rules()
        _ = fresh(&out)
        #expect(out.clickDrop(1) == [.goUp(1)])
        var kept = rules()
        _ = staying(&kept)
        #expect(kept.clickDrop(1) == [])
        #expect(phase(1, in: kept) == .staying)
    }

    @Test func putAwayGoesUpFromFreshAndFromStaying() {
        var out = rules()
        _ = fresh(&out)
        #expect(out.putAway(1) == [.goUp(1)])
        var kept = rules()
        _ = staying(&kept)
        #expect(kept.putAway(1) == [.goUp(1)])
        #expect(phase(1, in: kept) == .goingUp)
    }

    @Test func putAwayAllSendsUpEveryOutStickyAndLeavesADictationAlone() {
        var out = rules()
        _ = staying(&out)
        let two = out.arrive(on: 1).id
        let three = out.arrive(on: 1).id
        _ = out.saved(two, note: b, at: 100)
        #expect(phase(two, in: out) == .fresh)
        #expect(phase(three, in: out) == .dictating)
        #expect(out.putAwayAll() == [.goUp(1), .goUp(2)])
        #expect(phase(three, in: out) == .dictating)
        #expect(out.anyOut == false)
    }

    @Test func failedMarkDoneKeepsTheStickyOutAndASecondTryCanComplete() {
        var out = rules()
        _ = staying(&out, note: a)
        #expect(out.markDone(1) == [.markDone(a)])
        #expect(phase(1, in: out) == .done)
        #expect(out.anyOut == false)
        // Marking Done reports the note gone; the toast stays.
        #expect(out.noteGone(a) == [])
        #expect(phase(1, in: out) == .done)
        #expect(out.markDoneFailed(1) == [.toFront(1)])
        #expect(phase(1, in: out) == .staying)
        #expect(out.markDone(1) == [.markDone(a)])
        #expect(out.toastEnded(1) == [.remove(1)])
        #expect(out.stickies.isEmpty)
    }

    @Test func theBoardOrThePeekSendsUpTheFreshOneOnly() {
        var out = rules()
        let one = out.arrive(on: 1).id
        _ = staying(&out, note: b)
        _ = out.saved(one, note: a, at: 100)
        #expect(out.boardOrPeekOpened() == [.goUp(1)])
        #expect(phase(2, in: out) == .staying)
    }

    @Test func sleepSendsUpTheFreshOneAndPutsACarriedOneDown() {
        var out = rules()
        let one = out.arrive(on: 1).id
        let two = out.arrive(on: 1).id
        _ = out.saved(two, note: b, at: 100)
        _ = out.press(two)
        _ = out.carry(two, on: 1, inAwayZone: false)
        _ = out.saved(one, note: a, at: 100)
        #expect(out.sleptOrLocked() == [.goUp(1), .bead(1, .rest)])
        #expect(phase(2, in: out) == .staying)
    }

    @Test func aStickyWhoseScreenWentIsRemovedAtOnce() {
        var out = rules()
        _ = staying(&out, note: a, on: 1)
        _ = staying(&out, note: b, on: 2)
        #expect(out.screensChanged(present: [1]) == [.remove(2)])
        #expect(out.stickies.map(\.id) == [1])
    }

    @Test func aScreenThatGoesMidDictationRemovesThatStickyToo() {
        var out = rules()
        _ = out.arrive(on: 2)
        #expect(out.screensChanged(present: [1]) == [.remove(1)])
        #expect(out.stickies.isEmpty)
    }

    @Test func aNoteGoneInTheBoardRemovesItsSticky() {
        var out = rules()
        _ = staying(&out, note: a)
        _ = staying(&out, note: b)
        #expect(out.noteGone(b) == [.remove(2)])
        #expect(out.stickies.map(\.id) == [1])
    }

    @Test func nothingSavedCancels() {
        var out = rules()
        _ = out.arrive(on: 1)
        #expect(out.nothingSaved(1) == [.cancel(1)])
        #expect(out.anyOut == false)
    }

    @Test func aSaveForAStickyThatIsNoLongerThereMakesNone() {
        var out = rules()
        #expect(out.saved(99, note: a, at: 0) == [])
        #expect(out.stickies.isEmpty)
        #expect(out.anyOut == false)
    }
}
