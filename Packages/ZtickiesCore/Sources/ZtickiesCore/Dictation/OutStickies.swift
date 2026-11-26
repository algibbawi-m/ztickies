import Foundation

/// Every sticky that is out over the other apps, and the rules that move it between states (design 5.3).
/// Each event returns the actions the app carries out, in order. Time is monotonic and supplied by the caller.
public struct OutStickies: Sendable, Equatable {
    public typealias ID = Int

    public enum Phase: Sendable, Equatable {
        /// A hold is on and its words fill the paper. Not yet out.
        case dictating
        /// Saved and not touched: its clock sends it up.
        case fresh
        /// Touched: no clock. It stays until someone puts it away.
        case staying
        /// Being dragged; `ready` once it is in the away zone.
        case carried(ready: Bool)
        case goingUp
        /// Marked Done, with Undo where the sticky was.
        case done
    }

    /// What the bead of a screen shows while a sticky is carried (design 5.1, 5.5).
    public enum BeadSign: Sendable, Equatable { case rest, swollen, open }

    /// Fresh dictation can be seen anywhere. Once kept, the panel belongs to one Space, even while leaving.
    public enum SpaceScope: Sendable, Equatable { case allSpaces, oneSpace }

    public struct Sticky: Sendable, Equatable {
        public let id: ID
        public internal(set) var note: UUID?
        /// The screen it belongs to: where it was born, then the pointer's screen while it is carried.
        public internal(set) var screen: UInt32
        public internal(set) var phase: Phase
        /// The fresh clock (today's kept-slip rule with "back to work"); nil unless fresh.
        public internal(set) var clock: KeptSlip?
        /// It was put down in the away zone: the bead stays open until the flight lands.
        public internal(set) var beadOpen: Bool
        public internal(set) var spaceScope: SpaceScope
    }

    public enum Action: Sendable, Equatable {
        /// The flight to the bead (Reduce Motion: a fade), and the bead answers.
        case goUp(ID)
        /// Nothing was saved: the drop and the paper go in 0.12 s.
        case cancel(ID)
        /// Gone at once, no motion.
        case remove(ID)
        case markDone(UUID)
        case toFront(ID)
        case moveHere(ID)
        case bead(UInt32, BeadSign)
    }

    public let keep: TimeInterval
    public let grace: TimeInterval
    public let quiet: TimeInterval
    public let backToWork: TimeInterval
    /// Back to front.
    public private(set) var stickies: [Sticky] = []
    private var lastID: ID = 0

    public init(keep: TimeInterval, grace: TimeInterval, quiet: TimeInterval, backToWork: TimeInterval) {
        self.keep = keep
        self.grace = grace
        self.quiet = quiet
        self.backToWork = backToWork
    }

    /// Some sticky is fresh, staying or carried: "Put Away Stickies" shows in the menu (planner's call 27).
    public var anyOut: Bool { stickies.contains { Self.isOut($0.phase) } }
    public var hasFresh: Bool { stickies.contains { $0.phase == .fresh } }
    public var notesOut: Set<UUID> { Set(stickies.filter { Self.isOut($0.phase) }.compactMap(\.note)) }
    /// The earliest time a fresh sticky goes up, or nil (no fresh sticky, or the pointer holds every one).
    public var nextTick: TimeInterval? { stickies.compactMap { $0.phase == .fresh ? $0.clock?.goesUp : nil }.min() }

    // MARK: Events

    /// A hold starts with the stickies closed: a new sticky. A fresh one already out goes up at once; a staying
    /// one stays (design 4.3, "A new dictation starts somewhere else").
    public mutating func arrive(on screen: UInt32) -> (id: ID, actions: [Action]) {
        let actions = sendUp { $0.phase == .fresh }
        lastID += 1
        stickies.append(Sticky(id: lastID, note: nil, screen: screen, phase: .dictating, clock: nil,
                               beadOpen: false, spaceScope: .allSpaces))
        return (lastID, actions)
    }

    /// The board can bring out the note or move its existing window, independently of any dictation clock.
    public mutating func bringOut(note: UUID, on screen: UInt32) -> (id: ID, actions: [Action]) {
        var actions: [Action] = []
        if let i = stickies.firstIndex(where: { $0.note == note }) {
            let id = stickies[i].id
            if Self.isOut(stickies[i].phase) {
                actions = restBead(i)
                stickies[i].screen = screen
                keepOut(i)
                bringToFront(i)
                return (id, actions + [.moveHere(id)])
            }
            actions = stickies[i].phase == .goingUp ? landed(id) : toastEnded(id)
        }
        lastID += 1
        stickies.append(Sticky(id: lastID, note: note, screen: screen, phase: .staying, clock: nil,
                               beadOpen: false, spaceScope: .oneSpace))
        return (lastID, actions)
    }

