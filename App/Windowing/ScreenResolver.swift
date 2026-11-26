import AppKit
import ZtickiesCore

@MainActor
enum ScreenResolver {
    static func id(of screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func topInset(of screen: NSScreen) -> CGFloat {
        screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : screen.frame.maxY - screen.visibleFrame.maxY
    }

    /// A of `DESIGN.md` 1 on this screen: the top middle, under the notch where there is one. An out sticky's
    /// flight up ends there.
    static func anchor(of screen: NSScreen) -> CGPoint {
        OutStickyGeometry.anchor(screen: screen.frame, notchInset: screen.safeAreaInsets.top)
    }

    static func pointerScreen(at point: CGPoint? = nil) -> NSScreen? {
        let screens = NSScreen.screens
        // Two screens that report the same number (a mirrored pair) must not stop the app: the first one counts.
        let frames = Dictionary(screens.map { (id(of: $0), $0.frame) }, uniquingKeysWith: { first, _ in first })
        guard let screenID = OverlayGeometry.screenID(at: point ?? NSEvent.mouseLocation, frames: frames) else { return nil }
        return screens.first { id(of: $0) == screenID }
    }
}
