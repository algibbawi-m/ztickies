import Foundation

// Only the hover gate, not M2's panel state machine. Time is monotonic and supplied by the caller.
public struct HoverDwell: Sendable {
    /// How long the pointer must rest. A setting: a change applies to the rest that is running, too.
    public var delay: TimeInterval
    private let maximumSpeed: Double
    private var screenID: UInt32?
    private var startedAt: TimeInterval?
    private var didFire = false

    public var isTracking: Bool { screenID != nil }
    public var deadline: TimeInterval? {
        guard let startedAt, !didFire else { return nil }
        return startedAt + delay
    }

    public init(delay: TimeInterval, maximumSpeed: Double) {
        self.delay = delay
        self.maximumSpeed = maximumSpeed
    }

    public mutating func reset() {
        screenID = nil
        startedAt = nil
        didFire = false
    }

    public mutating func update(zone: HotZone?, at time: TimeInterval, speed: Double = 0,
                                buttonsDown: Bool = false, isSuppressed: Bool = false) -> UInt32? {
        guard let zone, !buttonsDown, !isSuppressed,
              !zone.requiresSlowPointer || speed < maximumSpeed else {
            reset()
            return nil
        }
        if screenID != zone.screenID {
            screenID = zone.screenID
            startedAt = time
            didFire = false
        }
        guard !didFire, let deadline, time >= deadline else { return nil }
        didFire = true
        return zone.screenID
    }
}
