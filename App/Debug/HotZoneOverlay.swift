#if DEBUG
import AppKit
import SwiftUI
import ZtickiesCore

// The hot-zone tint remains separate from the peek/spread window system.
@MainActor
private final class HotZoneDebugPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect, tint: Color, label: String) {
        // Borderless removes chrome; nonactivating prevents a diagnostic from switching apps.
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false // A transparent host is needed for the debug tint.
        backgroundColor = .clear // Avoid an opaque window fill behind SwiftUI.
        hasShadow = false // The debug rectangles must indicate their exact bounds.
        ignoresMouseEvents = true // The tint and square must never intercept menu-bar clicks.
        hidesOnDeactivate = false // Otherwise diagnostics vanish while testing another app.
        level = .statusBar // The hot strip must be visible above the menu bar.
        collectionBehavior = [
            .canJoinAllSpaces, // The hot zone is tested in every Space.
            .fullScreenAuxiliary, // Diagnostics must also appear over a full-screen app.
            .stationary, // Prevent Space-switch motion from moving the diagnostic.
            .ignoresCycle // Keep diagnostics out of the window-cycling order.
        ]
        contentView = NSHostingView(rootView: Rectangle().fill(tint).accessibilityLabel(label))
        isReleasedWhenClosed = false // The controller owns and reuses the diagnostic safely.
    }
}

@MainActor
final class HotZoneOverlay: NSObject {
    private var strips: [HotZoneDebugPanel] = []

    func showZones(_ zones: [HotZone]) {
        strips.forEach { $0.close() }
        strips = zones.map { zone in
            let panel = HotZoneDebugPanel(frame: zone.rect, tint: Theme.debugTint, label: "Hot zone")
            panel.orderFrontRegardless()
            return panel
        }
    }

    func close() {
        showZones([])
    }
}
#endif
