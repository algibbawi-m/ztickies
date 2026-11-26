import Foundation

/// One dictation session's decisions (v2 dictation plan). The app tells it what happened and carries out the
/// actions it returns, in order. Time is monotonic and supplied by the caller.
///
/// The microphone prompt never comes at the start of a hold: someone holding Control before a click would be
/// asked for a feature they never used. It comes at the release of a clean hold (a Control-click cancels the
/// hold first), or at once from the menu. The first answer records nothing. Ztickies never fetches a speech
/// model from here (orchestrator's ruling 4): a missing model shows a chip. The built-in model (Parakeet) needs
/// one long first load per install or macOS update; until then a dictation records nothing and says it is
/// getting ready, and an engine that has still not started when the words are due says the same.
public struct DictationFlow: Sendable {
    public enum Mode: Equatable, Sendable {
        /// Holding Control.
        case hold
        /// Holding Option to dictate at the current text cursor.
        case optionHold
        /// Holding the recorded key shortcut.
        case keys
        /// "Dictate New Sticky" in the menu; it ends with "Stop and Save Sticky".
        case menu
    }

    public enum Microphone: Equatable, Sendable { case granted, notAsked, denied }
    public enum Model: Equatable, Sendable {
        case ready, unavailable
        /// The built-in model has not had its one long first load yet.
        case warming
    }
    public enum Chip: Equatable, Sendable {
        case ready, microphoneNotAsked, microphoneOff, modelUnavailable, modelWarming, stopped
        case fieldChanged
    }

    public enum Action: Equatable, Sendable {
        case openMicrophone, stopMicrophone
        case startEngine, finishEngine, cancelEngine
        case showListening
        case hideListening(saved: Bool)
        case askMicrophone
        case chip(Chip)
        case showHeldChip(Chip), hideHeldChip
        /// The last seconds before the limit: the listening view shows them.
        case countdown
        case save(String)
        case discard
    }

    private enum Phase: Sendable {
        case idle
        /// A hold that cannot dictate yet. The chip stays until the hold ends.
        case held(Chip)
        /// Waiting for the answer to the microphone prompt.
        case asking
        case listening(mode: Mode, start: TimeInterval, warned: Bool)
        /// Released: the microphone stays open a moment so the last word is not cut.
        case tail(until: TimeInterval)
        /// The microphone is closed; waiting for the engine's last words.
        case finishing(until: TimeInterval)
    }

    private let limit: TimeInterval
    /// How long before the limit the countdown starts.
    public let warning: TimeInterval
    private let tail: TimeInterval
    private let confirmWait: TimeInterval
    private var phase = Phase.idle
    public private(set) var text = DictationText()
    /// The engine said it started, or sent words or its end, this session. An engine still not started when
    /// the confirm wait ends is a model loading for far longer than usual: nothing was heard.
    private var engineHasStarted = false

    public init(limit: TimeInterval, warning: TimeInterval, tail: TimeInterval, confirmWait: TimeInterval) {
        self.limit = limit
        self.warning = warning
        self.tail = tail
        self.confirmWait = confirmWait
    }

    /// True from the start of listening until the sticky is saved or discarded.
    public var isRunning: Bool {
        switch phase {
        case .listening, .tail, .finishing: true
        case .idle, .held, .asking: false
        }
    }

    /// When the caller should call `tick` next, or nil.
    public var nextTick: TimeInterval? {
        switch phase {
        case let .listening(_, start, warned): warned ? start + limit : start + limit - warning
        case let .tail(until), let .finishing(until): until
        case .idle, .held, .asking: nil
        }
    }

    public mutating func begin(mode: Mode, microphone: Microphone, model: Model, store: Bool,
                               at time: TimeInterval) -> [Action] {
        guard case .idle = phase, store else { return [] }
        let refusal: Chip?
        if model == .unavailable {
            refusal = .modelUnavailable
        } else if model == .warming {
            refusal = .modelWarming
        } else if microphone == .denied {
            refusal = .microphoneOff
        } else if microphone == .notAsked {
            refusal = .microphoneNotAsked
        } else {
            refusal = nil
        }
        if let refusal {
            if mode != .menu {
                phase = .held(refusal)
                return [.showHeldChip(refusal)]
            }
            if refusal == .microphoneNotAsked {
                phase = .asking
                return [.askMicrophone]
            }
            return [.chip(refusal)]
        }
        text = DictationText()
        engineHasStarted = false
        phase = .listening(mode: mode, start: time, warned: false)
        return [.openMicrophone, .startEngine, .showListening]
    }

    /// The held keys were let go.
    public mutating func release(at time: TimeInterval) -> [Action] {
        switch phase {
        case let .held(refusal):
            if refusal == .microphoneNotAsked {
                phase = .asking
                return [.hideHeldChip, .askMicrophone]
            }
            phase = .idle
            // The timed chip offers Settings once clicks no longer cancel the held gesture.
            if refusal == .microphoneOff { return [.hideHeldChip, .chip(.microphoneOff)] }
            return [.hideHeldChip]
        case .listening:
            phase = .tail(until: time + tail)
            return []
        default:
            return []
        }
    }

    /// "Stop and Save Sticky" in the menu.
    public mutating func stop(at time: TimeInterval) -> [Action] { release(at: time) }

