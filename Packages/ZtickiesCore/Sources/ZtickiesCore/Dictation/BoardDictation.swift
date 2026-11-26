import Foundation

/// One dictation on the open board, from the hold to the end of its display (design
/// `docs/plans/2026-11-18-open-board-pointer.md` 2 to 4; plan R24). `DictationFlow` decides the words; this decides
/// what the board shows after them, and when. The app tells it what happened and carries out the effects it
/// returns, in order. Time is monotonic and supplied by the caller; every duration is passed in from `Motion`.
public struct BoardDictation: Sendable, Equatable {
    /// Where the words go, decided once at the hold (`BoardTarget.decide`).
    public enum Kind: Sendable, Equatable {
        /// Onto the end of the card under the pointer.
        case card
        /// A new sticky that takes the place under the pointer.
        case glass
        /// A new sticky at the front, dealt from the toolbar.
        case toolbar
        /// Into the open Focus editor, at the caret.
        case caret
    }

    /// The toast shown at the save: "Added to sticky · Undo" or "New sticky · Undo".
    public enum Toast: Sendable, Equatable { case added, created }

    public enum Phase: Sendable, Equatable {
        /// The hold is on, or its tail: words are still coming.
        case listening
        /// The words were saved at this time; the display runs.
        case saved(at: TimeInterval)
        /// The save failed at this time: the words stay for the keep time, then leave.
        case failed(at: TimeInterval)
        /// Nothing heard, or a cancel, at this time: nothing was saved.
        case cancelled(at: TimeInterval)
        case done
    }

    public enum Effect: Sendable, Equatable {
        /// The bars become a tick and every word goes dark.
        case tick
        /// The drop shrinks away; on the glass the hanging paper goes with it when nothing was saved.
        case dropAway
        /// The card's text cross-fades back to the top of its note.
        case backToTop
        /// The paper grows into a card and slides into its place; the cards after it make room.
        case slide
        case showToast(Toast)
        /// The words added during the hold fade out.
        case fadeWords
        /// The toolbar's unsaved card flies back into the toolbar, and the others close up.
        case flyBack
        /// The save failed: the words stay where they are, with no tick and no toast.
        case keepThenLeave
        /// The session's picture is gone: the board is as before, and input goes on as normal.
        case end
    }

    /// The durations, from `Motion`.
    public struct Times: Sendable, Equatable {
        /// After the save, on a card, in the toolbar and at the caret, before the drop leaves.
        public var hold: TimeInterval
        /// On the glass, how long the tick shows before the slide.
        public var tickHold: TimeInterval
        /// The drop shrinks away.
        public var dropAway: TimeInterval
        /// The card's text goes back to the top of its note.
        public var backToTop: TimeInterval
        /// The added words fade on a cancel.
        public var cancelFade: TimeInterval
        /// The toolbar's card flies back.
        public var flyBack: TimeInterval
        /// After a failed save, the words stay this long.
        public var keep: TimeInterval

        public init(hold: TimeInterval, tickHold: TimeInterval, dropAway: TimeInterval, backToTop: TimeInterval,
                    cancelFade: TimeInterval, flyBack: TimeInterval, keep: TimeInterval) {
            self.hold = hold
            self.tickHold = tickHold
            self.dropAway = dropAway
            self.backToTop = backToTop
            self.cancelFade = cancelFade
            self.flyBack = flyBack
            self.keep = keep
        }
    }

    /// Effects due at a time.
    private struct Step: Sendable, Equatable {
        let at: TimeInterval
        let effects: [Effect]
    }

    public let kind: Kind
    public let times: Times
    public private(set) var phase = Phase.listening
    /// Still to come, in time order. The last step always holds `end`.
    private var pending: [Step] = []

    public init(kind: Kind, times: Times) {
        self.kind = kind
        self.times = times
    }

    /// When the caller should call `tick` next, or nil.
    public var nextTick: TimeInterval? { pending.first?.at }

    // MARK: Events

