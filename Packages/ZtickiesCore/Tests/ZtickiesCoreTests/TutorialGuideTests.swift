import Testing
@testable import ZtickiesCore

@Suite struct TutorialGuideTests {
    @Test func everyStepWaitsForItsOwnAction() {
        var guide = TutorialGuide(hover: true, shortcut: true)
        #expect(guide.steps == [.reach, .make, .write, .putAway, .shortcut])
        #expect(guide.current == .reach)

        // Things that are not the step's action change nothing.
        guide.handle(.shortcutUsed)
        guide.handle(.focusBegan(new: false))
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.surface(.none))
        #expect(guide.current == .reach)

        guide.handle(.surface(.peek))
        #expect(guide.current == .make)
        // Opening the spread, or an old sticky, is not making a sticky.
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: false))
        guide.handle(.focusEnded(wrote: true))
        #expect(guide.current == .make)

        guide.handle(.focusBegan(new: true))
        #expect(guide.current == .write)
        guide.handle(.focusEnded(wrote: true))
        #expect(guide.current == .putAway)
        // The spread is still open: the step waits.
        guide.handle(.shortcutUsed)
        guide.handle(.surface(.spread))
        #expect(guide.current == .putAway)
        guide.handle(.surface(.none))
        #expect(guide.current == .shortcut)

        // Opening by hover is not the shortcut.
        guide.handle(.surface(.peek))
        guide.handle(.surface(.spread))
        #expect(guide.current == .shortcut)
        #expect(!guide.isComplete)
        guide.handle(.shortcutUsed)
        #expect(guide.isComplete)
        #expect(guide.current == nil)
        #expect(guide.done == 5)

        // Complete stays complete.
        guide.handle(.focusEnded(wrote: false))
        guide.handle(.surface(.none))
        #expect(guide.done == 5)
    }

    @Test func anEmptyNewStickyIsMadeAgain() {
        var guide = TutorialGuide(hover: true, shortcut: true)
        guide.handle(.surface(.peek))
        guide.handle(.focusBegan(new: true))
        #expect(guide.current == .write)
        // Left empty, the sticky is discarded: there is nothing to put away yet.
        guide.handle(.focusEnded(wrote: false))
        #expect(guide.current == .make)
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        #expect(guide.current == .putAway)
    }

    @Test func theNewStickyShortcutDoesTheFirstTwoSteps() {
        var guide = TutorialGuide(hover: true, shortcut: true)
        guide.handle(.focusBegan(new: true))
        #expect(guide.current == .write)
        #expect(guide.done == 2)
    }

    @Test func closingWhileWritingAlsoPutsAway() {
        var guide = TutorialGuide(hover: true, shortcut: true)
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        // The host reports the sticky left first, then the empty screen.
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.surface(.none))
        #expect(guide.current == .shortcut)
    }

    @Test func withHoverOffTheShortcutStartsItAndIsNotTaughtTwice() {
        var guide = TutorialGuide(hover: false, shortcut: true)
        #expect(guide.reachesByShortcut)
        #expect(guide.steps == [.reach, .make, .write, .putAway])
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        #expect(!guide.isComplete)
        guide.handle(.surface(.none))
        #expect(guide.isComplete)
    }

    @Test func withNoShortcutThereIsNoShortcutStep() {
        let guide = TutorialGuide(hover: true, shortcut: false)
        #expect(!guide.reachesByShortcut)
        #expect(guide.steps == [.reach, .make, .write, .putAway])
        #expect(!TutorialGuide(hover: false, shortcut: false).reachesByShortcut)
    }

    @Test func itRemembersWhatIsOnScreen() {
        var guide = TutorialGuide(hover: true, shortcut: true)
        #expect(guide.surface == .none)
        guide.handle(.surface(.peek))
        #expect(guide.surface == .peek)
        guide.handle(.surface(.none))
        #expect(guide.surface == .none)
        #expect(guide.current == .make)
    }

    @Test func withDictationTheDictateStepComesAfterPuttingAway() {
        #expect(TutorialGuide(hover: true, shortcut: true, dictation: true).steps
                == [.reach, .make, .write, .putAway, .dictate, .shortcut])
        #expect(TutorialGuide(hover: false, shortcut: true, dictation: true).steps
                == [.reach, .make, .write, .putAway, .dictate])
        #expect(TutorialGuide(hover: true, shortcut: false, dictation: true).steps
                == [.reach, .make, .write, .putAway, .dictate])
    }

    @Test func withDictationOffTheStepsAreAsBefore() {
        #expect(TutorialGuide(hover: true, shortcut: true, dictation: false).steps
                == [.reach, .make, .write, .putAway, .shortcut])
        #expect(TutorialGuide(hover: false, shortcut: true, dictation: false).steps
                == [.reach, .make, .write, .putAway])
        #expect(TutorialGuide(hover: true, shortcut: false, dictation: false).steps
                == [.reach, .make, .write, .putAway])
    }

    @Test func aDictationBeforeTheStepDoesNotTickItOrCountLater() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true)
        guide.handle(.dictated)
        #expect(guide.current == .reach)
        guide.handle(.surface(.spread))
        guide.handle(.dictated)
        #expect(guide.current == .make)
        guide.handle(.focusBegan(new: true))
        guide.handle(.dictated)
        #expect(guide.current == .write)
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.dictated)
        #expect(guide.current == .putAway)
        guide.handle(.surface(.none))
        // The dictations before the step were not saved up for it.
        #expect(guide.current == .dictate)
        #expect(guide.done == 4)
    }

    @Test func aDictationAtTheStepTicksIt() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true)
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.surface(.none))
        #expect(guide.current == .dictate)
        // Other things the owner does at this step change nothing.
        guide.handle(.shortcutUsed)
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.focusEnded(wrote: false))
        guide.handle(.surface(.none))
        #expect(guide.current == .dictate)
        guide.handle(.dictated)
        #expect(guide.current == .shortcut)
        guide.handle(.dictated)
        #expect(guide.current == .shortcut)
        guide.handle(.shortcutUsed)
        #expect(guide.isComplete)
        #expect(guide.done == 6)
    }

    @Test func aDictationCanBeTheLastStep() {
        var guide = TutorialGuide(hover: false, shortcut: true, dictation: true)
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.surface(.none))
        #expect(!guide.isComplete)
        guide.handle(.dictated)
        #expect(guide.isComplete)
    }

    @Test func theDictationStepCanBePassedOverAndIsNotCountedAsDone() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true)
        // Passing over is only for the dictation step, while it is the owner's step.
        guide.handle(.dictationSkipped)
        #expect(guide.current == .reach)
        #expect(!guide.skippedDictation)
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.surface(.none))
        #expect(guide.current == .dictate)
        guide.handle(.dictationSkipped)
        // The walkthrough goes on, so a person with the microphone off still reaches the last page.
        #expect(guide.current == .shortcut)
        #expect(guide.skippedDictation)
        guide.handle(.shortcutUsed)
        #expect(guide.isComplete)
    }

    @Test func aDictationThatWasDoneIsNotMarkedAsPassedOver() {
        var guide = TutorialGuide(hover: false, shortcut: true, dictation: true)
        guide.handle(.surface(.spread))
        guide.handle(.focusBegan(new: true))
        guide.handle(.focusEnded(wrote: true))
        guide.handle(.surface(.none))
        guide.handle(.dictated)
        guide.handle(.dictationSkipped)
        #expect(guide.isComplete)
        #expect(!guide.skippedDictation)
    }

    @Test func theVoiceModelIsWantedFromTheWriteStepToTheDictateStep() {
        var guide = TutorialGuide(hover: true, shortcut: true, dictation: true)
        #expect(!guide.needsVoiceModel)
        guide.handle(.surface(.peek))
        #expect(!guide.needsVoiceModel)
        guide.handle(.focusBegan(new: true))
        #expect(guide.current == .write)
        #expect(guide.needsVoiceModel)
        guide.handle(.focusEnded(wrote: true))
        #expect(guide.current == .putAway)
        #expect(guide.needsVoiceModel)
        guide.handle(.surface(.none))
        #expect(guide.current == .dictate)
        #expect(guide.needsVoiceModel)
        guide.handle(.dictated)
        #expect(guide.current == .shortcut)
        #expect(!guide.needsVoiceModel)
        guide.handle(.shortcutUsed)
        #expect(!guide.needsVoiceModel)
    }

    @Test func aWalkthroughWithNoDictationNeverWantsTheVoiceModel() {
        var guide = TutorialGuide(hover: true, shortcut: true)
        guide.handle(.surface(.peek))
        guide.handle(.focusBegan(new: true))
        #expect(guide.current == .write)
        #expect(!guide.needsVoiceModel)
        guide.handle(.focusEnded(wrote: true))
        #expect(!guide.needsVoiceModel)
    }
}
