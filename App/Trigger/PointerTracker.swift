import AppKit
import ZtickiesCore

@MainActor
final class PointerTracker: NSObject {
    private var zones: [HotZone] = []
    private var dwell = HoverDwell(delay: Motion.hoverDelay, maximumSpeed: Motion.maximumStackedPointerSpeed)
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var timer: Timer?
    private var scheduledDeadline: TimeInterval?
    private var previousLocation: CGPoint?
    private var previousTime: TimeInterval?
    var onTrigger: ((UInt32) -> Void)?
    var onPointer: ((CGPoint) -> Void)?
    var onGathering: ((UInt32?) -> Void)?
    var tracksOverlayPointer = false
    /// The out stickies' hit areas (paper, drop, foot), global points. An out sticky's panel must take clicks only
    /// over its paper (design 5.7), so its click-through follows the pointer, here, with no timer of its own.
    var outFrames: [CGRect] = []
    /// The pointer moved inside one of `outFrames`, or just left one.
    var onOutPointer: ((CGPoint) -> Void)?
    /// While a flight is on or a floating editor has the keyboard, report the receiver of each press.
    var watchesPresses = false
    var onPress: ((_ inOtherApp: Bool) -> Void)?
    /// The last event was inside one of `outFrames`: a plain flag, so the common path allocates nothing.
    private var wasInOutFrame = false
    var suppressedScreenID: UInt32?
    /// "Open on hover" and "Pause hover": off, no rest at the top opens anything.
    var hoverEnabled = true {
        didSet {
            guard hoverEnabled != oldValue, !hoverEnabled else { return }
            cancelWake()
            dwell.reset()
            onGathering?(nil)
        }
    }
    /// The hover delay setting. A change applies from the next pointer movement.
    var hoverDelay: TimeInterval {
        get { dwell.delay }
        set { dwell.delay = newValue }
    }
    #if DEBUG
    /// While a check feeds its own pointer positions, the real pointer is not listened to.
    var checkOnly = false
    func checkPointer(_ location: CGPoint, at time: TimeInterval) {
        receive(location, at: time, buttonsDown: false, press: false, fromCheck: true)
    }
    func checkMouseDown(at point: CGPoint, inOtherApp: Bool) {
        receive(point, at: ProcessInfo.processInfo.systemUptime, buttonsDown: true, press: true,
                inOtherApp: inOtherApp, fromCheck: true)
    }
    #endif

    func start() -> Bool {
        // Mouse events only: monitoring ordinary keys would violate the permission promise.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                          .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                          .leftMouseUp, .rightMouseUp, .otherMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            // AppKit documents event-monitor callbacks on the main thread.
            MainActor.assumeIsolated {
                self?.receive(NSEvent.mouseLocation, at: event.timestamp, buttonsDown: NSEvent.pressedMouseButtons != 0,
                              press: Self.isPress(event), inOtherApp: true)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.receive(NSEvent.mouseLocation, at: event.timestamp, buttonsDown: NSEvent.pressedMouseButtons != 0,
                              press: Self.isPress(event))
            }
            return event // Local events must still reach the menu or window they belong to.
        }
        return globalMonitor != nil && localMonitor != nil
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        replaceZones([])
    }

    func replaceZones(_ zones: [HotZone]) {
        cancelWake()
        dwell.reset()
        previousLocation = nil
        previousTime = nil
        self.zones = zones
    }

    /// A button went down: the left, the right or any other.
    private static func isPress(_ event: NSEvent) -> Bool {
        event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown
    }

    private func receive(_ location: CGPoint, at time: TimeInterval, buttonsDown: Bool, press: Bool,
                         inOtherApp: Bool = false, fromCheck: Bool = false) {
        #if DEBUG
        if checkOnly, !fromCheck { return }
        #endif
        // Out stickies and flights come before the reject below: they are anywhere on the screen, not at the top.
        if outFrames.isEmpty {
            wasInOutFrame = false
        } else {
            var inside = false
            for frame in outFrames where frame.contains(location) {
                inside = true
                break
            }
            // Once more on the way out, so the panel lets clicks through again.
            if inside || wasInOutFrame { onOutPointer?(location) }
            wasInOutFrame = inside
        }
        if press, watchesPresses { onPress?(inOtherApp) }
        guard tracksOverlayPointer || dwell.isTracking || zones.contains(where: { $0.isInTopBand(location.y) }) else {
            // The common path has no allocation, logging, timer, or screen lookup.
            previousLocation = location
            previousTime = time
            return
        }
        let speed: Double
        if let previousLocation, let previousTime, time > previousTime {
            speed = hypot(location.x - previousLocation.x, location.y - previousLocation.y) / (time - previousTime)
        } else {
            speed = 0
        }
        previousLocation = location
        previousTime = time
        onPointer?(location)
        let zone = hoverEnabled ? zones.first { $0.contains(location) } : nil
        let suppressed = zone?.screenID == suppressedScreenID && suppressedScreenID != nil
        let fired = dwell.update(zone: zone, at: time, speed: speed, buttonsDown: buttonsDown,
                                 isSuppressed: suppressed)
        if let screenID = fired {
            // The wait is over and the drop falls. The gathering is not called off first: that closed everything
            // for one moment, and the drop then started from a bare edge and not from the bead that had swelled.
            onTrigger?(screenID)
        } else {
            onGathering?(dwell.deadline != nil ? zone?.screenID : nil)
        }
        if let deadline = dwell.deadline {
            scheduleWake(at: deadline, now: time)
        } else if let zone, zone.requiresSlowPointer, speed >= Motion.maximumStackedPointerSpeed,
                  !buttonsDown, !suppressed {
            // A fast arrival can stop without another event. Recheck once at rest, then start a fresh slow dwell.
            scheduleWake(at: time + Motion.restRecheck, now: time)
        } else {
            cancelWake()
        }
    }

    private func scheduleWake(at deadline: TimeInterval, now: TimeInterval) {
        guard scheduledDeadline != deadline else { return }
        cancelWake()
        scheduledDeadline = deadline
        let wake = Timer(timeInterval: max(0, deadline - now), target: self, selector: #selector(checkDwell),
                         userInfo: nil, repeats: false)
        timer = wake
        // A pending hover is also checked while a native menu is tracking.
        RunLoop.main.add(wake, forMode: .common)
    }

    @objc private func checkDwell() {
        timer = nil
        scheduledDeadline = nil
        receive(NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime,
                buttonsDown: NSEvent.pressedMouseButtons != 0, press: false)
    }

    private func cancelWake() {
        timer?.invalidate()
        timer = nil
        scheduledDeadline = nil
    }
}
