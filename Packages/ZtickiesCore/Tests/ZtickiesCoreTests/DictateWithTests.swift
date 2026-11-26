import Testing
@testable import ZtickiesCore

/// "Dictate with" offers the Control gesture or a recorded key shortcut. A shortcut
/// choice with no keys recorded goes back to holding Control when Settings closes.
@Suite struct DictateWithTests {
    @Test func theStoredValuesAreStable() {
        #expect(DictateWith.hold.rawValue == "hold")
        #expect(DictateWith.keys.rawValue == "keys")
        #expect(DictateWith(rawValue: "hold")?.modifier == .control)
        #expect(DictateWith(rawValue: "keys") == .keys)
    }

    @Test func theOldOptionPreferenceReturnsToControl() {
        #expect(DictateWith(rawValue: "option") == nil)
        #expect(DictateWith.allCases == [.hold, .keys])
        #expect((DictateWith(rawValue: "option") ?? .hold).modifier == .control)
    }

    @Test func aShortcutWithNoKeysGoesBackToHoldingControl() {
        #expect(DictateWith.keys.settled(recorded: false) == .hold)
        #expect(DictateWith.keys.settled(recorded: true) == .keys)
        #expect(DictateWith.hold.settled(recorded: false) == .hold)
    }
}
