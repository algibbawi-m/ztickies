import Foundation
import Testing
@testable import ZtickiesCore

/// The built-in engine's live words come from passes over a window of at most 12 s. Words that end well
/// before a long pass's end are confirmed and never change; the window then moves past them.
@Suite struct ParakeetWindowTests {
    typealias Word = ParakeetWindow.Word
    let window = ParakeetWindow(config: .standard)

    func near(_ a: TimeInterval, _ b: TimeInterval) -> Bool { abs(a - b) < 1e-9 }

    @Test func aPassNeedsHalfASecondAndCoversAtMostTwelve() {
        #expect(window.passLength(window: 0.4) == nil)
        #expect(window.passLength(window: 0.5) == 0.5)
        #expect(window.passLength(window: 20) == 12)
    }

    @Test func aShortPassConfirmsNothing() {
        let words = [Word(text: "this", start: 0.1, end: 0.4), Word(text: "morning", start: 0.5, end: 0.9)]
        let outcome = window.outcome(words: words, passLength: 3)
        #expect(outcome.confirmed == nil)
        #expect(outcome.provisional == "this morning")
        #expect(outcome.advance == 0)
    }

    @Test func theOpeningPreviewWaitsForContextAfterTheLastWord() {
        let words = [Word(text: "check", start: 0.02, end: 0.34),
                     Word(text: "in", start: 0.45, end: 0.60)]
        #expect(window.outcome(words: words, passLength: 0.65).provisional == "check")
        let continued = [words[0], Word(text: "insulin", start: 0.45, end: 0.72)]
        #expect(window.outcome(words: continued, passLength: 0.95).provisional == "check insulin")
    }

    let sevenSeconds = [
        Word(text: "A", start: 0, end: 1), Word(text: "clear.", start: 1.2, end: 2),
        Word(text: "C", start: 2.5, end: 3.5), Word(text: "D", start: 4.6, end: 5.2),
        Word(text: "E", start: 5.5, end: 6.8)
    ]

    @Test func aLongPassConfirmsUpToTheLastSentenceEndWellBeforeItsEnd() {
        let outcome = window.outcome(words: sevenSeconds, passLength: 7)
        #expect(outcome.confirmed == "A clear.")
        #expect(outcome.provisional == "C D E")
        #expect(near(outcome.advance, 2.25))
    }

    @Test func withNoSentenceEndItConfirmsUpToTheLastWordWellBeforeTheEnd() {
        var words = sevenSeconds
        words[1] = Word(text: "clear", start: 1.2, end: 2)
        let outcome = window.outcome(words: words, passLength: 7)
        #expect(outcome.confirmed == "A clear C")
        #expect(outcome.provisional == "D E")
        #expect(near(outcome.advance, 4.05))
    }

    @Test func wordsThatAllEndLateConfirmNothing() {
        let words = [Word(text: "late", start: 4, end: 4.6), Word(text: "words", start: 5, end: 6.5)]
        let outcome = window.outcome(words: words, passLength: 7)
        #expect(outcome.confirmed == nil)
        #expect(outcome.provisional == "late words")
        #expect(outcome.advance == 0)
    }

    /// Ruling 8: a longest pass whose words all end late would hear the same 12 s again and again. The window
    /// drops the silence before the first word instead, and the words stay provisional.
    @Test func aLongestPassWithOnlyLateWordsDropsTheSilenceBeforeThem() {
        let words = [Word(text: "late", start: 10.0, end: 10.8), Word(text: "words", start: 11.0, end: 11.8)]
        let outcome = window.outcome(words: words, passLength: 12)
        #expect(outcome.confirmed == nil)
        #expect(outcome.provisional == "late words")
        #expect(near(outcome.advance, 9.8))
    }

    @Test func aLongestPassNeverCutsIntoItsFirstWord() {
        let words = [Word(text: "held", start: 0.1, end: 9.9), Word(text: "late", start: 10.0, end: 10.8),
                     Word(text: "words", start: 11.0, end: 11.8)]
        let outcome = window.outcome(words: words, passLength: 12)
        #expect(outcome.confirmed == nil)
        #expect(outcome.provisional == "held late words")
        #expect(outcome.advance == 0)
    }

    @Test func silenceMovesTheWindowOnButKeepsTheLastStretch() {
        let outcome = window.outcome(words: [], passLength: 12)
        #expect(outcome.confirmed == nil)
        #expect(outcome.provisional == "")
        #expect(near(outcome.advance, 9.5))
    }

    /// The confirm rule's edge: a pass of exactly `confirmFrom` (6 s) confirms; one just under does not.
    @Test func aPassOfExactlySixSecondsConfirmsAndOneJustUnderDoesNot() {
        let words = [Word(text: "Done.", start: 0.1, end: 0.5), Word(text: "Next", start: 4.0, end: 5.5)]
        let six = window.outcome(words: words, passLength: 6)
        #expect(six.confirmed == "Done.")
        #expect(six.provisional == "Next")
        #expect(near(six.advance, 2.25))
        let under = window.outcome(words: words, passLength: 5.99)
        #expect(under.confirmed == nil)
        #expect(under.provisional == "Done. Next")
        #expect(under.advance == 0)
    }

