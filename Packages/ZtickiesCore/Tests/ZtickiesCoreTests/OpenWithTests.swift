import Testing
@testable import ZtickiesCore

/// The owner's rule (Nov 17): Settings has one row, "Open Ztickies with". It shows what opens Ztickies and is
/// where that is changed. Only the chosen way opens Ztickies.
@Suite struct OpenWithTests {
    @Test func theDoubleTapIsTheChoiceUntilAnotherIsMade() {
        #expect(OpenWith(doubleTap: true) == .doubleTap)
        #expect(OpenWith(doubleTap: false) == .keys)
        #expect(OpenWith.doubleTap.storedAsDoubleTap)
        #expect(!OpenWith.keys.storedAsDoubleTap)
    }

    @Test func withTheDoubleTapChosenTheKeyShortcutDoesNotOpen() {
        #expect(OpenWith.doubleTap.opens(by: .doubleTap))
        #expect(!OpenWith.doubleTap.opens(by: .keys))
    }

    @Test func withTheKeyShortcutChosenTheDoubleTapDoesNotOpen() {
        #expect(OpenWith.keys.opens(by: .keys))
        #expect(!OpenWith.keys.opens(by: .doubleTap))
    }

    @Test func everyChoiceOpensByExactlyOneWay() {
        for choice in OpenWith.allCases {
            #expect(OpenWith.allCases.filter { choice.opens(by: $0) }.count == 1)
        }
    }

    // The owner found (Nov 17): with "Key shortcut" chosen and the field cleared, Settings closed with no way
    // to open Ztickies from the keyboard. Rule: when Settings closes like that, the choice goes back to the
    // double-tap.

    @Test func theKeyShortcutWithNoKeysRecordedGoesBackToTheDoubleTap() {
        #expect(OpenWith.keys.settled(recorded: false) == .doubleTap)
    }

    @Test func theKeyShortcutWithKeysRecordedStays() {
        #expect(OpenWith.keys.settled(recorded: true) == .keys)
    }

    @Test func theDoubleTapStaysWhateverIsRecorded() {
        #expect(OpenWith.doubleTap.settled(recorded: false) == .doubleTap)
        #expect(OpenWith.doubleTap.settled(recorded: true) == .doubleTap)
    }

    @Test func afterSettlingOneWayAlwaysOpens() {
        for choice in OpenWith.allCases {
            for recorded in [true, false] {
                let settled = choice.settled(recorded: recorded)
                // The settled choice is the double-tap, or the keys with keys to press.
                #expect(settled == .doubleTap || recorded)
            }
        }
    }
}
