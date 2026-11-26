import Testing
import ZtickiesCore

/// Stickies can overlap on a board with free placement. The one the person points at is drawn in front while
/// they point, so a partly covered sticky can be read and opened. Its saved layer does not change.
struct CardDepthTests {
    @Test func aCardWithNothingGoingOnRests() {
        #expect(CardDepth.of(carried: false, trading: false, pointed: false) == .resting)
    }

    @Test func thePointedCardIsInFrontOfEveryRestingCard() {
        let pointed = CardDepth.of(carried: false, trading: false, pointed: true)
        #expect(pointed == .pointed)
        #expect(pointed > .resting)
    }

    @Test func aCarriedCardAndACardReadyToTradeStayInFrontOfThePointedCard() {
        #expect(CardDepth.of(carried: true, trading: false, pointed: true) == .carried)
        #expect(CardDepth.of(carried: false, trading: true, pointed: true) == .trading)
        #expect(CardDepth.carried > .trading)
        #expect(CardDepth.trading > .pointed)
    }
}
