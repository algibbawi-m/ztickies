import AppKit
import Observation
import SwiftUI
import ZtickiesCore

/// The one listening window: a small non-activating panel at the top of the pointer's screen that draws the
/// listening drop and the dictation chips (v2 dictation plan, Claude's call 6). Made once at launch
/// and moved to the pointer's screen each time a session or a chip starts. It never becomes key, so the app
/// the person is typing in keeps the keyboard.
@MainActor
final class ListeningWindowController {
    let panel: OverlayPanel
    let model: ListeningModel
    private(set) var geometry: ListeningGeometry
    private let hosting: NSHostingView<ListeningView>
    private let cancel: () -> Void
    private let openMicrophoneSettings: () -> Void
    /// While the window may take a click, the pointer is read on this poll to let clicks through everywhere
    /// but the drop or the chip's button. No timer runs otherwise.
    private var clickPoll: Timer?

    init(model: ListeningModel, cancel: @escaping () -> Void, openMicrophoneSettings: @escaping () -> Void) {
        self.model = model
        self.cancel = cancel
        self.openMicrophoneSettings = openMicrophoneSettings
        let screen = ScreenResolver.pointerScreen() ?? NSScreen.main ?? NSScreen.screens[0]
        geometry = Self.geometry(on: screen)
        panel = OverlayPanel(frame: geometry.windowFrame, acceptsKeyboard: false)
        panel.title = "Ztickies Listening"
        // One level above the spread (`.statusBar`), so the drop shows over an open board.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        // Always over full-screen apps, whatever "Open over full-screen apps" says: a microphone that is open
        // must always show its drop. Without `.fullScreenAuxiliary` the drop would be missing in such a Space.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        // At rest every click passes through to the app underneath; see `followModel`.
        panel.ignoresMouseEvents = true
        hosting = NSHostingView(rootView: ListeningView(model: model, layout: ListeningLayout(geometry), cancel: cancel,
                                                        openMicrophoneSettings: openMicrophoneSettings))
        panel.contentView = hosting
        // Ordered in once and left there, transparent at rest: ordering a window in waits for the window server.
        panel.orderFrontRegardless()
        followModel()
    }

    /// Before a session or a chip shows: the window goes to the screen the pointer is on.
    func moveToPointerScreen() {
        guard let screen = ScreenResolver.pointerScreen() ?? NSScreen.main else { return }
        move(to: screen)
    }

    /// Only the held chip occupies this window, with room for its chrome near the screen edges.
    func moveToPointer(_ point: CGPoint) {
        guard let screen = ScreenResolver.pointerScreen(at: point) ?? NSScreen.main else { return }
        move(to: ListeningGeometry(screenFrame: screen.visibleFrame, topInset: 0,
                                  metrics: Theme.listeningMetrics, chipAt: point))
    }

    func move(to screen: NSScreen) { move(to: Self.geometry(on: screen)) }

    func moveAboveEditor(on screen: NSScreen) {
        move(to: screen)
        // The editor can have the same window level. Bring the drop forward without taking focus.
        panel.orderFrontRegardless()
    }

    private func move(to next: ListeningGeometry) {
        guard next != geometry || panel.frame != next.windowFrame else { return }
        geometry = next
        panel.setFrame(next.windowFrame, display: false)
        hosting.rootView = ListeningView(model: model, layout: ListeningLayout(next), cancel: cancel,
                                         openMicrophoneSettings: openMicrophoneSettings)
    }

    private static func geometry(on screen: NSScreen) -> ListeningGeometry {
        ListeningGeometry(screenFrame: screen.frame, topInset: ScreenResolver.topInset(of: screen), metrics: Theme.listeningMetrics)
    }

    // MARK: Clicks

    /// The drop is this window's only at the top; under the pointer an out sticky takes its clicks. A chip's
    /// button takes clicks at both.
    private var dropTakesClicks: Bool {
        model.place == .top && model.dropCancels && (model.stage == .arriving || model.stage == .listening)
    }
    private var chipHasButton: Bool { model.heldChip == nil && model.chip == .microphoneOff }

    /// Watches the model: while the drop of a menu session or a chip with a button shows, clicks are let in over
    /// those places only. At every other time the window takes no click at all.
    private func followModel() {
        let clickable = withObservationTracking {
            dropTakesClicks || chipHasButton
        } onChange: { [weak self] in
            // Called before the change; the new values are read on the next turn.
            Task { @MainActor in self?.followModel() }
        }
        if clickable { startClickPoll() } else { stopClickPoll() }
    }

    private func startClickPoll() {
        updateClickThrough()
        guard clickPoll == nil else { return }
        let timer = Timer(timeInterval: Motion.dictationInputPoll, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClickThrough() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clickPoll = timer
    }

    private func stopClickPoll() {
        clickPoll?.invalidate()
        clickPoll = nil
        panel.ignoresMouseEvents = true
    }

    private func updateClickThrough() {
        let takes = geometry.acceptsClick(at: NSEvent.mouseLocation, dropCancels: dropTakesClicks,
                                          chipHasButton: chipHasButton)
        if panel.ignoresMouseEvents == takes { panel.ignoresMouseEvents = !takes }
    }

    #if DEBUG
    /// The film photographs the window's view directly; on screen it stays transparent.
    func filmBegin(on screen: NSScreen) {
        move(to: screen)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
    }
    #endif
}
