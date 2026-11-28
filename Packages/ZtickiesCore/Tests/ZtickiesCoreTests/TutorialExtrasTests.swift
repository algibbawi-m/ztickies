import Foundation
import Testing
@testable import ZtickiesCore

/// "More to try": five extras offered once the six steps are done, or from the start on a replay.
@Suite struct TutorialExtrasTests {
    /// A guide with its six steps done: hover on, a shortcut set, dictation taught.
    private func complete(fromStart: Bool = false) -> TutorialGuide {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true, extrasFromStart: fromStart)
        for event: TutorialGuide.Event in [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true),
                                           .surface(.none), .dictated, .shortcutUsed] {
            guide.handle(event)
        }
        #expect(guide.isComplete)
        return guide
    }

    private func stages(_ guide: TutorialGuide) -> [TutorialGuide.ExtraStage] {
        TutorialGuide.Extra.allCases.map(guide.stage)
    }

    @Test func aNewGuideHasAllFiveUnticked() {
        let guide = TutorialGuide(hover: true, shortcut: true, dictation: true)
        #expect(TutorialGuide.Extra.allCases == [.boards, .hashtags, .done, .newStickyAtPointer, .pinToScreen])
        #expect(stages(guide) == [.first, .first, .first, .first, .first])
        #expect(guide.extrasLeft == 5)
        #expect(!guide.extrasLive)
        #expect(!TutorialGuide(hover: false, shortcut: true).extrasFromStart)
        #expect(complete().extrasLive)
        #expect(stages(complete()) == [.first, .first, .first, .first, .first])
    }

    @Test func boardsTakeTwoStages() {
        var guide = complete()
        guide.handle(.boardMade)
        #expect(guide.stage(.boards) == .second)
        // Another board made is not going back.
        guide.handle(.boardMade)
        #expect(guide.stage(.boards) == .second)
        guide.handle(.boardOpened)
        #expect(guide.stage(.boards) == .ticked)
        #expect(guide.extrasLeft == 4)
        #expect(stages(guide) == [.ticked, .first, .first, .first, .first])
    }

    @Test func openingABoardBeforeMakingOneDoesNothing() {
        var guide = complete()
        guide.handle(.boardOpened)
        #expect(guide.stage(.boards) == .first)
        guide.handle(.boardMade)
        guide.handle(.boardOpened)
        #expect(guide.stage(.boards) == .ticked)
    }

    @Test func hashtagsTakeTwoStages() {
        var guide = complete()
        guide.handle(.tagWritten)
        #expect(guide.stage(.hashtags) == .second)
        guide.handle(.tagWritten)
        #expect(guide.stage(.hashtags) == .second)
        guide.handle(.tagFiltered)
        #expect(guide.stage(.hashtags) == .ticked)
        // Ticked stays ticked.
        guide.handle(.tagWritten)
        #expect(guide.stage(.hashtags) == .ticked)
    }

    @Test func choosingATagTicksHashtagsFromTheFirstStage() {
        var guide = complete()
        guide.handle(.tagFiltered)
        #expect(guide.stage(.hashtags) == .ticked)
        #expect(stages(guide) == [.first, .ticked, .first, .first, .first])
    }

    @Test func floatingShortcutTicksOnlyAfterTypingInTheSameSticky() {
        let note = UUID(), other = UUID()
        var guide = complete()
        guide.handle(.surface(.spread))
        guide.handle(.newStickyAtPointer(note))
        #expect(guide.stage(.newStickyAtPointer) == .first)
        guide.handle(.surface(.none))
        guide.handle(.floatingStickyTyped(note))
        #expect(guide.stage(.newStickyAtPointer) == .first)
        guide.handle(.newStickyAtPointer(note))
        #expect(guide.stage(.newStickyAtPointer) == .second)
        guide.handle(.floatingStickyTyped(other))
        #expect(guide.stage(.newStickyAtPointer) == .second)
        guide.handle(.floatingStickyTyped(note))
        #expect(guide.stage(.newStickyAtPointer) == .ticked)
    }

    @Test func pinPracticeTicksOnlyAfterPuttingAwayTheSameSticky() {
        let note = UUID(), other = UUID()
        var guide = complete()
        guide.handle(.putAwayFromScreen(note))
        #expect(guide.stage(.pinToScreen) == .first)
        guide.handle(.pinnedToScreen(note))
        #expect(guide.stage(.pinToScreen) == .second)
        guide.handle(.putAwayFromScreen(other))
        #expect(guide.stage(.pinToScreen) == .second)
        guide.handle(.putAwayFromScreen(note))
        #expect(guide.stage(.pinToScreen) == .ticked)
    }

    @Test func theFiveTickInAnyOrder() {
        let note = UUID()
        let paths: [[TutorialGuide.Event]] = [
            [.pinnedToScreen(note), .newStickyAtPointer(note), .tagFiltered, .boardMade,
             .markedDone, .putAwayFromScreen(note), .floatingStickyTyped(note), .boardOpened],
            [.markedDone, .tagWritten, .boardMade, .boardOpened, .pinnedToScreen(note),
             .putAwayFromScreen(note), .tagFiltered, .newStickyAtPointer(note), .floatingStickyTyped(note)],
        ]
        for path in paths {
            var guide = complete()
            path.forEach { guide.handle($0) }
            #expect(stages(guide) == [.ticked, .ticked, .ticked, .ticked, .ticked])
            #expect(guide.extrasLeft == 0)
        }
    }

    @Test func extrasBeforeTheSixStepsAreDoneAreIgnored() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true)
        for event: TutorialGuide.Event in [.boardMade, .boardOpened, .tagWritten, .tagFiltered, .markedDone, .newStickyAtPointer(UUID()), .pinnedToScreen(UUID())] {
            guide.handle(event)
        }
        #expect(stages(guide) == [.first, .first, .first, .first, .first])
        #expect(guide.current == .reach && guide.done == 0)
        // Half-way through the steps: still ignored.
        guide.handle(.surface(.spread))
        guide.handle(.markedDone)
        #expect(guide.stage(.done) == .first)
        #expect(guide.current == .make)
    }

    @Test func theExtrasLeaveTheSixStepsAlone() {
        var guide = complete()
        let before = (guide.done, guide.surface, guide.skippedDictation)
        for event: TutorialGuide.Event in [.boardMade, .boardOpened, .tagWritten, .tagFiltered, .markedDone, .newStickyAtPointer(UUID()), .pinnedToScreen(UUID())] {
            guide.handle(event)
        }
        #expect(guide.done == before.0 && guide.surface == before.1 && guide.skippedDictation == before.2)
        #expect(guide.isComplete)
    }

    // A replay shows the five from the start, and they are live at once.

    @Test func onAReplayAnExtraTicksBeforeTheSixStepsAndLeavesThemAlone() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true, extrasFromStart: true)
        #expect(guide.extrasFromStart && guide.extrasLive)
        guide.handle(.markedDone)
        #expect(guide.stage(.done) == .ticked)
        #expect(guide.current == .reach && guide.done == 0)
        guide.handle(.boardMade)
        #expect(guide.stage(.boards) == .second)
        guide.handle(.surface(.spread))
        guide.handle(.pinnedToScreen(UUID()))
        #expect(guide.current == .make && guide.done == 1)
        #expect(stages(guide) == [.second, .first, .ticked, .first, .second])
    }

    @Test func onAReplayFinishingTheSixKeepsTheExtrasTicks() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true, extrasFromStart: true)
        guide.handle(.tagFiltered)
        guide.handle(.boardMade)
        for event: TutorialGuide.Event in [.surface(.spread), .focusBegan(new: true), .focusEnded(wrote: true),
                                           .surface(.none), .dictated, .shortcutUsed] {
            guide.handle(event)
        }
        #expect(guide.isComplete)
        #expect(stages(guide) == [.second, .ticked, .first, .first, .first])
        guide.handle(.boardOpened)
        #expect(guide.stage(.boards) == .ticked)
        #expect(guide.extrasLeft == 3)
    }

    @Test func aReplayWithoutTheFlagStillIgnoresEarlyExtras() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true, extrasFromStart: false)
        guide.handle(.tagFiltered)
        #expect(guide.stage(.hashtags) == .first)
    }
}
