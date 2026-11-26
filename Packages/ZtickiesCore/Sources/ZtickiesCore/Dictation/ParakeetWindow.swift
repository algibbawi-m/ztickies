import Foundation

/// How the built-in engine (Parakeet) turns repeated passes over recent audio into live words. Parakeet
/// hears a stretch of audio at once, not a stream, so the engine keeps a window of recent audio and
/// re-transcribes it every half second. Once a pass is long enough, the words that end well before its end
/// are confirmed: sent once, never changed. The window then starts after them, so a pass never covers more
/// than 12 s and a five-minute dictation costs the same per pass as a short one. The other words are
/// provisional and may change on the next pass.
public struct ParakeetWindow: Sendable {
    /// Not look or motion numbers (so not in Motion.swift): they trade how soon words settle against how
    /// often a word near a window seam is heard twice. Tuned only by the dictation check and hand checks.
    public struct Config: Equatable, Sendable {
        /// Seconds between passes.
        public var passInterval: TimeInterval
        /// No pass over less audio than this (the model needs about 0.3 s).
        public var shortestPass: TimeInterval
        /// One model call covers 15 s; staying under it keeps each pass to one call.
        public var longestPass: TimeInterval
        /// Nothing is confirmed from a pass shorter than this: the model needs context to be sure.
        public var confirmFrom: TimeInterval
        /// The words in the last stretch of a pass stay provisional.
        public var keepProvisional: TimeInterval

        public static let standard = Config(passInterval: 0.25, shortestPass: 0.5, longestPass: 12,
                                            confirmFrom: 6, keepProvisional: 2.5)
    }

    /// A word the model heard, with times in seconds from the window's start.
    public struct Word: Equatable, Sendable {
        public let text: String
        public let start: TimeInterval
        public let end: TimeInterval

        public init(text: String, start: TimeInterval, end: TimeInterval) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    public struct Outcome: Equatable, Sendable {
        /// Words to send once as a final segment, or nil.
        public let confirmed: String?
        /// Words to show in the lighter ink; the next pass replaces them.
        public let provisional: String
        /// Seconds to move the window's start forward (and drop that audio).
        public let advance: TimeInterval
    }

    public let config: Config

    public init(config: Config = .standard) {
        self.config = config
    }

    /// How much of the waiting audio the next pass covers, or nil when there is too little to hear.
    public func passLength(window waiting: TimeInterval) -> TimeInterval? {
        waiting < config.shortestPass ? nil : min(waiting, config.longestPass)
    }

    /// What one live pass means, while the key is held. At the release no window pass runs: one pass over the
    /// whole session decides the saved words (orchestrator's ruling 9).
    public func outcome(words: [Word], passLength: TimeInterval) -> Outcome {
        guard passLength >= config.confirmFrom else {
            // In the opening guesses, the model can produce a plausible word from a syllable at the audio edge.
            // Let the next pass hear a little of what follows before showing it. The saved pass still uses all audio.
            let preview = passLength < 1 ? words.prefix { $0.end <= passLength - 0.16 } : words[...]
            return Outcome(confirmed: nil, provisional: Self.join(preview), advance: 0)
        }
        let settledBy = passLength - config.keepProvisional
        // Silence: nothing to confirm, but the window need not keep it, except the last stretch, where a word
        // may be starting.
        guard !words.isEmpty else { return Outcome(confirmed: nil, provisional: "", advance: settledBy) }
        guard let lastSettled = words.lastIndex(where: { $0.end <= settledBy }) else {
            // A longest pass that confirms nothing would hear the same audio again and again (a backlog that
            // starts with a long silence). It drops the silence before the first word instead, leaving a
            // little lead-in and never cutting into the word; the words stay provisional (ruling 8).
            let advance = passLength >= config.longestPass ? max(0, words[0].start - Self.leadIn) : 0
            return Outcome(confirmed: nil, provisional: Self.join(words), advance: advance)
        }
        // Cut at a sentence end if there is one, so a seam falls where a capital letter is expected anyway.
        let cut = words[...lastSettled].lastIndex(where: { Self.endsSentence($0.text) }) ?? lastSettled
        let rest = words[(cut + 1)...]
        // The window starts in the middle of the gap after the cut word, so neither word is split by it. With
        // no word after the cut, the gap runs to the start of the provisional stretch.
        let nextStart = rest.first?.start ?? settledBy
        return Outcome(confirmed: Self.join(words[...cut]), provisional: Self.join(rest),
                       advance: (words[cut].end + nextStart) / 2)
    }

    /// Seconds of audio kept before the first word when a longest pass drops leading silence.
    private static let leadIn: TimeInterval = 0.2

    private static func join<S: Sequence>(_ words: S) -> String where S.Element == Word {
        words.map(\.text).joined(separator: " ")
    }

    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return last == "." || last == "?" || last == "!"
    }
}
