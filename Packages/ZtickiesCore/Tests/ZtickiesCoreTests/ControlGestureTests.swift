import Foundation
import Testing
@testable import ZtickiesCore

/// The Control gestures (v2 dictation plan, orchestrator's ruling 9): double-tap opens the board; a tap, then a
/// second press held for the hold delay, dictates. A plain hold of Control never dictates.
private func rule(holdDelay: TimeInterval = 0.35, tap: Bool = true, hold: Bool = true) -> ControlGesture {
    ControlGesture(maximumPress: 0.3, maximumGap: 0.4, holdDelay: holdDelay, tap: tap, hold: hold)
}

private func down(_ g: inout ControlGesture, _ time: TimeInterval, input: UInt64 = 5) -> ControlGesture.Event? {
    g.update(control: true, other: false, at: time, otherInput: input)
}

private func up(_ g: inout ControlGesture, _ time: TimeInterval, input: UInt64 = 5) -> ControlGesture.Event? {
    g.update(control: false, other: false, at: time, otherInput: input)
}

private func tick(_ g: inout ControlGesture, _ time: TimeInterval, input: UInt64 = 5) -> ControlGesture.Event? {
    g.tick(at: time, otherInput: input)
}

/// One clean tap from 0 to 0.1, then a second press at 0.2.
private func tapThenPress(_ g: inout ControlGesture) {
    #expect(down(&g, 0) == nil)
    #expect(up(&g, 0.1) == nil)
    #expect(down(&g, 0.2) == nil)
}

@Test func aTapThenAHoldBeginsAtTheDelayAndEndsOnRelease() {
    var g = rule()
    tapThenPress(&g)
    #expect(abs((g.nextTick ?? 0) - 0.55) < 1e-9)
    #expect(tick(&g, 0.54) == nil)
    #expect(tick(&g, 0.55) == .holdBegan)
    #expect(up(&g, 2.0) == .holdEnded)
}

@Test func aPlainHoldNeverDictates() {
    var g = rule()
    #expect(down(&g, 0) == nil)
    #expect(g.nextTick == nil)
    for time in [0.3, 0.35, 0.55, 1.0, 1.9] { #expect(tick(&g, time) == nil) }
    #expect(up(&g, 2.0) == nil)
}

@Test func otherInputBeforeTheDelayStopsTheHold() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.4, input: 6) == nil)
    #expect(tick(&g, 0.55, input: 6) == nil)
    #expect(up(&g, 2.0, input: 6) == nil)
}

@Test func anotherModifierBeforeTheDelayStopsTheHold() {
    var g = rule()
    tapThenPress(&g)
    #expect(g.update(control: true, other: true, at: 0.3, otherInput: 5) == nil)
    #expect(tick(&g, 0.55) == nil)
    #expect(up(&g, 2.0) == nil)
}

@Test func aTapThenAPressAfterTheGapNeverDictates() {
    var g = rule()
    #expect(down(&g, 0) == nil)
    #expect(up(&g, 0.1) == nil)
    #expect(down(&g, 0.5) == nil)
    #expect(g.nextTick == nil)
    #expect(tick(&g, 0.85) == nil)
    #expect(tick(&g, 1.5) == nil)
    #expect(up(&g, 2.0) == nil)
}

@Test func otherInputWhileListeningCancels() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.55) == .holdBegan)
    #expect(tick(&g, 1.0, input: 6) == .holdCancelled)
    #expect(up(&g, 2.0, input: 6) == nil)
}

@Test func anotherModifierWhileListeningCancels() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.55) == .holdBegan)
    #expect(g.update(control: true, other: true, at: 1.0, otherInput: 5) == .holdCancelled)
    #expect(up(&g, 2.0) == nil)
}

@Test func aDoubleTapFiresAndNeverAHold() {
    var g = rule()
    var events: [ControlGesture.Event?] = []
    events.append(down(&g, 0))
    events.append(up(&g, 0.1))
    events.append(down(&g, 0.2))
    events.append(tick(&g, 0.22))
    events.append(up(&g, 0.25))
    #expect(events == [nil, nil, nil, nil, .doubleTap])
    #expect(tick(&g, 0.6) == nil)
}

