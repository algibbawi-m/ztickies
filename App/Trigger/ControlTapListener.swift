import AppKit
import Carbon
import ZtickiesCore

/// Control and Option share the timing rule. Control also opens the board on a double tap.
///
/// Why a key listener is allowed here: the owner's decision of Nov 17 (OWNER-DECISIONS.md) and the one exception
/// under "No permission-gated APIs" in AGENTS.md. It listens for modifier-key changes only (`.flagsChanged`),
/// which macOS delivers with no permission and no prompt (proven by `-ZtickiesTapCheck YES`). It never listens
/// for ordinary keys: it learns that some key, click or scroll happened only from a system-wide count, never
/// which one.
@MainActor
final class ControlTapListener {
    private var control = ControlTapListener.makeGesture(tap: true, hold: true)
    private var option = ControlTapListener.makeGesture(tap: false, hold: true)
    private var globalMonitor: Any?
    private var localMonitor: Any?
    /// A one-shot timer at the hold's start time, or the poll while dictating. None at rest.
    private var timer: Timer?
    private var polling = false
    /// The key whose hold began, until its end or cancel was passed on.
    private var holding: DictateWith.Modifier?
    var onDoubleTap: (() -> Void)?
    /// `holdBegan`, then `holdEnded` or `holdCancelled`.
    var onHold: ((ControlGesture.Event, DictateWith.Modifier) -> Void)?

    private(set) var tapEnabled = true
    private var dictationEnabled = true

    func configure(tap: Bool, dictation: Bool) {
        guard tap != tapEnabled || dictation != dictationEnabled else { return }
        if dictation != dictationEnabled || holding == .control {
            endHold()
        }
        if dictation != dictationEnabled {
            option = Self.makeGesture(tap: false, hold: dictation)
        }
        control = Self.makeGesture(tap: tap, hold: dictation)
        tapEnabled = tap
        dictationEnabled = dictation
        scheduleTimer()
    }

    private static func makeGesture(tap: Bool, hold: Bool) -> ControlGesture {
        ControlGesture(maximumPress: Motion.controlTapMaximumPress, maximumGap: Motion.controlTapMaximumGap,
                       holdDelay: Motion.dictationHoldDelay, tap: tap, hold: hold)
    }