    /// A click on the listening drop, or the gesture cancelled: nothing is saved.
    public mutating func cancel() -> [Action] {
        switch phase {
        case .held:
            phase = .idle
            return [.hideHeldChip]
        case .asking:
            phase = .idle
            return []
        case .listening, .tail:
            return end([.stopMicrophone, .cancelEngine], saving: nil)
        case .finishing:
            return end([.cancelEngine], saving: nil)
        case .idle:
            return []
        }
    }

    /// Other input cancels only while listening. A press on a listening sticky is also a cancel for a menu
    /// session. Other clicks must be allowed through so the person can use the menu to stop and save.
    public mutating func otherInput(includingMenu: Bool = false) -> [Action] {
        switch phase {
        case .held:
            return cancel()
        case let .listening(mode, _, _) where mode != .menu || includingMenu:
            return cancel()
        default:
            return []
        }
    }

    /// The engine is running, and has been given the audio held since the start. `wait` is its wait for the
    /// last words from that audio (nil: the confirm wait). An engine that starts after the microphone closed
    /// gets its own wait from now (orchestrator's ruling 11): the wait set when the tail ended was read from
    /// an engine that had heard nothing yet. The wait only ever grows.
    public mutating func engineStarted(at time: TimeInterval, wait: TimeInterval?) -> [Action] {
        if isRunning { engineHasStarted = true }
        if case let .finishing(until) = phase {
            phase = .finishing(until: max(until, time + (wait ?? confirmWait)))
        }
        return []
    }

    public mutating func words(_ words: String, final: Bool) -> [Action] {
        guard isRunning else { return [] }
        engineHasStarted = true
        text.receive(words, final: final)
        return []
    }

    public mutating func liveWords(confirmed: String?, provisional: String) {
        guard isRunning else { return }
        engineHasStarted = true
        text.receive(confirmed: confirmed, provisional: provisional)
    }

    /// The engine's one text for the whole session (ruling 9): it replaces the words shown. It counts only
    /// while the session runs; after the wait the shown words were already saved.
    public mutating func wholeText(_ whole: String) -> [Action] {
        guard isRunning else { return [] }
        engineHasStarted = true
        text.replaceAll(with: whole)
        return []
    }

    /// How long the built-in engine's last pass over the whole session may take before the shown words are
    /// saved instead (orchestrator's ruling 9): 0.6 s, and 0.012 s more for each second of audio. 30 s of
    /// speech waits at most 0.96 s, 300 s at most 4.2 s.
    public static func lastPassWait(audio seconds: TimeInterval) -> TimeInterval {
        0.6 + 0.012 * max(0, seconds)
    }

    public mutating func engineFinished() -> [Action] {
        guard case .finishing = phase else { return [] }
        return end([], saving: text.result(keepProvisional: true))
    }

    /// The engine stopped on its own with an error: keep every word shown and say it stopped (orchestrator's
    /// ruling 10: a rough last word is better than a lost sentence).
    public mutating func engineFailed() -> [Action] {
        switch phase {
        case .listening, .tail:
            return end([.stopMicrophone], saving: text.result(keepProvisional: true), chip: .stopped)
        case .finishing:
            return end([], saving: text.result(keepProvisional: true), chip: .stopped)
        default:
            return []
        }
    }

    public mutating func microphoneAnswered(_ granted: Bool) -> [Action] {
        guard case .asking = phase else { return [] }
        phase = .idle
        return [.chip(granted ? .ready : .microphoneOff)]
    }

    /// Sleep, lid close, screen lock, user switch or an audio device change: stop at once, keep every word shown
    /// (orchestrator's ruling 10). The built-in engine confirms nothing in the first 6 s, so keeping only
    /// confirmed words lost every short dictation cut off this way.
    public mutating func interrupted() -> [Action] {
        switch phase {
        case .listening, .tail:
            return end([.stopMicrophone, .cancelEngine], saving: text.result(keepProvisional: true))
        case .finishing:
            return end([.cancelEngine], saving: text.result(keepProvisional: true))
        case .held, .asking, .idle:
            return cancel()
        }
    }

    /// `wait` is this session's wait for the engine's last words, given when the tail ends (the engine knows
    /// how much audio it heard); nil waits the confirm wait.
    public mutating func tick(at time: TimeInterval, wait: TimeInterval? = nil) -> [Action] {
        // Within a nanosecond counts as reached, so sums such as 2.25 + 0.6 meet their deadline.
        func reached(_ deadline: TimeInterval) -> Bool { time + 1e-9 >= deadline }
        switch phase {
        case let .listening(mode, start, warned):
            if reached(start + limit) {
                phase = .tail(until: start + limit + tail)
                return []
            }
            if !warned, reached(start + limit - warning) {
                phase = .listening(mode: mode, start: start, warned: true)
                return [.countdown]
            }
            return []
        case let .tail(until):
            guard reached(until) else { return [] }
            phase = .finishing(until: until + (wait ?? confirmWait))
            return [.stopMicrophone, .finishEngine]
        case let .finishing(until):
            guard reached(until) else { return [] }
            guard engineHasStarted else { return end([.cancelEngine], saving: nil, chip: .modelWarming) }
            return end([.cancelEngine], saving: text.result(keepProvisional: true))
        case .idle, .held, .asking:
            return []
        }
    }

    private mutating func end(_ first: [Action], saving result: String?, chip: Chip? = nil) -> [Action] {
        phase = .idle
        var actions = first
        actions.append(result.map { .save($0) } ?? .discard)
        if let chip { actions.append(.chip(chip)) }
        actions.append(.hideListening(saved: result != nil))
        return actions
    }
}