@Test func afterAHoldASingleTapIsAFirstTap() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.55) == .holdBegan)
    #expect(up(&g, 1.0) == .holdEnded)
    #expect(down(&g, 1.1) == nil)
    #expect(up(&g, 1.2) == nil)
}

@Test func afterAHoldTwoTapsAreADoubleTap() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.55) == .holdBegan)
    #expect(up(&g, 1.0) == .holdEnded)
    #expect(down(&g, 1.1) == nil)
    #expect(up(&g, 1.2) == nil)
    #expect(down(&g, 1.3) == nil)
    #expect(up(&g, 1.35) == .doubleTap)
}

@Test func afterACancelledHoldTheRuleIsAtRest() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.55) == .holdBegan)
    #expect(tick(&g, 1.0, input: 6) == .holdCancelled)
    #expect(up(&g, 2.0, input: 6) == nil)
    // A held press now has no tap before it.
    #expect(down(&g, 2.1, input: 6) == nil)
    #expect(tick(&g, 2.6, input: 6) == nil)
    #expect(up(&g, 3.0, input: 6) == nil)
    // A new tap, then a hold, dictates again.
    #expect(down(&g, 3.5, input: 6) == nil)
    #expect(up(&g, 3.6, input: 6) == nil)
    #expect(down(&g, 3.7, input: 6) == nil)
    #expect(tick(&g, 3.7 + 0.35, input: 6) == .holdBegan)
}

@Test func holdOffNeverBeginsAndALongSecondPressOpensNothing() {
    var g = rule(hold: false)
    tapThenPress(&g)
    #expect(g.nextTick == nil)
    #expect(tick(&g, 0.55) == nil)
    #expect(up(&g, 1.0) == nil)
    _ = down(&g, 2.0)
    _ = up(&g, 2.1)
    _ = down(&g, 2.2)
    #expect(up(&g, 2.25) == .doubleTap)
}

@Test func tapOffNeverFiresADoubleTapButTapThenHoldDictates() {
    var g = rule(tap: false, hold: true)
    var events: [ControlGesture.Event?] = []
    events.append(down(&g, 0))
    events.append(up(&g, 0.1))
    events.append(down(&g, 0.2))
    events.append(up(&g, 0.25))
    #expect(events == [nil, nil, nil, nil])
    var h = rule(tap: false, hold: true)
    tapThenPress(&h)
    #expect(tick(&h, 0.55) == .holdBegan)
    #expect(up(&h, 1.0) == .holdEnded)
}

@Test func aShortHoldDelayIsRaisedToTheLongestTap() {
    var g = rule(holdDelay: 0.2)
    tapThenPress(&g)
    #expect(tick(&g, 0.49) == nil)
    #expect(tick(&g, 0.5) == .holdBegan)
}

@Test func resetWhileListeningForgetsTheHold() {
    var g = rule()
    tapThenPress(&g)
    #expect(tick(&g, 0.55) == .holdBegan)
    g.reset()
    #expect(up(&g, 2.0) == nil)
}

@Test func theTapAndHoldCutoffDoesNotDependOnTimerOrder() {
    let cutoff = 0.15 + 0.3
    for timerFiresFirst in [false, true] {
        var g = rule(holdDelay: 0.3)
        #expect(down(&g, 0) == nil)
        #expect(up(&g, 0.05) == nil)
        #expect(down(&g, 0.15) == nil)
        #expect(tick(&g, cutoff.nextDown) == nil)
        if timerFiresFirst {
            #expect(tick(&g, cutoff) == .holdBegan)
            #expect(up(&g, cutoff) == .holdEnded)
        } else {
            #expect(up(&g, cutoff) == nil)
            #expect(tick(&g, cutoff) == nil)
        }
    }

    var quick = rule(holdDelay: 0.3)
    #expect(down(&quick, 0) == nil)
    #expect(up(&quick, 0.05) == nil)
    #expect(down(&quick, 0.15) == nil)
    #expect(up(&quick, cutoff.nextDown) == .doubleTap)
    #expect(tick(&quick, cutoff) == nil)
}