    /// The words were saved. The tick and the toast come at once.
    public mutating func saved(at time: TimeInterval) -> [Effect] {
        guard phase == .listening else { return [] }
        phase = .saved(at: time)
        switch kind {
        case .card:
            schedule(at: time + times.hold, [.dropAway, .backToTop],
                     endAfter: max(times.dropAway, times.backToTop))
            return [.tick, .showToast(.added)]
        case .caret:
            schedule(at: time + times.hold, [.dropAway], endAfter: times.dropAway)
            return [.tick, .showToast(.added)]
        case .glass:
            // The tick shows where the person is looking, then the paper becomes the card.
            schedule(at: time + times.tickHold, [.slide, .dropAway], endAfter: times.dropAway)
            return [.tick, .showToast(.created)]
        case .toolbar:
            schedule(at: time + times.hold, [.dropAway], endAfter: times.dropAway)
            return [.tick, .showToast(.created)]
        }
    }

    /// The save failed (a board that is not editable, a write that failed): the words stay for the keep time,
    /// then leave as a release with no words does (plan R23).
    public mutating func failed(at time: TimeInterval) -> [Effect] {
        guard phase == .listening else { return [] }
        phase = .failed(at: time)
        let (effects, length) = leave()
        schedule(at: time + times.keep, effects, endAfter: length)
        return [.keepThenLeave]
    }

    /// Released with no words: nothing is saved, no toast.
    public mutating func nothingHeard(at time: TimeInterval) -> [Effect] {
        guard phase == .listening else { return [] }
        phase = .cancelled(at: time)
        let (effects, length) = leave()
        schedule(at: time, [], endAfter: length)
        return effects
    }

    /// Any other key, a click or a scroll while listening: nothing is saved, no toast.
    public mutating func cancel(at time: TimeInterval) -> [Effect] {
        guard phase == .listening else { return [] }
        phase = .cancelled(at: time)
        switch kind {
        case .card, .caret:
            schedule(at: time, [], endAfter: max(times.cancelFade, times.dropAway))
            return [.fadeWords, .dropAway]
        case .glass, .toolbar:
            let (effects, length) = leave()
            schedule(at: time, [], endAfter: length)
            return effects
        }
    }

    /// A click or key during the display: every effect still to come, at once, then the end. The input then goes
    /// on as normal (no motion blocks input). During listening a click or key is the flow's cancel, not this.
    public mutating func input() -> [Effect] {
        switch phase {
        case .saved, .failed, .cancelled:
            let effects = pending.flatMap(\.effects)
            finish()
            return effects
        case .listening, .done:
            return []
        }
    }

    /// The board is closing. The display is skipped and no toast shows. Call it before the flow saves the words
    /// (plan R15), so the save that follows gives nothing.
    public mutating func boardClosing() -> [Effect] {
        guard phase != .done else { return [] }
        finish()
        return [.end]
    }

    /// The effects that are due at `time`.
    public mutating func tick(at time: TimeInterval) -> [Effect] {
        // Within a nanosecond counts as reached, as in `DictationFlow.tick`, so sums such as 1.2 + 0.20 meet theirs.
        var effects: [Effect] = []
        while let step = pending.first, time + 1e-9 >= step.at {
            pending.removeFirst()
            effects += step.effects
        }
        if effects.contains(.end) { finish() }
        return effects
    }

    // MARK: Helpers

    /// How the picture leaves when nothing was saved: the effects and how long the longest of them takes. Only
    /// the drop goes (design 2 and 3); in the toolbar case the unsaved card flies back too (design 4).
    private func leave() -> ([Effect], TimeInterval) {
        switch kind {
        case .toolbar: ([.dropAway, .flyBack], max(times.dropAway, times.flyBack))
        case .card, .glass, .caret: ([.dropAway], times.dropAway)
        }
    }

    /// `effects` at `time` (none when empty), then the end once the longest of them is over.
    private mutating func schedule(at time: TimeInterval, _ effects: [Effect], endAfter length: TimeInterval) {
        pending = effects.isEmpty ? [] : [Step(at: time, effects: effects)]
        pending.append(Step(at: time + length, effects: [.end]))
    }

    private mutating func finish() {
        phase = .done
        pending = []
    }
}
