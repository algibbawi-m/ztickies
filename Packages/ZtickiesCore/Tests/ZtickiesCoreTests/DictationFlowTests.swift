import Foundation
import Testing
@testable import ZtickiesCore

/// One dictation session's decisions (v2 dictation plan, task 3, with the orchestrator's ruling 4: no fetch).
@Suite struct DictationFlowTests {
    typealias A = DictationFlow.Action

    private func flow() -> DictationFlow { DictationFlow(limit: 300, warning: 30, tail: 0.25, confirmWait: 0.6) }

    private let listeningCancelled: [A] = [.stopMicrophone, .cancelEngine, .discard, .hideListening(saved: false)]

    private func started(_ mode: DictationFlow.Mode = .hold) -> DictationFlow {
        var f = flow()
        _ = f.begin(mode: mode, microphone: .granted, model: .ready, store: true, at: 0)
        return f
    }

    @Test func aReadyHoldListensThenSavesAfterTheTail() {
        var f = flow()
        #expect(f.begin(mode: .hold, microphone: .granted, model: .ready, store: true, at: 0)
                == [.openMicrophone, .startEngine, .showListening])
        #expect(f.release(at: 2.0) == [])
        #expect(f.tick(at: 2.25) == [.stopMicrophone, .finishEngine])
        #expect(f.words("Buy milk.", final: true) == [])
        #expect(f.engineFinished() == [.save("Buy milk."), .hideListening(saved: true)])
    }

    @Test func theTailWaitsBeforeTheMicrophoneStops() {
        var f = started()
        _ = f.release(at: 2.0)
        #expect(f.nextTick == 2.25)
        #expect(f.tick(at: 2.24) == [])
    }

    @Test func afterTheConfirmWaitTheProvisionalWordsAreSaved() {
        var f = started()
        _ = f.release(at: 2.0)
        #expect(f.tick(at: 2.25) == [.stopMicrophone, .finishEngine])
        #expect(f.words("and eggs", final: false) == [])
        #expect(f.tick(at: 2.8) == [])
        #expect(f.tick(at: 2.85) == [.cancelEngine, .save("and eggs"), .hideListening(saved: true)])
    }

    @Test func silenceSavesNothing() {
        var f = started()
        _ = f.release(at: 2.0)
        _ = f.tick(at: 2.25)
        #expect(f.engineFinished() == [.discard, .hideListening(saved: false)])
    }

    @Test func cancelOrOtherInputWhileListeningDiscards() {
        for mode in [DictationFlow.Mode.hold, .optionHold, .keys] {
            var cancelled = started(mode)
            #expect(cancelled.cancel() == listeningCancelled)
            var interrupted = started(mode)
            _ = interrupted.words("Buy", final: false)
            #expect(interrupted.otherInput() == listeningCancelled)
        }
    }

    @Test func otherInputDoesNotStopAMenuSession() {
        var f = started(.menu)
        #expect(f.otherInput() == [])
        #expect(f.cancel() == listeningCancelled)
    }

    @Test func pressingTheFloatingPaperCancelsListeningButKeepsReleasedWords() {
        for mode in [DictationFlow.Mode.hold, .optionHold, .keys, .menu] {
            var listening = started(mode)
            #expect(listening.otherInput(includingMenu: true) == listeningCancelled)
            var released = started(mode)
            _ = released.words("Keep me", final: false)
            _ = released.release(at: 1)
            #expect(released.otherInput(includingMenu: true) == [])
            _ = released.tick(at: 1.25)
            #expect(released.otherInput(includingMenu: true) == [])
            #expect(released.engineFinished() == [.save("Keep me"), .hideListening(saved: true)])
        }
    }

    @Test(arguments: [DictationFlow.Mode.hold, .optionHold, .keys])
    func theFirstHoldShowsItsChipAndAsksOnlyAtACleanRelease(mode: DictationFlow.Mode) {
        var f = flow()
        #expect(f.begin(mode: mode, microphone: .notAsked, model: .ready, store: true, at: 0)
                == [.showHeldChip(.microphoneNotAsked)])
        #expect(!f.isRunning && f.nextTick == nil)
        #expect(f.microphoneAnswered(true) == [])
        #expect(f.tick(at: 10) == [])
        #expect(f.release(at: 11) == [.hideHeldChip, .askMicrophone])
        #expect(f.release(at: 12) == [])
        #expect(f.microphoneAnswered(true) == [.chip(.ready)])
        // Nothing was opened: the next hold starts a session.
        #expect(f.begin(mode: mode, microphone: .granted, model: .ready, store: true, at: 13)
                == [.openMicrophone, .startEngine, .showListening])
    }

    @Test(arguments: [DictationFlow.Mode.hold, .optionHold, .keys])
    func aRefusedHoldClearsOnCancellationOrInterruption(mode: DictationFlow.Mode) {
        for (microphone, model) in [(DictationFlow.Microphone.notAsked, DictationFlow.Model.ready),
                                    (.denied, .ready), (.granted, .warming), (.granted, .unavailable)] {
            var f = flow()
            _ = f.begin(mode: mode, microphone: microphone, model: model, store: true, at: 0)
            #expect(f.cancel() == [.hideHeldChip])
            #expect(f.release(at: 1) == [])
            #expect(f.microphoneAnswered(true) == [])
            _ = f.begin(mode: mode, microphone: microphone, model: model, store: true, at: 2)
            #expect(f.otherInput() == [.hideHeldChip])
            #expect(f.release(at: 3) == [])
            _ = f.begin(mode: mode, microphone: microphone, model: model, store: true, at: 4)
            #expect(f.interrupted() == [.hideHeldChip])
            #expect(f.release(at: 5) == [])
            #expect(f.microphoneAnswered(true) == [])
        }
    }

    @Test func theFirstMenuDictationAsksAtOnce() {
        var f = flow()
        #expect(f.begin(mode: .menu, microphone: .notAsked, model: .ready, store: true, at: 0) == [.askMicrophone])
        #expect(f.microphoneAnswered(true) == [.chip(.ready)])
    }

    @Test(arguments: [DictationFlow.Mode.hold, .optionHold, .keys])
    func blockedHoldsShowTheirReasonBeforeRelease(mode: DictationFlow.Mode) {
        let refusals: [(DictationFlow.Microphone, DictationFlow.Model, DictationFlow.Chip, [A])] = [
            (.denied, .ready, .microphoneOff, [.hideHeldChip, .chip(.microphoneOff)]),
            (.granted, .unavailable, .modelUnavailable, [.hideHeldChip]),
            (.granted, .warming, .modelWarming, [.hideHeldChip]),
            (.notAsked, .warming, .modelWarming, [.hideHeldChip])
        ]
        for (microphone, model, chip, released) in refusals {
            var f = flow()
            #expect(f.begin(mode: mode, microphone: microphone, model: model, store: true, at: 0)
                    == [.showHeldChip(chip)])
            #expect(!f.isRunning && f.nextTick == nil)
            #expect(f.tick(at: 10) == [])
            #expect(f.release(at: 11) == released)
            #expect(!f.isRunning)
        }
    }

    @Test func deniedMicrophoneAndMissingModelStillShowFromTheMenu() {
        var f = flow()
        #expect(f.begin(mode: .menu, microphone: .denied, model: .ready, store: true, at: 0) == [.chip(.microphoneOff)])
        #expect(f.begin(mode: .menu, microphone: .granted, model: .unavailable, store: true, at: 0)
                == [.chip(.modelUnavailable)])
    }

    // MARK: The built-in model getting ready (v2 Parakeet plan, task 5)

    @Test func theMenuWhileTheModelGetsReadyShowsTheChipAtOnce() {
        var f = flow()
        #expect(f.begin(mode: .menu, microphone: .granted, model: .warming, store: true, at: 0) == [.chip(.modelWarming)])
        #expect(!f.isRunning)
    }

    @Test func anEngineThatNeverStartsSavesNothingAndSaysTheModelIsGettingReady() {
        var f = started()
        #expect(f.release(at: 2.0) == [])
        #expect(f.tick(at: 2.25) == [.stopMicrophone, .finishEngine])
        #expect(f.tick(at: 2.85) == [.cancelEngine, .discard, .chip(.modelWarming), .hideListening(saved: false)])
    }

    @Test func anEngineThatStartedEndsAsToday() {
        var f = started()
        #expect(f.engineStarted(at: 0, wait: nil) == [])
        _ = f.release(at: 2.0)
        #expect(f.tick(at: 2.25) == [.stopMicrophone, .finishEngine])
        _ = f.words("and eggs", final: false)
        #expect(f.tick(at: 2.85) == [.cancelEngine, .save("and eggs"), .hideListening(saved: true)])
        var silent = started()
        _ = silent.engineStarted(at: 0, wait: nil)
        _ = silent.release(at: 2.0)
        _ = silent.tick(at: 2.25)
        #expect(silent.tick(at: 2.85) == [.cancelEngine, .discard, .hideListening(saved: false)])
    }

    @Test func noNotesFolderDoesNothing() {
        var f = flow()
        #expect(f.begin(mode: .hold, microphone: .granted, model: .ready, store: false, at: 0) == [])
        #expect(f.release(at: 1.0) == [])
    }

    @Test func aSecondBeginWhileASessionRunsDoesNothing() {
        var f = started()
        #expect(f.begin(mode: .menu, microphone: .granted, model: .ready, store: true, at: 1.0) == [])
    }

    @Test func stopFromTheMenuIsARelease() {
        var f = started(.menu)
        #expect(f.stop(at: 2.0) == [])
        #expect(f.tick(at: 2.25) == [.stopMicrophone, .finishEngine])
    }

    @Test func theLimitWarnsThenEndsTheSession() {
        var f = started()
        #expect(f.tick(at: 269.9) == [])
        #expect(f.tick(at: 270) == [.countdown])
        #expect(f.tick(at: 300) == [])
        #expect(f.tick(at: 300.25) == [.stopMicrophone, .finishEngine])
    }

    // MARK: A cut-off dictation keeps every word shown (orchestrator's ruling 10)

    @Test func anInterruptionSavesEveryWordShown() {
        var f = started()
        _ = f.words("Buy milk.", final: true)
        _ = f.words("and", final: false)
        #expect(f.interrupted() == [.stopMicrophone, .cancelEngine, .save("Buy milk. and"), .hideListening(saved: true)])
        // Nothing confirmed yet: the built-in engine confirms no word in the first 6 s.
        var g = started()
        _ = g.words("Call the dentist", final: false)
        #expect(g.interrupted() == [.stopMicrophone, .cancelEngine, .save("Call the dentist"),
                                    .hideListening(saved: true)])
        var h = started()
        #expect(h.interrupted() == listeningCancelled)
    }

    @Test func anInterruptionInTheTailOrTheLastWordsWaitSavesEveryWordShown() {
        var tail = started()
        _ = tail.words("Call the dentist", final: false)
        _ = tail.release(at: 2.0)
        #expect(tail.interrupted() == [.stopMicrophone, .cancelEngine, .save("Call the dentist"),
                                       .hideListening(saved: true)])
        var finishing = started()
        _ = finishing.words("Buy milk.", final: true)
        _ = finishing.words("and", final: false)
        _ = finishing.release(at: 2.0)
        _ = finishing.tick(at: 2.25, wait: 4.2)
        #expect(finishing.interrupted() == [.cancelEngine, .save("Buy milk. and"), .hideListening(saved: true)])
        var empty = started()
        _ = empty.release(at: 2.0)
        _ = empty.tick(at: 2.25)
        #expect(empty.interrupted() == [.cancelEngine, .discard, .hideListening(saved: false)])
    }

    @Test func anEngineFailureSavesEveryWordShownAndSaysSo() {
        var f = started()
        _ = f.words("Buy milk.", final: true)
        _ = f.words("and", final: false)
        #expect(f.engineFailed() == [.stopMicrophone, .save("Buy milk. and"), .chip(.stopped),
                                     .hideListening(saved: true)])
        var g = started()
        _ = g.words("Call the dentist", final: false)
        #expect(g.engineFailed() == [.stopMicrophone, .save("Call the dentist"), .chip(.stopped),
                                     .hideListening(saved: true)])
        var h = started()
        #expect(h.engineFailed() == [.stopMicrophone, .discard, .chip(.stopped), .hideListening(saved: false)])
    }

    @Test func anEngineFailureInTheTailOrTheLastWordsWaitSavesEveryWordShown() {
        var tail = started()
        _ = tail.words("Call the dentist", final: false)
        _ = tail.release(at: 2.0)
        #expect(tail.engineFailed() == [.stopMicrophone, .save("Call the dentist"), .chip(.stopped),
                                        .hideListening(saved: true)])
        var finishing = started()
        _ = finishing.words("Buy milk.", final: true)
        _ = finishing.words("and", final: false)
        _ = finishing.release(at: 2.0)
        _ = finishing.tick(at: 2.25)
        #expect(finishing.engineFailed() == [.save("Buy milk. and"), .chip(.stopped), .hideListening(saved: true)])
    }

    // MARK: One last pass over the whole session (orchestrator's ruling 9)

    @Test func theLastPassWaitGrowsWithTheAudio() {
        #expect(abs(DictationFlow.lastPassWait(audio: 0) - 0.6) < 1e-9)
        #expect(abs(DictationFlow.lastPassWait(audio: 30) - 0.96) < 1e-9)
        #expect(abs(DictationFlow.lastPassWait(audio: 300) - 4.2) < 1e-9)
    }

    @Test func aWholeTextInsideTheSessionsWaitReplacesTheShownWordsAndIsSaved() {
        var f = started()
        _ = f.engineStarted(at: 0, wait: nil)
        _ = f.words("remember Remember to renew", final: true)
        _ = f.words("the the torch", final: false)
        _ = f.release(at: 30.0)
        #expect(f.tick(at: 30.25, wait: 0.96) == [.stopMicrophone, .finishEngine])
        #expect(f.nextTick.map { abs($0 - 31.21) < 1e-9 } == true)
        // At 0.6 s the default wait would have ended: this session's wait has not.
        #expect(f.tick(at: 30.85) == [])
        #expect(f.wholeText("Remember to renew the library books. Pack the torch.") == [])
        #expect(f.text.shown == "Remember to renew the library books. Pack the torch.")
        #expect(f.engineFinished() == [.save("Remember to renew the library books. Pack the torch."),
                                      .hideListening(saved: true)])
    }

    @Test func aWholeTextAfterTheSessionsWaitIsTooLateAndTheShownWordsAreSaved() {
        var f = started()
        _ = f.engineStarted(at: 0, wait: nil)
        _ = f.words("remember Remember to renew", final: true)
        _ = f.words("the the torch", final: false)
        _ = f.release(at: 30.0)
        _ = f.tick(at: 30.25, wait: 0.96)
        #expect(f.tick(at: 31.2) == [])
        #expect(f.tick(at: 31.21) == [.cancelEngine, .save("remember Remember to renew the the torch"),
                                      .hideListening(saved: true)])
        #expect(f.wholeText("Remember to renew the library books.") == [])
        #expect(f.engineFinished() == [])
    }

    @Test func anEmptyWholeTextKeepsTheShownWords() {
        var f = started()
        _ = f.words("Buy milk.", final: true)
        _ = f.release(at: 2.0)
        _ = f.tick(at: 2.25, wait: 0.63)
        #expect(f.wholeText("  ") == [])
        #expect(f.engineFinished() == [.save("Buy milk."), .hideListening(saved: true)])
    }

    @Test func theWaitIsForOneSessionOnly() {
        var f = started()
        _ = f.engineStarted(at: 0, wait: nil)
        _ = f.release(at: 2.0)
        _ = f.tick(at: 2.25, wait: 4.2)
        _ = f.words("Buy milk.", final: true)
        _ = f.engineFinished()
        // The next session, with no wait given, waits the confirm wait (0.6 s), as Apple's engine does.
        _ = f.begin(mode: .hold, microphone: .granted, model: .ready, store: true, at: 10)
        _ = f.engineStarted(at: 10, wait: nil)
        _ = f.words("and eggs", final: false)
        _ = f.release(at: 12.0)
        #expect(f.tick(at: 12.25) == [.stopMicrophone, .finishEngine])
        #expect(f.tick(at: 12.85) == [.cancelEngine, .save("and eggs"), .hideListening(saved: true)])
    }

    // MARK: An engine that starts during the last-words wait gets its own wait (orchestrator's ruling 11)

    private func near(_ a: TimeInterval?, _ b: TimeInterval) -> Bool { a.map { abs($0 - b) < 1e-9 } == true }

    @Test func anEngineStartedBeforeTheTailEndsLeavesTheDeadlineAsTheTickSetIt() {
        var listening = started()
        _ = listening.engineStarted(at: 1.0, wait: 4.2)
        _ = listening.release(at: 2.0)
        _ = listening.tick(at: 2.25, wait: 0.6)
        #expect(near(listening.nextTick, 2.85))
        var tail = started()
        _ = tail.release(at: 2.0)
        _ = tail.engineStarted(at: 2.1, wait: 4.2)
        _ = tail.tick(at: 2.25, wait: 0.6)
        #expect(near(tail.nextTick, 2.85))
    }

    @Test func anEngineStartedInsideTheWaitGetsItsOwnWait() {
        var f = started()
        _ = f.release(at: 2.0)
        #expect(f.tick(at: 2.25, wait: 0.6) == [.stopMicrophone, .finishEngine])
        // 0.1 s into the 0.6 s wait, an engine that heard a long held recording starts.
        #expect(f.engineStarted(at: 2.35, wait: 0.96) == [])
        #expect(near(f.nextTick, 3.31))
        #expect(f.tick(at: 2.85) == [])
        _ = f.words("Call the dentist", final: false)
        #expect(f.tick(at: 3.31) == [.cancelEngine, .save("Call the dentist"), .hideListening(saved: true)])
    }

    @Test func anEngineStartedInsideTheWaitNeverShortensIt() {
        var f = started()
        _ = f.release(at: 2.0)
        _ = f.tick(at: 2.25, wait: 4.2)
        #expect(f.engineStarted(at: 2.35, wait: 0.6) == [])
        #expect(near(f.nextTick, 6.45))
    }

    @Test func anEngineStartedInsideTheWaitWithNoWaitOfItsOwnGetsTheConfirmWait() {
        var f = started()
        _ = f.release(at: 2.0)
        _ = f.tick(at: 2.25)
        _ = f.engineStarted(at: 2.5, wait: nil)
        #expect(near(f.nextTick, 3.1))
    }
}