    /// The window's edge: exactly 12 s waiting is one 12 s pass, and that pass is the longest pass (ruling 8
    /// applies to it); a pass just under 12 s is not.
    @Test func aPassOfExactlyTwelveSecondsIsTheLongestPass() {
        #expect(window.passLength(window: 12) == 12)
        #expect(window.passLength(window: 12.01) == 12)
        #expect(window.passLength(window: 11.99) == 11.99)
        let words = [Word(text: "late", start: 10.0, end: 10.8), Word(text: "words", start: 11.0, end: 11.8)]
        #expect(near(window.outcome(words: words, passLength: 12).advance, 9.8))
        #expect(window.outcome(words: words, passLength: 11.99).advance == 0)
    }

    // MARK: - A whole session

    struct Spoken { let text: String; let start: TimeInterval; let end: TimeInterval }

    /// 300 s of speech: a word every 0.4 s, each 0.3 s long, a full stop on every 10th. With `silence`, the
    /// speech starts that many seconds later and the session lasts that much longer.
    static func speech(after silence: TimeInterval) -> [Spoken] {
        (0..<750).map { n in
            let start = silence + Double(n) * 0.4
            return Spoken(text: n % 10 == 9 ? "w\(n)." : "w\(n)", start: start, end: start + 0.3)
        }
    }

    /// A fake model: the words wholly inside the pass, with times from the window's start.
    static func hear(_ speech: [Spoken], from windowStart: TimeInterval, length: TimeInterval) -> [Word] {
        let epsilon = 1e-9
        return speech.filter { $0.start >= windowStart - epsilon && $0.end <= windowStart + length + epsilon }
            .map { Word(text: $0.text, start: $0.start - windowStart, end: $0.end - windowStart) }
    }

    struct Session {
        var segments: [String] = []
        /// What the slip shows after each pass: the confirmed words, then that pass's provisional ones.
        var shown: [String] = []
        var longest: TimeInterval = 0
        /// A pass over a window (start and length) already heard the same way: nothing new could come of it.
        var repeated = false
    }

    /// Runs the engine's live loop while the key is held: a pass every 0.5 s, back-to-back passes while more
    /// than 12 s waits. There is no final window pass: at the release one pass over the whole session decides
    /// the saved words (ruling 9). Stops at the first pass over a window already heard, which would otherwise
    /// repeat for ever.
    func session(firstFeed: TimeInterval, silence: TimeInterval = 0) -> Session {
        let speech = Self.speech(after: silence)
        let end = silence + 300
        var heard = firstFeed, windowStart: TimeInterval = 0
        var result = Session()
        var windows = Set<[Int]>()
        var text = DictationText()
        func pass() {
            guard let length = window.passLength(window: heard - windowStart) else { return }
            // In milliseconds, so the floating-point sums of 0.5 s steps compare exactly.
            let key = [Int((windowStart * 1000).rounded()), Int((length * 1000).rounded())]
            if !windows.insert(key).inserted {
                result.repeated = true
                return
            }
            result.longest = max(result.longest, length)
            let outcome = window.outcome(words: Self.hear(speech, from: windowStart, length: length),
                                         passLength: length)
            if let confirmed = outcome.confirmed {
                result.segments.append(confirmed)
                text.receive(confirmed, final: true)
            }
            text.receive(outcome.provisional, final: false)
            result.shown.append(text.shown)
            windowStart += outcome.advance
        }
        func catchUp() {
            pass()
            while !result.repeated, heard - windowStart > window.config.longestPass { pass() }
        }
        catchUp()
        while !result.repeated, heard < end {
            heard = min(end, heard + window.config.passInterval)
            catchUp()
        }
        return result
    }

    /// Live passes only append: what is confirmed, and what is shown, is always the start of the whole speech;
    /// and once the last pass is done the slip shows every word, once, in order.
    func expectEveryWordOnceInOrder(_ result: Session) {
        #expect(!result.repeated)
        #expect(result.longest <= 12)
        let all = Self.speech(after: 0).map(\.text).joined(separator: " ")
        var text = DictationText()
        for segment in result.segments {
            text.receive(segment, final: true)
            // Appended, never revised: what is confirmed so far is always the start of the whole speech.
            #expect(all.hasPrefix(text.confirmed))
        }
        for shown in result.shown { #expect(all.hasPrefix(shown)) }
        #expect(result.shown.last == all)
        #expect(result.segments.count > 10)
    }

    @Test func aFiveMinuteSessionShowsEveryWordOnceInOrder() {
        expectEveryWordOnceInOrder(session(firstFeed: 0))
    }

    @Test func aFortySecondBacklogIsCaughtUpWithPassesOfAtMostTwelveSeconds() {
        expectEveryWordOnceInOrder(session(firstFeed: 40))
    }

    /// Ruling 8: the engine was late while the person waited, then spoke, so the backlog starts with 10 s of
    /// silence. The window must move past the silence instead of hearing the same 12 s again.
    @Test func aBacklogThatStartsWithTenSecondsOfSilenceStillMovesOn() {
        expectEveryWordOnceInOrder(session(firstFeed: 40, silence: 10))
    }
}
