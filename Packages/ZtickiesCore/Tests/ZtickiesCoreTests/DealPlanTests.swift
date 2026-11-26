import CoreGraphics
import Testing
@testable import ZtickiesCore

// Expected values come from DESIGN.md 7.4.
private let timing = DealTiming(firstDelay: 0.08, maximumBeat: 0.040, beatBudget: 0.40,
                                maximumStartRotation: 14, collectWindow: 0.12)

@Test func beatFollowsTheDesignFormula() {
    #expect(DealPlan.beat(cardCount: 0, timing: timing) == 0)
    #expect(DealPlan.beat(cardCount: 1, timing: timing) == 0)
    #expect(DealPlan.beat(cardCount: 2, timing: timing) == 0.040)
    #expect(abs(DealPlan.beat(cardCount: 11, timing: timing) - 0.040) < 1e-12)
    #expect(abs(DealPlan.beat(cardCount: 40, timing: timing) - 0.40 / 39) < 1e-12)
}

@Test func lastCardAlwaysLeavesWithinTheBudget() {
    for count in [1, 2, 5, 11, 12, 40, 90] {
        let departures = DealPlan.departures(cardCount: count, timing: timing)
        #expect(departures.count == count)
        #expect(departures.first == 0.08)
        #expect(departures.last! <= 0.48 + 1e-9)
    }
    #expect(abs(DealPlan.departures(cardCount: 40, timing: timing).last! - 0.48) < 1e-9)
    #expect(DealPlan.departures(cardCount: 0, timing: timing).isEmpty)
}

@Test func startRotationLeansIntoTravelAndIsClamped() {
    #expect(DealPlan.startRotation(dx: 0, screenWidth: 1512, timing: timing) == 0)
    #expect(DealPlan.startRotation(dx: 756, screenWidth: 1512, timing: timing) == 14)
    #expect(DealPlan.startRotation(dx: -378, screenWidth: 1512, timing: timing) == -7)
    #expect(DealPlan.startRotation(dx: 1512, screenWidth: 1512, timing: timing) == 14)
    #expect(DealPlan.startRotation(dx: -1512, screenWidth: 1512, timing: timing) == -14)
}

@Test func collectReturnsLastDealtFirstWithinTheWindow() {
    let returns = DealPlan.collectDepartures(cardCount: 4, timing: timing)
    #expect(returns == [0.12, 0.08, 0.04, 0])
    #expect(DealPlan.collectDepartures(cardCount: 1, timing: timing) == [0])
    #expect(DealPlan.collectDepartures(cardCount: 0, timing: timing).isEmpty)
}

// Expected range comes from OWNER-DECISIONS.md (Nov 11): within ±2.5°, never under 0.4°.
@Test func paperTiltStaysInsideTheOwnersRange() {
    #expect(PaperTilt.degrees(fraction: 0, negative: false) == 0.4)
    #expect(PaperTilt.degrees(fraction: 1, negative: false) == 2.5)
    #expect(PaperTilt.degrees(fraction: 1, negative: true) == -2.5)
    #expect(PaperTilt.degrees(fraction: -1, negative: false) == 0.4)
    var signs = Set<Bool>()
    for seed in UInt64(0)..<5_000 {
        let tilt = PaperTilt.degrees(seed: seed)
        #expect(abs(tilt) >= 0.4 && abs(tilt) <= 2.5)
        signs.insert(tilt < 0)
    }
    #expect(signs.count == 2)
    #expect(PaperTilt.degrees(seed: 7) == PaperTilt.degrees(seed: 7))
    #expect(PaperTilt.degrees(seed: 7) != PaperTilt.degrees(seed: 8))
}

@Test func farFirstGivesTheFarthestCardTheFirstTurn() {
    // Distances from the shoe: card 2 is farthest, card 0 nearest; cards 1 and 3 are equally far.
    #expect(DealPlan.farFirstTurns(distances: [10, 50, 90, 50]) == [3, 1, 0, 2])
    #expect(DealPlan.farFirstTurns(distances: []) == [])
    #expect(DealPlan.farFirstTurns(distances: [7]) == [0])
}
