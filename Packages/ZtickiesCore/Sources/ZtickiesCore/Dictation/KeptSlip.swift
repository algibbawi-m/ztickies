import Foundation

/// When a saved dictation slip, kept on screen, is drawn up by itself (orchestrator's ruling 10, v2 dictation
/// plan): `keep` seconds after the save, and never sooner than `grace` seconds after the pointer was last over
/// the slip or the drop. A pointer resting on it holds it for as long as it rests. Time is monotonic and
/// supplied by the caller.
public struct KeptSlip: Sendable, Equatable {
    public let saved: TimeInterval
    public let keep: TimeInterval
    public let grace: TimeInterval
    /// The last time the pointer was seen over the slip or the drop, or the moment it left them.
    public private(set) var lastPointerOver: TimeInterval?
    /// The pointer is over the slip or the drop now.
    public private(set) var pointerOver = false

    /// "Back to work" (design 4.3): once `quiet` seconds have passed since the save, the first change in the count
    /// of other input sends it up `backToWork` seconds later. Nil turns the rule off, as for today's kept slip.
    public let quiet: TimeInterval
    public let backToWork: TimeInterval?
    /// The other-input count read first at or after `saved + quiet`.
    public private(set) var baseline: UInt64?
    /// The first read whose count differed from the baseline.
    public private(set) var work: TimeInterval?

    public init(saved: TimeInterval, keep: TimeInterval, grace: TimeInterval) {
        self.init(saved: saved, keep: keep, grace: grace, quiet: 0, backToWork: nil)
    }

    public init(saved: TimeInterval, keep: TimeInterval, grace: TimeInterval, quiet: TimeInterval,
                backToWork: TimeInterval?) {
        self.saved = saved
        self.keep = keep
        self.grace = grace
        self.quiet = quiet
        self.backToWork = backToWork
    }

    /// The rule itself: `max(saved + keep, lastPointerOver + grace)`.
    public static func goesUp(saved: TimeInterval, keep: TimeInterval, lastPointerOver: TimeInterval?,
                              grace: TimeInterval) -> TimeInterval {
        max(saved + keep, (lastPointerOver ?? -.infinity) + grace)
    }

    /// Where the pointer is, read at `time`.
    public mutating func pointer(over: Bool, at time: TimeInterval) {
        // While over, and at the moment it leaves, the pointer was last over it now.
        if over || pointerOver { lastPointerOver = time }
        pointerOver = over
    }

    /// The count of keys, clicks and scrolls elsewhere, read at `time`. Reads inside the quiet time are ignored, so
    /// the person can finish what they were doing when they let go; the first read after it is the baseline, and
    /// only the first change from it counts.
    public mutating func otherInput(count: UInt64, at time: TimeInterval) {
        guard backToWork != nil, work == nil, time >= saved + quiet else { return }
        guard let baseline else { baseline = count; return }
        if count != baseline { work = time }
    }

    /// When it goes up, or nil while the pointer rests on it: `max(min(saved + keep, work + backToWork),
    /// lastPointerOver + grace)`. With no work seen, or the rule off, the keep alone stands on the first side.
    public var goesUp: TimeInterval? {
        if pointerOver { return nil }
        var due = saved + keep
        if let work, let backToWork { due = min(due, work + backToWork) }
        return max(due, (lastPointerOver ?? -.infinity) + grace)
    }

    public func isDue(at time: TimeInterval) -> Bool {
        // Within a nanosecond counts as reached, as in `DictationFlow.tick`.
        goesUp.map { time + 1e-9 >= $0 } ?? false
    }
}
