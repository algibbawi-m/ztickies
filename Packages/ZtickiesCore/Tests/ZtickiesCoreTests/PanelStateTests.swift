import Testing
@testable import ZtickiesCore

@Test func hoverCancelsBeforeOpeningAndNeverOpensOverSpread() {
    var state = PanelState()
    state.beginGathering(on: 1)
    #expect(state.phase == .gathering)
    state.cancelGathering()
    #expect(state == PanelState())
    state.openSpread(on: 1)
    state.finishTransition()
    state.beginGathering(on: 1)
    state.hoverTriggered(on: 1)
    #expect(state.phase == .spread)
    #expect(state.screenID == 1)
}

@Test func leavingPeekHasGraceAndReentryCancelsIt() {
    var state = PanelState()
    state.hoverTriggered(on: 1)
    state.finishTransition()
    state.updateKeepAlive(false, at: 10, grace: 0.18)
    #expect(state.closeDeadline == 10.18)
    state.checkDeadline(at: 10.179)
    #expect(state.phase == .peek)
    state.updateKeepAlive(true, at: 10.179, grace: 0.18)
    state.checkDeadline(at: 11)
    #expect(state.phase == .peek)
    state.updateKeepAlive(false, at: 12, grace: 0.18)
    state.checkDeadline(at: 12.18)
    #expect(state.phase == .retracting)
    state.updateKeepAlive(true, at: 12.19, grace: 0.18)
    #expect(state.phase == .peek)
    state.updateKeepAlive(false, at: 13, grace: 0.18)
    state.checkDeadline(at: 13.18)
    state.finishTransition()
    #expect(state == PanelState())
}

@Test func inputsCompleteIntermediateTransitionsAndEscapeStepsBack() {
    var state = PanelState()
    state.hoverTriggered(on: 2)
    #expect(state.phase == .dripping)
    state.clickPeek()
    #expect(state.phase == .dealing)
    state.finishTransition()
    state.focusCard()
    #expect(state.phase == .focus)
    state.escape()
    #expect(state.phase == .spread)
    state.escape()
    #expect(state.phase == .collecting)
    state.finishTransition()
    #expect(state == PanelState())
    state.openSpread(on: 2)
    state.escape()
    #expect(state.phase == .collecting)
}

@Test func shortcutTogglesAndScreenHandoffKeepsOneOwner() {
    var state = PanelState()
    state.toggleSpread(on: 1)
    #expect(state.phase == .dealing)
    state.toggleSpread(on: 1)
    #expect(state.phase == .collecting)
    state.toggleSpread(on: 2)
    #expect(state.screenID == 2)
    #expect(state.phase == .dealing)
    state.finishTransition()
    state.toggleSpread(on: 3)
    #expect(state.screenID == 3)
    #expect(state.phase == .dealing)
    state.reset()
    #expect(state == PanelState())
}

@Test func strayClicksAndDeadlinesDoNotCreateWindows() {
    var state = PanelState()
    state.clickPeek()
    state.focusCard()
    state.escape()
    state.updateKeepAlive(false, at: 1, grace: 0.18)
    state.checkDeadline(at: 2)
    #expect(state == PanelState())
}

@Test func staleFinishReportsAreIgnored() {
    var state = PanelState()
    state.hoverTriggered(on: 1)
    let drip = state.transition
    state.clickPeek()
    let staleApplied = state.finishTransition(ifCurrent: drip)
    #expect(staleApplied == false)
    #expect(state.phase == .dealing)
    let currentApplied = state.finishTransition(ifCurrent: state.transition)
    #expect(currentApplied)
    #expect(state.phase == .spread)
    let spread = state.transition
    state.escape()
    state.reset()
    // A reset must not reuse an earlier number, or a late report could match a new phase.
    // Walk the same number of steps again; a restarted counter would land on `spread`.
    state.openSpread(on: 1)
    state.finishTransition()
    state.escape()
    #expect(state.phase == .collecting)
    #expect(state.transition != spread)
    let lateApplied = state.finishTransition(ifCurrent: spread)
    #expect(lateApplied == false)
    #expect(state.phase == .collecting)
}

// Final review: with the peek open, resting on the trigger again dropped it a second time.
@Test func restingOnTheTriggerAgainLeavesAnOpenPeekAsItIs() {
    var state = PanelState()
    state.hoverTriggered(on: 1)
    state.finishTransition()
    #expect(state.phase == .peek)
    let open = state
    state.hoverTriggered(on: 1)
    #expect(state == open)
    #expect(state.transition == open.transition)

    // While it is still falling, a second trigger changes nothing either.
    var falling = PanelState()
    falling.hoverTriggered(on: 1)
    let before = falling.transition
    falling.hoverTriggered(on: 1)
    #expect(falling.phase == .dripping)
    #expect(falling.transition == before)

    // Another screen still takes the peek over, and a peek on its way out may be called back.
    state.hoverTriggered(on: 2)
    #expect(state.phase == .dripping)
    #expect(state.screenID == 2)
    state.finishTransition()
    state.updateKeepAlive(false, at: 1, grace: 0.1)
    state.checkDeadline(at: 2)
    #expect(state.phase == .retracting)
    state.hoverTriggered(on: 2)
    #expect(state.phase == .dripping)
}