    /// The hold landed on saved paper. It stays even if no words are heard.
    public mutating func beginAddition(_ id: ID) -> [Action] {
        guard let i = index(id), stickies[i].phase == .fresh || stickies[i].phase == .staying else { return [] }
        let actions = sendUp { $0.id != id && $0.phase == .fresh }
        return actions + press(id)
    }

    /// The dictation was saved as `note`. A sticky that is no longer there (its screen went mid-session) makes none.
    public mutating func saved(_ id: ID, note: UUID, at time: TimeInterval) -> [Action] {
        guard let i = index(id), stickies[i].phase == .dictating else { return [] }
        stickies[i].note = note
        stickies[i].phase = .fresh
        stickies[i].clock = KeptSlip(saved: time, keep: keep, grace: grace, quiet: quiet, backToWork: backToWork)
        return []
    }

    public mutating func nothingSaved(_ id: ID) -> [Action] {
        guard let i = index(id), stickies[i].phase == .dictating else { return [] }
        stickies.remove(at: i)
        return [.cancel(id)]
    }

    /// A press on the paper (a click, or the start of a drag, or a right-click): it is kept, and comes to the front.
    public mutating func press(_ id: ID) -> [Action] {
        guard let i = index(id) else { return [] }
        switch stickies[i].phase {
        case .fresh, .staying:
            keepOut(i)
            bringToFront(i)
            return [.toFront(id)]
        default:
            return []
        }
    }

    /// A click on the drop sends a fresh sticky up; a staying one has no drop.
    public mutating func clickDrop(_ id: ID) -> [Action] {
        guard let i = index(id), stickies[i].phase == .fresh else { return [] }
        return goUp(i)
    }

    /// The pointer moved while the sticky is carried, now on `screen`. The bead of that screen swells, and opens
    /// in the away zone; a bead left behind on another screen goes back to rest.
    public mutating func carry(_ id: ID, on screen: UInt32, inAwayZone: Bool) -> [Action] {
        guard let i = index(id) else { return [] }
        let before: BeadSign?
        switch stickies[i].phase {
        case .fresh, .staying: before = nil
        case .carried(let ready): before = ready ? .open : .swollen
        default: return []
        }
        let old = stickies[i].screen
        let sign: BeadSign = inAwayZone ? .open : .swollen
        stickies[i].phase = .carried(ready: inAwayZone)
        stickies[i].clock = nil
        stickies[i].spaceScope = .oneSpace
        stickies[i].screen = screen
        if old != screen {
            return (before == nil ? [] : [.bead(old, .rest)]) + [.bead(screen, sign)]
        }
        return before == sign ? [] : [.bead(screen, sign)]
    }

    /// The button is let go after a carry: in the away zone it goes up and the bead stays open until it lands;
    /// elsewhere it stays where it is put.
    public mutating func putDown(_ id: ID) -> [Action] {
        guard let i = index(id), case .carried(let ready) = stickies[i].phase else { return [] }
        if ready {
            stickies[i].beadOpen = true
            return goUp(i)
        }
        keepOut(i)
        return [.bead(stickies[i].screen, .rest)]
    }

    /// "Put away" from the foot, the right-click menu or VoiceOver.
    public mutating func putAway(_ id: ID) -> [Action] {
        guard let i = index(id), Self.isOut(stickies[i].phase) else { return [] }
        return goUp(i)
    }

    /// "Put Away Stickies" in the menu bar menu: every fresh, staying and carried sticky, back to front.
    public mutating func putAwayAll() -> [Action] { sendUp { Self.isOut($0.phase) } }

    /// Mark Done from the foot, context menu or VoiceOver.
    public mutating func markDone(_ id: ID) -> [Action] {
        guard let i = index(id), Self.isOut(stickies[i].phase), let note = stickies[i].note else { return [] }
        var actions = restBead(i)
        stickies[i].phase = .done
        stickies[i].clock = nil
        actions.append(.markDone(note))
        return actions
    }

    /// If marking Done failed, keep the floating sticky available in the same place.
    public mutating func markDoneFailed(_ id: ID) -> [Action] {
        guard let i = index(id), stickies[i].phase == .done else { return [] }
        keepOut(i)
        bringToFront(i)
        return [.toFront(id)]
    }

