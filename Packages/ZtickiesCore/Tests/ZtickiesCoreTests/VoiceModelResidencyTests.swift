import Testing
@testable import ZtickiesCore

@Suite struct VoiceModelResidencyTests {
    @Test func staysResidentWhileSelected() {
        #expect(VoiceModelResidency.action(selected: true, resident: false, busy: false, mayLoad: true) == .load)
        #expect(VoiceModelResidency.action(selected: true, resident: true, busy: false, mayLoad: true) == .wait)
        #expect(VoiceModelResidency.action(selected: true, resident: true, busy: false, mayLoad: false) == .wait)
    }

    @Test func waitsForTheTutorialAndForAnActiveLoadOrSession() {
        #expect(VoiceModelResidency.action(selected: true, resident: false, busy: false, mayLoad: false) == .wait)
        #expect(VoiceModelResidency.action(selected: true, resident: false, busy: true, mayLoad: true) == .wait)
        #expect(VoiceModelResidency.action(selected: false, resident: true, busy: true, mayLoad: true) == .wait)
        #expect(VoiceModelResidency.action(selected: false, resident: true, busy: false, mayLoad: true) == .unload)
        #expect(VoiceModelResidency.action(selected: false, resident: false, busy: false, mayLoad: true) == .wait)
    }

    @Test func onWakeVerifiesOnlyTheIdleSelectedModel() {
        #expect(VoiceModelResidency.action(selected: true, resident: true, busy: false, mayLoad: true,
                                           needsVerification: true) == .verify)
        #expect(VoiceModelResidency.action(selected: false, resident: true, busy: false, mayLoad: true,
                                           needsVerification: true) == .unload)
        #expect(VoiceModelResidency.action(selected: true, resident: true, busy: true, mayLoad: true,
                                           needsVerification: true) == .wait)
        #expect(VoiceModelResidency.action(selected: true, resident: false, busy: false, mayLoad: true,
                                           needsVerification: true) == .load)
    }
}
