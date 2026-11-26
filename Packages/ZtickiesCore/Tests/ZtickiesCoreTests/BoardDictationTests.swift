import Foundation
import Testing
@testable import ZtickiesCore

/// One dictation on the open board after the hold (plan R24, task 7). The times are the plan's start values
/// (section 8): hold after the save 1.2, tick before the slide 0.45, drop away 0.12, back to top 0.20, cancel
/// fade 0.12, fly back 0.22, keep after a failed save 6. Expected effects come from the plan's list, not the code.
@Suite struct BoardDictationTests {
    private let times = BoardDictation.Times(hold: 1.2, tickHold: 0.45, dropAway: 0.12, backToTop: 0.20,
                                             cancelFade: 0.12, flyBack: 0.22, keep: 6)

    private func session(_ kind: BoardDictation.Kind) -> BoardDictation { BoardDictation(kind: kind, times: times) }

    @Test func cardSaveTicksAndToastsThenDropsAwayAndGoesBackToTopAfterTheHold() {
        var board = session(.card)
        #expect(board.phase == .listening)
        #expect(board.nextTick == nil)
        #expect(board.saved(at: 100) == [.tick, .showToast(.added)])
        #expect(board.phase == .saved(at: 100))
        #expect(board.tick(at: 101.19) == [])
        #expect(board.tick(at: 100 + 1.2) == [.dropAway, .backToTop])
        #expect(board.tick(at: 100 + 1.2 + 0.19) == [])
        #expect(board.tick(at: 100 + 1.2 + 0.20) == [.end])
        #expect(board.phase == .done)
        #expect(board.nextTick == nil)
    }

    @Test func glassSaveTicksAndToastsThenSlidesAndDropsAwayAfterTheTick() {
        var board = session(.glass)
        #expect(board.saved(at: 100) == [.tick, .showToast(.created)])
        #expect(board.tick(at: 100.44) == [])
        #expect(board.tick(at: 100 + 0.45) == [.slide, .dropAway])
        #expect(board.tick(at: 100 + 0.45 + 0.12) == [.end])
        #expect(board.phase == .done)
    }

    @Test func toolbarSaveTicksAndToastsThenDropsAwayAfterTheHold() {
        var board = session(.toolbar)
        #expect(board.saved(at: 100) == [.tick, .showToast(.created)])
        #expect(board.tick(at: 101.19) == [])
        #expect(board.tick(at: 100 + 1.2) == [.dropAway])
        #expect(board.tick(at: 100 + 1.2 + 0.12) == [.end])
    }

    @Test func caretSaveSaysAddedAndDropsAwayAfterTheHold() {
        var board = session(.caret)
        #expect(board.saved(at: 100) == [.tick, .showToast(.added)])
        #expect(board.tick(at: 100 + 1.2) == [.dropAway])
        #expect(board.tick(at: 100 + 1.2 + 0.12) == [.end])
    }

    @Test func nothingHeardDropsAwayWithNoToast() {
        var board = session(.card)
        #expect(board.nothingHeard(at: 100) == [.dropAway])
        #expect(board.phase == .cancelled(at: 100))
        #expect(board.tick(at: 100.11) == [])
        #expect(board.tick(at: 100 + 0.12) == [.end])
    }

    @Test func cancelOnACardFadesTheWordsWithNoToast() {
        var board = session(.card)
        #expect(board.cancel(at: 100) == [.fadeWords, .dropAway])
        #expect(board.phase == .cancelled(at: 100))
        #expect(board.tick(at: 100 + 0.12) == [.end])
    }

    @Test func cancelInTheToolbarCaseFliesTheCardBack() {
        var board = session(.toolbar)
        #expect(board.cancel(at: 100) == [.dropAway, .flyBack])
        #expect(board.tick(at: 100.21) == [])
        #expect(board.tick(at: 100 + 0.22) == [.end])
    }

    @Test func aFailedSaveOnTheGlassKeepsThePaperThenLeavesAfterTheKeep() {
        var board = session(.glass)
        #expect(board.failed(at: 100) == [.keepThenLeave])
        #expect(board.phase == .failed(at: 100))
        #expect(board.tick(at: 105.99) == [])
        #expect(board.tick(at: 100 + 6) == [.dropAway])
        #expect(board.tick(at: 100 + 6 + 0.12) == [.end])
    }

    @Test func inputDuringTheDisplayGivesEveryPendingEffectAtOnceThenEnds() {
        var board = session(.card)
        _ = board.saved(at: 100)
        #expect(board.input() == [.dropAway, .backToTop, .end])
        #expect(board.phase == .done)
        #expect(board.tick(at: 102) == [])
    }

    @Test func theBoardClosingEndsWithNoToast() {
        var board = session(.card)
        #expect(board.boardClosing() == [.end])
        #expect(board.phase == .done)
        // The words of the closing are saved after it (plan R15): no tick, no toast.
        #expect(board.saved(at: 100) == [])
    }

    @Test func anEventAfterDoneGivesNothing() {
        var board = session(.glass)
        _ = board.saved(at: 100)
        _ = board.tick(at: 100 + 0.45)
        _ = board.tick(at: 100 + 0.45 + 0.12)
        #expect(board.phase == .done)
        #expect(board.saved(at: 101) == [])
        #expect(board.failed(at: 101) == [])
        #expect(board.nothingHeard(at: 101) == [])
        #expect(board.cancel(at: 101) == [])
        #expect(board.input() == [])
        #expect(board.boardClosing() == [])
        #expect(board.tick(at: 200) == [])
    }
}
