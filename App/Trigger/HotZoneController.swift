import AppKit
import ZtickiesCore

@MainActor
final class HotZoneController: NSObject {
    private let tracker = PointerTracker()
    private(set) var zones: [HotZone] = []
    private(set) var monitorsInstalled = false
    var onTrigger: ((UInt32) -> Void)?
    var onScreensChanged: (() -> Void)?
    var onPointer: ((CGPoint) -> Void)? {
        didSet { tracker.onPointer = onPointer }
    }
    var onGathering: ((UInt32?) -> Void)? {
        didSet { tracker.onGathering = onGathering }
    }
    /// The out stickies' hit areas and the pointer in them, so each panel takes clicks only over its paper
    /// (design 5.7). `PointerTracker` has the details.
    var outFrames: [CGRect] = [] {
        didSet { tracker.outFrames = outFrames }
    }
    var onOutPointer: ((CGPoint) -> Void)? {
        didSet { tracker.onOutPointer = onOutPointer }
    }
    /// Only a flight or a floating editor currently borrowing the keyboard needs press delivery.
    var watchesPresses = false {
        didSet { tracker.watchesPresses = watchesPresses }
    }
    var onPress: ((_ inOtherApp: Bool) -> Void)? {
        didSet { tracker.onPress = onPress }
    }
    var tracksOverlayPointer = false {
        didSet { tracker.tracksOverlayPointer = tracksOverlayPointer }
    }
    var suppressedScreenID: UInt32? {
        didSet { tracker.suppressedScreenID = suppressedScreenID }
    }
    var hoverEnabled = true {
        didSet { tracker.hoverEnabled = hoverEnabled }
    }
    var hoverDelay: TimeInterval = Motion.hoverDelay {
        didSet { tracker.hoverDelay = hoverDelay }
    }
    #if DEBUG
    /// A check's own pointer: a position and a time, as the event monitor would report them.
    func checkPointer(_ location: CGPoint, at time: TimeInterval) {
        tracker.checkOnly = true
        tracker.checkPointer(location, at: time)
    }
    func checkMouseDown(at point: CGPoint, inOtherApp: Bool) { tracker.checkMouseDown(at: point, inOtherApp: inOtherApp) }
    func checkPointerEnded() { tracker.checkOnly = false }
    private let overlay = HotZoneOverlay()
    var showsHotZone = false {
        didSet { overlay.showZones(showsHotZone ? zones : []) }
    }
    #endif

    override init() {
        super.init()
        tracker.onTrigger = { [weak self] screenID in self?.trigger(screenID) }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        rebuild()
        monitorsInstalled = tracker.start()
    }

    func stop() {
        tracker.stop()
        NotificationCenter.default.removeObserver(self)
        #if DEBUG
        overlay.close()
        #endif
    }

    @objc private func rebuild() {
        let screens = NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let inset = screen.safeAreaInsets.top
            let notchWidth = inset > 0
                ? screen.frame.width - (screen.auxiliaryTopLeftArea?.width ?? 0) - (screen.auxiliaryTopRightArea?.width ?? 0)
                : 0
            return ScreenGeometry(id: id, frame: screen.frame, notchInset: inset, notchWidth: notchWidth)
        }
        zones = HotZoneGeometry.zones(for: screens, metrics: Theme.hotZoneMetrics)
        tracker.replaceZones(zones)
        #if DEBUG
        overlay.close()
        overlay.showZones(showsHotZone ? zones : [])
        #endif
        onScreensChanged?()
    }

    private func trigger(_ screenID: UInt32) {
        onTrigger?(screenID)
    }
}
