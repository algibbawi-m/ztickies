import Testing
@testable import ZtickiesCore

/// The owner's rule (Nov 17): the tutorial's last page shows "Open Ztickies when you log in" already on.
/// The login item is registered only when the person finishes that page with the switch on. Skipping
/// leaves it off. A replay shows the Mac's own state and changes nothing unless the switch is flipped.
@Suite struct LoginOfferTests {
    // MARK: First launch

    @Test func firstLaunchShowsTheSwitchOnBeforeAnythingIsRegistered() {
        let offer = LoginOffer(replay: false, registered: false)
        #expect(offer.on)
    }

    @Test func finishingTheFirstLaunchWithTheSwitchOnRegisters() {
        let offer = LoginOffer(replay: false, registered: false)
        #expect(offer.change(finished: true, registered: false) == true)
    }

    @Test func finishingTheFirstLaunchWithTheSwitchOffRegistersNothing() {
        var offer = LoginOffer(replay: false, registered: false)
        offer.set(false)
        #expect(offer.change(finished: true, registered: false) == nil)
    }

    @Test func skippingRegistersNothingThoughTheSwitchIsOn() {
        let offer = LoginOffer(replay: false, registered: false)
        #expect(offer.on)
        #expect(offer.change(finished: false, registered: false) == nil)
    }

    @Test func aFirstLaunchOnAMacThatAlreadyHoldsTheLoginItemAsksForNothing() {
        let offer = LoginOffer(replay: false, registered: true)
        #expect(offer.on)
        #expect(offer.change(finished: true, registered: true) == nil)
    }

    @Test func switchedOffOnAMacThatAlreadyHoldsTheLoginItemRemovesIt() {
        var offer = LoginOffer(replay: false, registered: true)
        offer.set(false)
        #expect(offer.change(finished: true, registered: true) == false)
    }

    // MARK: Replay

    @Test func aReplayShowsWhatTheMacHolds() {
        #expect(LoginOffer(replay: true, registered: true).on)
        #expect(!LoginOffer(replay: true, registered: false).on)
    }

    @Test func aReplayThatIsNotToggledChangesNothing() {
        for registered in [true, false] {
            let offer = LoginOffer(replay: true, registered: registered)
            #expect(offer.change(finished: true, registered: registered) == nil)
            #expect(offer.change(finished: false, registered: registered) == nil)
        }
    }

    @Test func aReplayToggledOnRegistersAndToggledOffRemoves() {
        var off = LoginOffer(replay: true, registered: false)
        off.set(true)
        #expect(off.change(finished: true, registered: false) == true)
        var on = LoginOffer(replay: true, registered: true)
        on.set(false)
        #expect(on.change(finished: true, registered: true) == false)
    }

    @Test func toggledAndToggledBackChangesNothing() {
        var offer = LoginOffer(replay: true, registered: false)
        offer.set(true)
        offer.set(false)
        #expect(offer.change(finished: true, registered: false) == nil)
    }

    // MARK: In step with Settings

    @Test func theSwitchFollowsAChangeMadeInSettings() {
        var offer = LoginOffer(replay: true, registered: false)
        offer.follow(registered: true)
        #expect(offer.on)
        #expect(offer.change(finished: true, registered: true) == nil)
        offer.follow(registered: false)
        #expect(!offer.on)
        #expect(offer.change(finished: true, registered: false) == nil)
    }

    @Test func anotherSettingChangingDoesNotTakeTheFirstLaunchOfferAway() {
        // Settings reports every change, also of the theme. The Mac's login item did not change, so the
        // switch still shows on, and finishing still registers.
        var offer = LoginOffer(replay: false, registered: false)
        offer.follow(registered: false)
        #expect(offer.on)
        #expect(offer.change(finished: true, registered: false) == true)
    }

    @Test func turnedOnAndOffAgainInSettingsDuringAFirstLaunchLeavesItOff() {
        // The person made the choice in Settings: that is what the card then shows.
        var offer = LoginOffer(replay: false, registered: false)
        offer.follow(registered: true)
        offer.follow(registered: false)
        #expect(!offer.on)
        #expect(offer.change(finished: true, registered: false) == nil)
    }
}
