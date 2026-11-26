#if DEBUG
import AppKit
import ZtickiesCore

/// The first step of the double-tap of Control (owner, Nov 17): does this app, inside its sandbox and with no
/// permission, see the Control key go down and up while another app is in front?
/// Run with `-ZtickiesTapCheck YES`, then tap Control twice within two minutes. A hand must do the taps:
/// an app cannot press a key for another app without a permission.
///
/// It tries the two ways a double-tap could be read: a listener for modifier-key changes, and reading the
/// key's state many times a second. It records only Control's state and a count of other key presses,
/// never which keys. It cannot see a system prompt; the owner must say whether one appeared.
@MainActor
enum TapCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesTapCheck") }
    private static let wait: TimeInterval = 120
    private static let pairWithin: TimeInterval = 0.45

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Tap-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        report("isolated fixture ready: no stickies; the owner's notes untouched")
        return store
    }

    private static var monitor: Any?
    private static var timer: Timer?
    private static var listened = 0
    private static var read = 0
    private static var wasDown = false
    private static var lastDown: TimeInterval = 0
    private static var keysAtLastDown: UInt32 = 0
    private static var finished = false

    static func runIfRequested() {
        guard isRequested else { return }
        let start = ProcessInfo.processInfo.systemUptime
        let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        report("sandbox=\(sandboxed) inputMonitoring=\(CGPreflightListenEventAccess()) otherKeysSoFar=\(keyCount())")
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            // AppKit documents event-monitor callbacks on the main thread.
            MainActor.assumeIsolated {
                listened += 1
                report("listener control=\(event.modifierFlags.contains(.control))")
            }
        }
        // Can the app read the Mac's Dictation settings, to learn whether Control twice is taken? This key is
        // present on the owner's Mac (seen with `defaults read`); "nil" here means the sandbox hides the domain.
        let dictation = CFPreferencesCopyAppValue("DictationIMUseOnlyOfflineDictation" as CFString,
                                                  "com.apple.speech.recognition.AppleSpeechRecognition.prefs" as CFString)
        report("dictation settings readable=\(dictation != nil)")
        // Where the Mac keeps "Press Control Key Twice" (seen Nov 17 by comparing the settings before and after
        // the owner chose it): system shortcut 164, kind "modifier", first number the Control flag.
        // Result on Nov 17, macOS 27.0.1: "dictation on" is readable, the shortcut list is not (the sandbox
        // hides it). So the app cannot know that Control twice is taken, and does not try to.
        let on = CFPreferencesCopyAppValue("AppleDictationAutoEnable" as CFString, "com.apple.HIToolbox" as CFString)
        let keys = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString)
        let entry = (keys as? [String: Any])?["164"] as? [String: Any]
        let value = entry?["value"] as? [String: Any]
        report("dictation on=\(String(describing: on)) shortcut list readable=\(keys != nil) "
               + "entries=\((keys as? [String: Any])?.count ?? -1) shortcut 164 readable=\(entry != nil) "
               + "enabled=\(String(describing: entry?["enabled"])) kind=\(String(describing: value?["type"])) "
               + "numbers=\(String(describing: value?["parameters"]))")
        report("listener installed=\(monitor != nil); tap Control twice now, with another app in front")
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated { tick(start: start, sandboxed: sandboxed) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static func tick(start: TimeInterval, sandboxed: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let down = CGEventSource.flagsState(.combinedSessionState).contains(.maskControl)
        if down != wasDown {
            wasDown = down
            read += 1
            report("reading control=\(down) otherKeysSoFar=\(keyCount())")
            // Keep counting after the pair: the second key-up is the fourth change.
            if down, !finished {
                if now - lastDown < pairWithin, keyCount() == keysAtLastDown { return finish(sawPair: true, sandboxed: sandboxed) }
                lastDown = now
                keysAtLastDown = keyCount()
            }
        }
        if !finished, now - start > wait { finish(sawPair: false, sandboxed: sandboxed) }
    }

    private static func finish(sawPair: Bool, sandboxed: Bool) {
        finished = true
        // The second key-up arrives after the pair is seen; give it a moment before the count.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            timer?.invalidate()
            if let monitor { NSEvent.removeMonitor(monitor) }
            let granted = CGPreflightListenEventAccess()
            report("end listenerEvents=\(listened) readingChanges=\(read) sandbox=\(sandboxed) inputMonitoring=\(granted)")
            if !sawPair {
                report("FAIL no double-tap of Control seen in \(Int(wait)) s: nobody tapped, or the sandbox hides the key")
            } else if granted {
                report("FAIL Input Monitoring is granted, so this run proves nothing about an app with no permission")
            } else if !sandboxed {
                report("FAIL the app is not sandboxed, so this run proves nothing about the sandbox")
            } else {
                report("\(listened >= 4 ? "PASS" : "FAIL") the listener saw \(listened) of 4 changes, sandboxed, no permission")
                report("\(read >= 4 ? "PASS" : "FAIL") the reading saw \(read) of 4 changes, sandboxed, no permission")
            }
            NSApp.terminate(nil)
        }
    }

    private static func keyCount() -> UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) }
    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesTapCheck \(line)\n".utf8)) }
}
#endif
