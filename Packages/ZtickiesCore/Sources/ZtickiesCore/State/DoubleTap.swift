import Foundation

/// The double-tap of Control that opens Ztickies (owner, Nov 17): Control alone goes down and up twice, quickly,
/// with nothing else pressed. It fires on the second release. Time is monotonic and supplied by the caller.
///
/// The caller passes one update per modifier change: whether Control is down, whether any other modifier
/// (Shift, Option, Command, Fn) is down, and a count that grows with every ordinary key or mouse press anywhere.
/// A changed count means Control was part of a shortcut or a click (Control-C, Control-click), not a tap.
public struct DoubleTap: Sendable {
    /// Each press must be shorter than this.
    private let maximumPress: TimeInterval
    /// The second press must start this soon after the first one started.
    private let maximumGap: TimeInterval

    private enum Phase: Sendable {
        case idle
        case firstDown(start: TimeInterval, input: UInt64)
        case firstUp(start: TimeInterval, input: UInt64)
        case secondDown(input: UInt64, secondStart: TimeInterval)
        /// Another modifier was involved: nothing counts until every modifier is up.
        case blocked
    }

    private var phase = Phase.idle
    private var controlDown = false

    public init(maximumPress: TimeInterval, maximumGap: TimeInterval) {
        self.maximumPress = maximumPress
        self.maximumGap = maximumGap
    }

    public mutating func reset() {
        phase = .idle
        controlDown = false
    }

    /// Returns true when this change completes a double-tap.
    public mutating func update(control: Bool, other: Bool, at time: TimeInterval, otherInput: UInt64) -> Bool {
        let wasDown = controlDown
        controlDown = control
        if other {
            phase = .blocked
            return false
        }
        if case .blocked = phase {
            if !control { phase = .idle }
            return false
        }
        if control, !wasDown {
            if case let .firstUp(start, input) = phase, time < start + maximumGap, otherInput == input {
                phase = .secondDown(input: input, secondStart: time)
            } else {
                // A late press, or one after other input, starts the count again.
                phase = .firstDown(start: time, input: otherInput)
            }
            return false
        }
        if !control, wasDown {
            switch phase {
            case let .firstDown(start, input):
                phase = time < start + maximumPress && otherInput == input ? .firstUp(start: start, input: input) : .idle
                return false
            case let .secondDown(input, secondStart):
                phase = .idle
                return time < secondStart + maximumPress && otherInput == input
            default:
                phase = .idle
                return false
            }
        }
        return false
    }
}
