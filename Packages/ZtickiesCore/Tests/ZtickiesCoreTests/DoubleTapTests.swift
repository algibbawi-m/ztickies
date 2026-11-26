import Foundation
import Testing
@testable import ZtickiesCore

private func rule() -> DoubleTap { DoubleTap(maximumPress: 0.3, maximumGap: 0.4) }

/// One Control press and release with nothing else down. Returns whether the release fired.
private func tap(_ tap: inout DoubleTap, down: TimeInterval, up: TimeInterval,
                 inputAtDown: UInt64 = 0, inputAtUp: UInt64? = nil) -> Bool {
    let pressed = tap.update(control: true, other: false, at: down, otherInput: inputAtDown)
    let released = tap.update(control: false, other: false, at: up, otherInput: inputAtUp ?? inputAtDown)
    return pressed || released
}

@Test func firesOnTheSecondReleaseNotTheSecondPress() {
    var t = rule()
    #expect(t.update(control: true, other: false, at: 0, otherInput: 0) == false)
    #expect(t.update(control: false, other: false, at: 0.1, otherInput: 0) == false)
    #expect(t.update(control: true, other: false, at: 0.2, otherInput: 0) == false)
    #expect(t.update(control: false, other: false, at: 0.3, otherInput: 0) == true)
}

@Test func pressesJustShorterThanTheLimitFire() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.29))
    #expect(tap(&t, down: 0.35, up: 0.64))
}

@Test func aLongFirstPressIsNotATap() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.31))
    #expect(!tap(&t, down: 0.35, up: 0.4))
    // The second one was a clean first press: one more good tap fires.
    #expect(tap(&t, down: 0.5, up: 0.55))
}

@Test func aLongSecondPressIsNotATap() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.05))
    #expect(!tap(&t, down: 0.1, up: 0.41))
}

@Test func aSecondPressStartingJustInsideTheGapFires() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1))
    #expect(tap(&t, down: 0.39, up: 0.45))
}

@Test func aLateSecondPressIsANewFirstPress() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1))
    #expect(!tap(&t, down: 0.41, up: 0.5))
    #expect(tap(&t, down: 0.6, up: 0.7))
}

@Test func otherInputBetweenTheTapsStopsIt() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1, inputAtDown: 5))
    // A key or click came between the taps (Control-C, Control-click): the press is a new first press.
    #expect(!tap(&t, down: 0.2, up: 0.25, inputAtDown: 6))
    #expect(tap(&t, down: 0.35, up: 0.4, inputAtDown: 6))
}

@Test func otherInputDuringTheFirstPressStopsIt() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1, inputAtDown: 0, inputAtUp: 1))
    #expect(!tap(&t, down: 0.2, up: 0.25, inputAtDown: 1))
    #expect(tap(&t, down: 0.3, up: 0.35, inputAtDown: 1))
}

@Test func otherInputDuringTheSecondPressStopsIt() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1))
    #expect(!tap(&t, down: 0.2, up: 0.25, inputAtDown: 0, inputAtUp: 1))
}

@Test func anotherModifierDuringTheFirstPressStopsItUntilAllAreReleased() {
    var t = rule()
    #expect(t.update(control: true, other: false, at: 0, otherInput: 0) == false)
    #expect(t.update(control: true, other: true, at: 0.05, otherInput: 0) == false)
    #expect(t.update(control: true, other: false, at: 0.08, otherInput: 0) == false)
    // Control is still down: nothing counts yet, so this release is not a first tap.
    #expect(t.update(control: false, other: false, at: 0.1, otherInput: 0) == false)
    #expect(!tap(&t, down: 0.2, up: 0.25))
    #expect(tap(&t, down: 0.3, up: 0.35))
}

@Test func anotherModifierBetweenTheTapsStopsIt() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1))
    #expect(t.update(control: false, other: true, at: 0.15, otherInput: 0) == false)
    #expect(t.update(control: false, other: false, at: 0.18, otherInput: 0) == false)
    #expect(!tap(&t, down: 0.2, up: 0.25))
    #expect(tap(&t, down: 0.3, up: 0.35))
}

@Test func anotherModifierDuringTheSecondPressStopsIt() {
    var t = rule()
    #expect(!tap(&t, down: 0, up: 0.1))
    #expect(t.update(control: true, other: false, at: 0.2, otherInput: 0) == false)
    #expect(t.update(control: true, other: true, at: 0.22, otherInput: 0) == false)
    #expect(t.update(control: false, other: true, at: 0.25, otherInput: 0) == false)
    #expect(t.update(control: false, other: false, at: 0.27, otherInput: 0) == false)
}

@Test func aPressThatStartsWhileAnotherModifierIsDownIsNotATap() {
    var t = rule()
    #expect(t.update(control: false, other: true, at: 0, otherInput: 0) == false)
    #expect(t.update(control: true, other: true, at: 0.05, otherInput: 0) == false)
    #expect(t.update(control: true, other: false, at: 0.08, otherInput: 0) == false)
    #expect(t.update(control: false, other: false, at: 0.1, otherInput: 0) == false)
    #expect(!tap(&t, down: 0.2, up: 0.25))
    #expect(tap(&t, down: 0.3, up: 0.35))
}

@Test func threeFastTapsFireOnceAndFourFireTwice() {
    var three = rule()
    let threeFired = [tap(&three, down: 0, up: 0.05), tap(&three, down: 0.1, up: 0.15),
                      tap(&three, down: 0.2, up: 0.25)]
    #expect(threeFired == [false, true, false])
    var four = rule()
    let fourFired = [tap(&four, down: 0, up: 0.05), tap(&four, down: 0.1, up: 0.15),
                     tap(&four, down: 0.2, up: 0.25), tap(&four, down: 0.3, up: 0.35)]
    #expect(fourFired == [false, true, false, true])
}

@Test func aReleaseWithNoPressDoesNothing() {
    var t = rule()
    // Ztickies started while Control was held.
    #expect(t.update(control: false, other: false, at: 0, otherInput: 0) == false)
    #expect(!tap(&t, down: 0.1, up: 0.15))
    #expect(tap(&t, down: 0.2, up: 0.25))
}
