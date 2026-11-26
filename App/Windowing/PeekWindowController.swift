import AppKit
import SwiftUI
import ZtickiesCore

@MainActor
final class PeekWindowController {
    let panel: OverlayPanel
    private(set) var geometry: OverlayGeometry
    let model: PeekModel
    private let hotZone: CGRect
    private let screenFrame: CGRect
    private let topInset: CGFloat
    private let hasNotch: Bool
    private var acceptsClicks = false
    var onOpenSpread: ((SpreadOpening?) -> Void)?
    var onFinished: (() -> Void)?
    var onBoardCommand: ((BoardCommand) -> Void)?
    var onBoardMenuTracking: ((Bool) -> Void)?

    init(screen: NSScreen, hotZone: CGRect) {
        self.hotZone = hotZone
        screenFrame = screen.frame
        topInset = ScreenResolver.topInset(of: screen)
        hasNotch = screen.safeAreaInsets.top > 0
        geometry = OverlayGeometry(screenFrame: screenFrame, topInset: topInset, hasNotch: hasNotch,
                                   metrics: Theme.overlayMetrics(minis: 0, hint: false))
        let window = geometry.windowFrame
        let shelf = Self.local(geometry.peekFrame, in: window)
        model = PeekModel(windowSize: window.size, topInset: topInset, hasNotch: hasNotch, shelf: shelf,
                          beadShown: Preferences.showsBead(hasNotch: hasNotch))
        panel = OverlayPanel(frame: window, acceptsKeyboard: false)
        panel.title = "Ztickies Peek"
        panel.ignoresMouseEvents = true // At rest the bead and empty frame must pass through every click.
        // A click during the drop first finishes it, then opens the spread (DESIGN.md 0).
        panel.onInput = { [weak self] _ in self?.model.finishNow() }
        model.onFinished = { [weak self] in self?.onFinished?() }
        panel.contentView = NSHostingView(rootView: PeekView(
            model: model, triggerFrame: Self.local(geometry.triggerClickFrame(hotZone: hotZone), in: window),
            boardCommand: { [weak self] in self?.onBoardCommand?($0) },
            boardMenuTracking: { [weak self] in self?.onBoardMenuTracking?($0) },
            openSpread: { [weak self] in self?.onOpenSpread?($0) }))
        panel.orderFrontRegardless()
    }

    /// Sets what the next open shows: the stickies, and a shelf wide enough for them (DESIGN.md 6).
    /// Only at rest; the trigger strip above the shelf does not depend on the shelf's size.
    func configure(cards: [SpreadCard], hint: Bool, board: BoardMenuState? = nil) {
        guard model.stage == .rest else { return }
        model.boardMenu = board
        geometry = OverlayGeometry(screenFrame: screenFrame, topInset: topInset, hasNotch: hasNotch,
                                   metrics: Theme.overlayMetrics(minis: cards.count, hint: hint, showsBoard: board?.showsPeekBubbles == true))
        model.configure(shelf: Self.local(geometry.peekFrame, in: geometry.windowFrame), cards: cards, hint: hint)
    }

    /// The shelf in screen-local points with a top-left origin, for the hand-over to the spread window.
    var shelfInScreen: CGRect {
        let peek = geometry.peekFrame
        return CGRect(x: peek.minX - screenFrame.minX, y: screenFrame.maxY - peek.maxY, width: peek.width, height: peek.height)
    }

    var showsShelf: Bool { [.dripping, .open, .retracting].contains(model.stage) }

    func setStage(_ stage: PeekModel.Stage, pointer: CGPoint) {
        model.setStage(stage)
        acceptsClicks = [.dripping, .open, .retracting].contains(stage)
        panel.ignoresMouseEvents = !geometry.acceptsPeekClick(at: pointer, hotZone: hotZone, isOpen: acceptsClicks)
    }

    func trackPointer(_ point: CGPoint) {
        // The owner's Nov 12 rule adds the trigger while open; at rest every click still passes through.
        panel.ignoresMouseEvents = !geometry.acceptsPeekClick(at: point, hotZone: hotZone, isOpen: acceptsClicks)
    }

    /// The bead and full-screen settings changed.
    func followSettings() {
        model.setBeadShown(Preferences.showsBead(hasNotch: hasNotch))
        panel.followSettings()
    }

    /// Hidden while the spread is up on this screen. By alpha, not by taking the window out: ordering a
    /// window waits for the window server, and this runs in the turn that starts the deal (measured at the
    /// final review: 1 to 67 ms, the largest stall of the opening). At rest the window passes every click through.
    func setHidden(_ hidden: Bool) {
        panel.alphaValue = hidden ? 0 : 1
    }

    private static func local(_ rect: CGRect, in window: CGRect) -> CGRect {
        CGRect(x: rect.minX - window.minX, y: window.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
