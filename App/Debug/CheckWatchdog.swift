#if DEBUG
import Foundation

/// One guard for every self-running Debug check, the film and the stills: none may stay on screen for ever.
///
/// Why it exists: one run of `-ZtickiesKeysCheck YES` once got stuck with the main thread busy inside SwiftUI,
/// and its spread covered the screen until someone ended it by hand (docs/DECISIONS.md, "Double-tap of
/// Control"). A guard on the main thread cannot help then, so this one is a timer on a background queue.
/// When the limit passes, it prints `<CheckName> FAIL watchdog: still running after N s` and ends the process
/// at once with `exitCode`. Ending the process takes its windows off the screen.
///
/// `nonisolated` is load-bearing: this target is main-actor by default, and a main-actor timer handler stops
/// the process with a trap when it fires on the background queue (seen in the first probe run, Nov 17).
///
/// Not armed for the owner's hands-on modes (`-ZtickiesEditorCheck manual`, `-ZtickiesSpreadCheck 12` or `90`
/// without `-ZtickiesSpreadCheckReopen`, `-ZtickiesBench`), which stay open on purpose until he quits them.
nonisolated enum CheckWatchdog {
    /// What `timeout` uses, so a script can tell a watchdog end from a check's own FAIL (which exits 0).
    static let exitCode: Int32 = 124

    /// How long each run may take. Each limit is at least four times the longest run measured on the owner's
    /// MacBook on Nov 17, under the load of other builds (that run's seconds beside each), so a busy Mac does
    /// not end a healthy check.
    private enum Seconds {
        static let spread = 60        // 90 stickies, three reopens: 10.9 s
        static let editor = 60        // longest mode, regression: 6.5 s
        static let card = 60          // 9.6 s
        static let drag = 120         // 120 drags: 17.6 s
        static let peek = 60          // notes: 9.6 s
        static let find = 60          // 14.6 s
        static let settings = 60      // 14.5 s
        static let tutorial = 60      // 9.2 s
        static let keys = 60          // 14.0 s
        static let hard = 240         // 52.6 s
        static let tap = 480          // waits up to 120 s for a person's taps by design: 122 s
        static let safety = 60        // 9.3 s
        static let question = 60     // four answers, each with a 5 s fallback; no run measured yet when this limit was set
        static let move = 60          // reports after 1 s; no run measured yet when this limit was set
        static let dictation = 300    // the plan's 240, plus the out-sticky steps (42.1 s, Nov 18), rounded up to 30 s; whole runs: 120 s
        static let stills = 300       // 18.8 s at first; the visual pass's stills (Nov 24) took the set past 120 s
        /// The film at its default slowdown of 6: 385 s with the open board's scenes (Nov 23); the same-colour
        /// scene added that day took it past the old 400. The Done scenes (Nov 24) took it past 480.
        /// A slower film is given more time in step.
        static func film(slowdown: Double) -> Int { Int(600 * max(1, (slowdown > 0 ? slowdown : 6) / 6)) }
    }

    /// A requested run and how long it may take.
    struct Limit: Equatable {
        let name: String
        let seconds: Int
    }

    /// Which run this launch asked for, from its launch arguments, or nil for a normal launch.
    static func requested(_ defaults: UserDefaults = .standard) -> Limit? {
        // The film and the stills first: the stills are asked for together with `-ZtickiesSpreadCheck 12`.
        if defaults.bool(forKey: "ZtickiesFilm") {
            return defaults.bool(forKey: "ZtickiesFilmStills") ? Limit(name: "ZtickiesFilmStills", seconds: Seconds.stills)
                                                               : Limit(name: "ZtickiesFilm", seconds: Seconds.film(slowdown: defaults.double(forKey: "ZtickiesFilmSlowdown")))
        }
        // `-ZtickiesSpreadCheck 12` or `90` alone is a fixture the owner uses by hand and stays open on purpose;
        // only the reopen run ends by itself.
        let spread = defaults.integer(forKey: "ZtickiesSpreadCheck")
        if (spread == 12 || spread == 90)
            && (defaults.bool(forKey: "ZtickiesSpreadCheckReopen") || defaults.bool(forKey: "ZtickiesSpreadCheckSwitch")) {
            return Limit(name: "ZtickiesSpreadCheck", seconds: Seconds.spread)
        }
        // Every mode but `manual`, the owner's hands-on fixture.
        if let mode = defaults.string(forKey: "ZtickiesEditorCheck"),
           ["auto", "reopen", "direct", "regression", "components", "focusbench", "lists"].contains(mode) {
            return Limit(name: "ZtickiesEditorCheck", seconds: Seconds.editor)
        }
        if BoardsCheck.requested { return Limit(name: "ZtickiesBoardsCheck", seconds: Seconds.card) }
        if DoneCheck.requested { return Limit(name: "ZtickiesDoneCheck", seconds: Seconds.card) }
        if defaults.string(forKey: "ZtickiesFieldDictationCheck") != nil {
            return Limit(name: "ZtickiesFieldDictationCheck", seconds: Seconds.dictation)
        }
        if DragCheck.isRequested { return Limit(name: "ZtickiesDragCheck", seconds: Seconds.drag) }
        if ["notes", "empty"].contains(defaults.string(forKey: "ZtickiesPeekCheck") ?? "") {
            return Limit(name: "ZtickiesPeekCheck", seconds: Seconds.peek)
        }
        if ["moved", "fresh"].contains(defaults.string(forKey: "ZtickiesMoveCheck") ?? "") {
            return Limit(name: "ZtickiesMoveCheck", seconds: Seconds.move)
        }
        // The launch question's own mode runs the real modal question four times. The timer below is on a background
        // queue, not the main run loop, so it fires inside `NSApp.runModal(for:)` as anywhere else.
        if defaults.string(forKey: "ZtickiesKeepOnScreenCheck") == "question" {
            return Limit(name: "ZtickiesKeepOnScreenCheck", seconds: Seconds.question)
        }
        if ["YES", "spaces", "spaces-host", "restart"].contains(defaults.string(forKey: "ZtickiesKeepOnScreenCheck") ?? "") {
            return Limit(name: "ZtickiesKeepOnScreenCheck", seconds: Seconds.card)
        }
        if defaults.bool(forKey: "ZtickiesDictationCheck"), defaults.bool(forKey: "ZtickiesCheckIdleMemory") {
            // A full ten idle minutes plus model startup, measurement and a short fixture.
            return Limit(name: "ZtickiesCheckIdleMemory", seconds: 750)
        }
        let flags: [(String, Int)] = [
            ("ZtickiesCardCheck", Seconds.card), ("ZtickiesFindCheck", Seconds.find), ("ZtickiesSettingsCheck", Seconds.settings),
            ("ZtickiesRemindersCheck", Seconds.card),
            ("ZtickiesTutorialCheck", Seconds.tutorial), ("ZtickiesKeysCheck", Seconds.keys), ("ZtickiesHardCheck", Seconds.hard),
            ("ZtickiesTapCheck", Seconds.tap), ("ZtickiesSafetyCheck", Seconds.safety),
            // The note-ink check landed beside the watchdog; it is an Editor-sized run and takes the Editor limit.
            ("ZtickiesInkCheck", Seconds.editor), ("ZtickiesColoursCheck", Seconds.editor),
            ("ZtickiesLoginCheck", Seconds.settings), ("ZtickiesDictationCheck", Seconds.dictation),
        ]
        for (name, seconds) in flags where defaults.bool(forKey: name) { return Limit(name: name, seconds: seconds) }
        return nil
    }

    /// Kept for the life of the process: a released timer never fires.
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?

    /// Call once, first thing at launch, before any check starts.
    static func armIfRequested() {
        guard timer == nil, let limit = requested() else { return }
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        source.schedule(deadline: .now() + .seconds(limit.seconds))
        source.setEventHandler {
            // Written straight to the file descriptor: nothing here may wait for the main thread.
            let line = "\(limit.name) FAIL watchdog: still running after \(limit.seconds) s\n"
            _ = line.withCString { write(STDERR_FILENO, $0, strlen($0)) }
            // `_exit`, not `exit`: exit handlers could wait for a main thread that never comes back.
            _exit(exitCode)
        }
        source.resume()
        timer = source
        StuckProbe.startIfRequested()
    }
}

/// `-ZtickiesStuckProbe YES`, given with a check: two seconds after launch the main thread spins for ever, as it
/// did in the stuck Keys run. It proves the watchdog ends such a run by itself. Never used otherwise.
nonisolated private enum StuckProbe {
    static func startIfRequested() {
        guard UserDefaults.standard.bool(forKey: "ZtickiesStuckProbe") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            FileHandle.standardError.write(Data("ZtickiesStuckProbe spinning the main thread\n".utf8))
            while true {}
        }
    }
}
#endif