    func start() {
        guard globalMonitor == nil else { return }
        #if DEBUG
        // A check runs with made-up notes: the owner's modifier presses must not disturb it.
        if Preferences.isolated { return }
        #endif
        // Modifier changes only: a monitor for ordinary keys would break the permission promise.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            // AppKit documents event-monitor callbacks on the main thread.
            MainActor.assumeIsolated { self?.receive(event) }
        }
        // Needed while a Ztickies window has the keyboard: the global monitor does not see the app's own events.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
            return event // The event must still reach the window it belongs to.
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        endHold()
        control.reset()
        option.reset()
        scheduleTimer()
    }

    #if DEBUG
    /// Set by the first made-up change: from then on the check calls `checkTick` itself and no real timer runs,
    /// so the real clock and the real count cannot meet the made-up ones.
    private var checkDriven = false
    /// Stand-ins for VoiceOver and secure keyboard entry; nil reads the Mac.
    var checkVoiceOver: Bool?
    var checkSecureInput: Bool?

    /// Feeds a made-up modifier change through the same path as a real one.
    func checkModifiers(control: Bool = false, option: Bool = false, other: Bool, at time: TimeInterval,
                        otherInput: UInt64) {
        checkDriven = true
        var flags: NSEvent.ModifierFlags = []
        if control { flags.insert(.control) }
        if option { flags.insert(.option) }
        if other { flags.insert(.shift) }
        handle(flags, at: time, otherInput: otherInput)
    }

    /// What the timer would do at `time`, with the count as given.
    func checkTick(at time: TimeInterval, otherInput: UInt64) {
        checkDriven = true
        tick(at: time, otherInput: otherInput)
    }
    #endif

    private func receive(_ event: NSEvent) {
        // Caps Lock, the numeric pad and Help are not presses of a modifier the owner holds.
        // `event.timestamp` counts from the same start as `ProcessInfo.systemUptime`, the timer's clock.
        handle(event.modifierFlags, at: event.timestamp, otherInput: Self.otherInputCount())
    }

    private func handle(_ flags: NSEvent.ModifierFlags, at time: TimeInterval, otherInput: UInt64) {
        let control = flags.contains(.control)
        let option = flags.contains(.option)
        let other = !flags.intersection([.shift, .command, .function]).isEmpty
        let controlEvent = self.control.update(control: control, other: option || other, at: time, otherInput: otherInput)
        let optionEvent = self.option.update(control: option, other: control || other, at: time, otherInput: otherInput)
        deliver(controlEvent, from: .control)
        deliver(optionEvent, from: .option)
        scheduleTimer()
    }

    @objc private func fire() {
        if !polling {
            timer = nil
            // A quick release can already be queued when the timer runs. Leave that event to finish the tap.
            let modifier: NSEvent.ModifierFlags = option.nextTick != nil ? .option : .control
            guard NSEvent.modifierFlags.intersection([.control, .option, .shift, .command, .function]) == modifier
            else { return }
        }
        tick(at: ProcessInfo.processInfo.systemUptime, otherInput: Self.otherInputCount())
    }

    private func tick(at time: TimeInterval, otherInput: UInt64) {
        let controlEvent = control.tick(at: time, otherInput: otherInput)
        let optionEvent = option.tick(at: time, otherInput: otherInput)
        deliver(controlEvent, from: .control)
        deliver(optionEvent, from: .option)
        scheduleTimer()
    }

    private func deliver(_ event: ControlGesture.Event?, from modifier: DictateWith.Modifier) {
        guard let event else { return }
        switch event {
        case .holdBegan:
            // Paused while VoiceOver is on, and in a password field: there the Mac turns on secure keyboard
            // entry, and dictation must stay out of password fields.
            // The rule is put at rest, so this press ends with no event.
            guard !voiceOver, modifier == .option || !secureInput else {
                if modifier == .option { option.reset() } else { control.reset() }
                return
            }
            holding = modifier
            onHold?(.holdBegan, modifier)
        case .holdEnded, .holdCancelled:
            guard holding == modifier else { return }
            holding = nil
            onHold?(event, modifier)
        case .doubleTap:
            // VoiceOver uses Control and Option together.
            if !voiceOver { onDoubleTap?() }
        }
    }

    /// A hold under way when the listener is changed or stopped is cancelled, so no session is left running.
    private func endHold() {
        guard let holding else { return }
        self.holding = nil
        onHold?(.holdCancelled, holding)
    }

    /// No timer at rest; a one-shot at the hold's start time while a second press waits; a poll while holding.
    private func scheduleTimer() {
        var wanted: (interval: TimeInterval, repeats: Bool)?
        #if DEBUG
        let real = !checkDriven
        #else
        let real = true
        #endif
        if real, holding != nil {
            wanted = (Motion.dictationInputPoll, true)
        } else if real, let next = option.nextTick ?? control.nextTick {
            wanted = (max(0, next - ProcessInfo.processInfo.systemUptime), false)
        }
        if wanted?.repeats == true, polling, timer != nil { return }
        timer?.invalidate()
        timer = nil
        polling = false
        guard let wanted else { return }
        let timer = Timer(timeInterval: wanted.interval, target: self, selector: #selector(fire), userInfo: nil,
                          repeats: wanted.repeats)
        // `.common`, so the hold still starts while a menu or a drag is tracking the mouse.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        polling = wanted.repeats
    }

    private var voiceOver: Bool {
        #if DEBUG
        if let checkVoiceOver { return checkVoiceOver }
        #endif
        return NSWorkspace.shared.isVoiceOverEnabled
    }

    private var secureInput: Bool {
        #if DEBUG
        if let checkSecureInput { return checkSecureInput }
        #endif
        // Public Carbon call; it needs no permission.
        return IsSecureEventInputEnabled()
    }

    /// How many ordinary key, mouse-button and scroll presses the Mac has seen. Needs no permission; says nothing
    /// of which. Scrolls count because modifiers may be used for system scroll gestures. `keys: false` leaves the
    /// key presses out, for a session held on recorded keys, whose own auto-repeat raises that count.
    static func otherInputCount(keys: Bool = true) -> UInt64 {
        var types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if keys { types.append(.keyDown) }
        return types.reduce(0) { $0 + UInt64(CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)) }
    }
}
