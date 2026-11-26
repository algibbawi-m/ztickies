import Foundation

/// The Control gestures from one listener (owner, Nov 17, v2; orchestrator's ruling 9). The double-tap opens
/// the board. A tap, then a second press held, dictates a new sticky. It wraps `DoubleTap` unchanged. Time is
/// monotonic and supplied by the caller, as is a count that grows with every ordinary key, mouse-button or
/// scroll press anywhere.
///
/// The hold begins when the second press of a would-be double-tap (one clean tap, then a press that starts
/// within the double-tap gap) has lasted the hold delay, alone, with the count unchanged. A plain hold of
/// Control with no tap before it never dictates, so a Control-click or Control-drag cannot start it.
/// Releasing Control ends the hold; another modifier, key, click or scroll while listening cancels it.
/// After a hold the rule is at rest: the next tap is a first tap.
public struct ControlGesture: Sendable {
    public enum Event: Equatable, Sendable {
        case doubleTap, holdBegan, holdEnded, holdCancelled
    }

    private let maximumPress: TimeInterval
    private let maximumGap: TimeInterval
    /// Never shorter than the longest tap, so one press can never be both a tap and a hold.
    private let holdDelay: TimeInterval
    private let tapEnabled: Bool
    private let holdEnabled: Bool

    private enum Phase: Sendable {
        case idle
        /// A press with no tap before it: it may become the first tap, never a hold.
        case firstPress(start: TimeInterval, input: UInt64)
        /// The second press after a clean tap; the hold may still begin.
        case waiting(start: TimeInterval, input: UInt64)
        case listening(input: UInt64)
        /// This press can no longer begin or continue a hold. Nothing happens until Control is up.
        case spoiled
    }

    private var doubleTap: DoubleTap
    private var phase = Phase.idle
    private var controlDown = false
    /// The last clean tap: its start and the count then.
    private var lastTap: (start: TimeInterval, input: UInt64)?

    public init(maximumPress: TimeInterval, maximumGap: TimeInterval, holdDelay: TimeInterval, tap: Bool, hold: Bool) {
        self.maximumPress = maximumPress
        self.maximumGap = maximumGap
        self.holdDelay = max(holdDelay, maximumPress)
        tapEnabled = tap
        holdEnabled = hold
        doubleTap = DoubleTap(maximumPress: maximumPress, maximumGap: maximumGap)
    }

    /// When the caller should call `tick` next, or nil when no timer is needed (at rest, or while listening,
    /// when the caller polls on its own interval).
    public var nextTick: TimeInterval? {
        if case let .waiting(start, _) = phase { return start + holdDelay }
        return nil
    }

    public mutating func reset() {
        doubleTap.reset()
        phase = .idle
        controlDown = false
        lastTap = nil
    }

    /// One call per modifier change.
    public mutating func update(control: Bool, other: Bool, at time: TimeInterval, otherInput: UInt64) -> Event? {
        let wasDown = controlDown
        controlDown = control
        let tapped = doubleTap.update(control: control, other: other, at: time, otherInput: otherInput)

        if case let .listening(input) = phase {
            if other || otherInput != input {
                phase = control ? .spoiled : .idle
                return .holdCancelled
            }
            if !control {
                phase = .idle
                return .holdEnded
            }
            return nil
        }

        if other {
            lastTap = nil
            phase = control ? .spoiled : .idle
            return nil
        }
        if control, !wasDown {
            let afterTap = lastTap.map { time < $0.start + maximumGap && otherInput == $0.input } == true
            lastTap = nil
            if afterTap {
                phase = holdEnabled ? .waiting(start: time, input: otherInput) : .spoiled
            } else {
                phase = .firstPress(start: time, input: otherInput)
            }
            return nil
        }
        if !control, wasDown {
            if case let .firstPress(start, input) = phase, time < start + maximumPress, otherInput == input {
                lastTap = (start, input)
            }
            phase = .idle
            return tapEnabled && tapped ? .doubleTap : nil
        }
        return nil
    }

    /// Called at `nextTick` and then on the caller's poll while listening.
    public mutating func tick(at time: TimeInterval, otherInput: UInt64) -> Event? {
        switch phase {
        case let .waiting(start, input):
            if otherInput != input {
                phase = .spoiled
                return nil
            }
            guard time >= start + holdDelay else { return nil }
            phase = .listening(input: input)
            return .holdBegan
        case let .listening(input):
            guard otherInput != input else { return nil }
            phase = .spoiled
            return .holdCancelled
        case .idle, .firstPress, .spoiled:
            return nil
        }
    }
}
