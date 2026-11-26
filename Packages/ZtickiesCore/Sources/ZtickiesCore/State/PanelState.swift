import Foundation

/// Window-free transitions. The host decides when a visual transition has finished.
public struct PanelState: Equatable, Sendable {
    public enum Phase: Sendable {
        case idle, gathering, dripping, peek, retracting, dealing, spread, focus, collecting
    }

    public private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { transition &+= 1 } }
    }
    /// Changes with every phase change and is never reused after a reset, so a late
    /// "animation finished" report from an earlier phase can be recognised and ignored.
    public private(set) var transition: UInt64 = 0
    public private(set) var screenID: UInt32?
    public private(set) var closeDeadline: TimeInterval?
    public var isSpreadOpen: Bool { [.dealing, .spread, .focus].contains(phase) }
    public var tracksPeekPointer: Bool { [.dripping, .peek, .retracting].contains(phase) }

    public init() {}

    public mutating func reset() {
        let next = transition &+ 1
        self = Self()
        transition = next
    }

    // The transition number is bookkeeping, not part of what the state means.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.phase == rhs.phase && lhs.screenID == rhs.screenID && lhs.closeDeadline == rhs.closeDeadline
    }

    public mutating func beginGathering(on screenID: UInt32) {
        guard !isSpreadOpen, !tracksPeekPointer else { return }
        self.screenID = screenID
        phase = .gathering
    }

    public mutating func cancelGathering() {
        if phase == .gathering { reset() }
    }

    public mutating func hoverTriggered(on screenID: UInt32) {
        guard self.screenID != screenID || !isSpreadOpen else { return }
        // The peek is falling or open on this screen: resting on the trigger again does not drop it a second
        // time. A peek on its way out may be called back, and another screen may take it over.
        guard self.screenID != screenID || ![.dripping, .peek].contains(phase) else { return }
        self.screenID = screenID
        closeDeadline = nil
        phase = .dripping
    }

    public mutating func updateKeepAlive(_ inside: Bool, at time: TimeInterval, grace: TimeInterval) {
        guard tracksPeekPointer else { return }
        if inside {
            closeDeadline = nil
            if phase == .retracting { phase = .peek }
        } else if closeDeadline == nil {
            closeDeadline = time + grace
        }
    }

    public mutating func checkDeadline(at time: TimeInterval) {
        guard let closeDeadline, time >= closeDeadline, tracksPeekPointer else { return }
        self.closeDeadline = nil
        phase = .retracting
    }

    public mutating func clickPeek() {
        guard tracksPeekPointer, let screenID else { return }
        openSpread(on: screenID)
    }

    public mutating func openSpread(on screenID: UInt32) {
        self.screenID = screenID
        closeDeadline = nil
        phase = .dealing
    }

    public mutating func toggleSpread(on screenID: UInt32) {
        if self.screenID == screenID, isSpreadOpen {
            closeDeadline = nil
            phase = .collecting
        } else {
            openSpread(on: screenID)
        }
    }

    public mutating func focusCard() {
        finishTransition()
        if phase == .spread { phase = .focus }
    }

    public mutating func escape() {
        finishTransition()
        switch phase {
        case .focus: phase = .spread
        case .spread: phase = .collecting
        case .peek: phase = .retracting
        default: reset()
        }
        closeDeadline = nil
    }

    /// Finishes the phase only if the report belongs to it. Returns whether it applied.
    @discardableResult
    public mutating func finishTransition(ifCurrent id: UInt64) -> Bool {
        guard id == transition else { return false }
        finishTransition()
        return true
    }

    public mutating func finishTransition() {
        switch phase {
        case .dripping: phase = .peek
        case .dealing: phase = .spread
        case .retracting, .collecting: reset()
        default: break
        }
    }
}