    public mutating func toastEnded(_ id: ID) -> [Action] {
        guard let i = index(id), stickies[i].phase == .done else { return [] }
        stickies.remove(at: i)
        return [.remove(id)]
    }

    /// The board or the peek opened: a fresh sticky goes up at once; a staying one stays.
    public mutating func boardOrPeekOpened() -> [Action] { sendUp { $0.phase == .fresh } }

    /// Sleep, lock, the screens asleep: a fresh sticky goes up; a carried one is put down where it is.
    public mutating func sleptOrLocked() -> [Action] {
        var actions: [Action] = []
        for i in stickies.indices {
            switch stickies[i].phase {
            case .fresh:
                actions += goUp(i)
            case .carried:
                actions += restBead(i)
                keepOut(i)
            default:
                break
            }
        }
        return actions
    }

    /// Only the screens in `present` are left: a sticky on any other is removed at once, whatever it is doing
    /// (planner's call 23).
    public mutating func screensChanged(present: Set<UInt32>) -> [Action] {
        let gone = stickies.filter { !present.contains($0.screen) }.map(\.id)
        stickies.removeAll { !present.contains($0.screen) }
        return gone.map { .remove($0) }
    }

    /// A note marked Done on the board leaves the screen. Our own Done toast stays until it expires.
    public mutating func noteGone(_ note: UUID) -> [Action] {
        var actions: [Action] = []
        for sticky in stickies where sticky.note == note && Self.isOut(sticky.phase) {
            if let i = index(sticky.id) { actions += restBead(i) }
            actions.append(.remove(sticky.id))
        }
        stickies.removeAll { $0.note == note && Self.isOut($0.phase) }
        return actions
    }

    /// The pointer (or the VoiceOver cursor) is on sticky `id`, or on none, at `time`.
    public mutating func pointer(on id: ID?, at time: TimeInterval) {
        for i in stickies.indices where stickies[i].phase == .fresh {
            let over = stickies[i].id == id
            stickies[i].clock?.pointer(over: over, at: time)
        }
    }

    /// The count of keys, clicks and scrolls elsewhere, read at `time`.
    public mutating func otherInput(count: UInt64, at time: TimeInterval) {
        for i in stickies.indices where stickies[i].phase == .fresh {
            stickies[i].clock?.otherInput(count: count, at: time)
        }
    }

    /// Fresh stickies whose clock is due go up.
    public mutating func tick(at time: TimeInterval) -> [Action] {
        sendUp { $0.phase == .fresh && ($0.clock?.isDue(at: time) ?? false) }
    }

    /// The flight up ended: the bead, if it was left open, goes back to rest, and the sticky is gone.
    public mutating func landed(_ id: ID) -> [Action] {
        guard let i = index(id), stickies[i].phase == .goingUp else { return [] }
        let sticky = stickies.remove(at: i)
        return (sticky.beadOpen ? [.bead(sticky.screen, .rest)] : []) + [.remove(id)]
    }

    // MARK: Helpers

    private static func isOut(_ phase: Phase) -> Bool {
        switch phase {
        case .fresh, .staying, .carried: true
        default: false
        }
    }

    private func index(_ id: ID) -> Int? { stickies.firstIndex { $0.id == id } }

    private mutating func keepOut(_ i: Int) {
        stickies[i].phase = .staying
        stickies[i].clock = nil
        stickies[i].spaceScope = .oneSpace
    }

    private mutating func bringToFront(_ i: Int) {
        let sticky = stickies.remove(at: i)
        stickies.append(sticky)
    }

    /// A carried sticky's bead goes back to rest before the sticky leaves the carry.
    private func restBead(_ i: Int) -> [Action] {
        guard case .carried = stickies[i].phase else { return [] }
        return [.bead(stickies[i].screen, .rest)]
    }

    private mutating func goUp(_ i: Int) -> [Action] {
        // A carry put down in the away zone keeps its bead open until it lands; any other carry rests it first.
        var actions = stickies[i].beadOpen ? [] : restBead(i)
        stickies[i].phase = .goingUp
        stickies[i].clock = nil
        actions.append(.goUp(stickies[i].id))
        return actions
    }

    private mutating func sendUp(where match: (Sticky) -> Bool) -> [Action] {
        var actions: [Action] = []
        for i in stickies.indices where match(stickies[i]) { actions += goUp(i) }
        return actions
    }
}
