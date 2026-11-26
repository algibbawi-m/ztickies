import CoreGraphics
import Foundation

/// The deal's beat and lean (DESIGN.md 7.4). The app passes the numbers in from Motion.
public struct DealTiming: Sendable {
    public var firstDelay, maximumBeat, beatBudget, collectWindow: TimeInterval
    public var maximumStartRotation: Double

    public init(firstDelay: TimeInterval, maximumBeat: TimeInterval, beatBudget: TimeInterval,
                maximumStartRotation: Double, collectWindow: TimeInterval) {
        self.firstDelay = firstDelay
        self.maximumBeat = maximumBeat
        self.beatBudget = beatBudget
        self.maximumStartRotation = maximumStartRotation
        self.collectWindow = collectWindow
    }
}

public enum DealPlan {
    /// `min(maximumBeat, beatBudget / (n − 1))`, so the last card always leaves within the budget.
    public static func beat(cardCount: Int, timing: DealTiming) -> TimeInterval {
        guard cardCount > 1 else { return 0 }
        return min(timing.maximumBeat, timing.beatBudget / Double(cardCount - 1))
    }

    /// When each card leaves the shoe, in deal order.
    public static func departures(cardCount: Int, timing: DealTiming) -> [TimeInterval] {
        let beat = beat(cardCount: cardCount, timing: timing)
        return (0..<max(0, cardCount)).map { timing.firstDelay + Double($0) * beat }
    }

    /// The turn in which each card leaves, when the farthest card leaves first (owner's idea, Nov 12):
    /// `result[i]` is card i's turn. Cards the same distance away leave in their own order.
    public static func farFirstTurns(distances: [CGFloat]) -> [Int] {
        let order = distances.indices.sorted { distances[$0] != distances[$1] ? distances[$0] > distances[$1] : $0 < $1 }
        var turns = Array(repeating: 0, count: distances.count)
        for (turn, card) in order.enumerated() { turns[card] = turn }
        return turns
    }

    /// Degrees. A card leans into its direction of travel: `clamp(dx / (W/2) × max, ±max)`.
    public static func startRotation(dx: CGFloat, screenWidth: CGFloat, timing: DealTiming) -> Double {
        guard screenWidth > 0 else { return 0 }
        let raw = Double(dx / (screenWidth / 2)) * timing.maximumStartRotation
        return min(timing.maximumStartRotation, max(-timing.maximumStartRotation, raw))
    }

    /// When each card (in deal order) starts back to the shoe: last dealt leaves first.
    public static func collectDepartures(cardCount: Int, timing: DealTiming) -> [TimeInterval] {
        guard cardCount > 1 else { return cardCount == 1 ? [0] : [] }
        let step = timing.collectWindow / Double(cardCount - 1)
        return (0..<cardCount).map { Double(cardCount - 1 - $0) * step }
    }
}
