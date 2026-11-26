import AppKit
import Observation
import SwiftUI
import ZtickiesCore

/// What one flight draws, in its panel's own points (top-left origin, as SwiftUI lays out).
@MainActor
@Observable
final class FlightModel {
    enum Content {
        /// The drop flying down from the bead to the sticky.
        case drop
        /// The sticky's picture flying up into the bead.
        case picture(NSImage)
    }

    var content = Content.drop
    /// The size the content is drawn at, before `scale`.
    var size = CGSize.zero
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var tilt: Double = 0
    var opacity: Double = 1
}

/// One flight: the drop from the bead down to the sticky, or the sticky up to the bead. Plain placeholders; the
/// orchestrator does the look (plan task 16).
struct FlightView: View {
    let model: FlightModel

    var body: some View {
        ZStack {
            switch model.content {
            case .drop:
                ListeningDrop(loudness: 0, heardSound: false, secondsLeft: nil, size: Theme.outDrop,
                              barWidth: Theme.outBarWidth, barGap: Theme.outBarGap, restHeights: Theme.outBarRest,
                              topHeight: Theme.outBarHigh, glyphSize: Theme.outGlyphSize,
                              glyphWeight: Theme.outGlyphWeight, ringInset: Theme.outRingInset,
                              ringWidth: Theme.outRingWidth)
            case .picture(let image):
                Image(nsImage: image)
                    .resizable()
                    .frame(width: model.size.width, height: model.size.height)
            }
        }
        .frame(width: model.size.width, height: model.size.height)
        .rotationEffect(.degrees(model.tilt))
        .scaleEffect(model.scale)
        .opacity(model.opacity)
        .position(x: model.x, y: model.y)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Makes the flight panels (docs/plans/2026-11-18-sticky-stays-step-1.md, task 9): one per flight, made on
/// demand and kept idle for the next one, so a flight does not wait for a window to be made. A flight never
/// takes a click: a press anywhere ends every flight instead (`finishAll`, DESIGN.md 0). Not used under Reduce
/// Motion: the out-sticky controller fades in place.
@MainActor
final class FlightWindowController {
    private final class Flight {
        let panel: OverlayPanel
        let hosting: NSHostingView<FlightView>
        let model: FlightModel
        var landed: (() -> Void)?
        /// The end state, set at once by `finishAll`.
        var end: (() -> Void)?
        /// Its panel is on screen at full alpha: drawn once while invisible, then shown (`begin`).
        var shown = false
        /// Raised at each use, so a late completion from an earlier use of a reused panel ends nothing.
        var run = 0

        init(panel: OverlayPanel, hosting: NSHostingView<FlightView>, model: FlightModel) {
            self.panel = panel
            self.hosting = hosting
            self.model = model
        }
    }

    private var flying: [ObjectIdentifier: Flight] = [:]
    private var idle: [Flight] = []
    #if DEBUG
    /// Flights made since launch, idle panels reused or not (the dictation check counts them).
    private(set) var checkMade = 0
    /// While the film runs, panels stay drawn but transparent; the film photographs their views.
    var filming = false
    /// Every live flight panel, shown yet or not (the dictation check reads their window flags).
    var checkPanels: [NSWindow] { flying.values.map(\.panel) }
    /// The live flight panels a person would see, for the film: not one still drawing its first frame unseen.
    var filmWindows: [NSWindow] { flying.values.filter(\.shown).map(\.panel) }
    #endif

    var isFlying: Bool { !flying.isEmpty }

    /// One use of a flight panel, so a cancel ends that flight and never a later one on the same panel.
    struct Token: Hashable {
        fileprivate let flight: ObjectIdentifier
        fileprivate let run: Int
    }

    /// The drop flies from the bead of `screen` to `dropFrame` (global points), from `Motion.dictationArriveScale`
    /// to full size: x on `dealX`, y on `dealY`, scale on `lift`. `landed` runs at the spring's logical end.
    /// The token ends this flight early (`end(_:)`).
    @discardableResult
    func flyDown(on screen: NSScreen, to dropFrame: CGRect, landed: @escaping () -> Void) -> Token {
        let anchor = ScreenResolver.anchor(of: screen)
        let start = CGRect(x: anchor.x - dropFrame.width / 2, y: anchor.y - dropFrame.height,
                           width: dropFrame.width, height: dropFrame.height)
        let frame = OutStickyGeometry.flightFrame(from: dropFrame.union(start), to: anchor, screen: screen.frame,
                                                  metrics: Theme.outStickyMetrics)
        let flight = take(frame: frame)
        let model = flight.model
        let from = Self.local(CGPoint(x: start.midX, y: start.midY), in: frame)
        let to = Self.local(CGPoint(x: dropFrame.midX, y: dropFrame.midY), in: frame)
        model.content = .drop
        model.size = dropFrame.size
        model.tilt = 0
        model.opacity = 1
        model.x = from.x
        model.y = from.y
        model.scale = CGFloat(Motion.dictationArriveScale)
        flight.end = { model.x = to.x; model.y = to.y; model.scale = 1 }
        begin(flight, landed: landed)
        withAnimation(Motion.spring(Motion.values.dealX)) { model.x = to.x }
        withAnimation(Motion.spring(Motion.values.lift)) { model.scale = 1 }
        withAnimation(Motion.spring(Motion.values.dealY), completionCriteria: .logicallyComplete) {
            model.y = to.y
        } completion: { [weak self, run = flight.run] in
            self?.land(flight, run: run)
        }
        return Token(flight: ObjectIdentifier(flight), run: flight.run)
    }

    /// A flight ends at once, with no `landed`: its sticky was cancelled before the drop arrived. Nothing if it
    /// has landed already, or its panel is flying for another use.
    func end(_ token: Token) {
        guard let flight = flying[token.flight], flight.run == token.run else { return }
        flying.removeValue(forKey: token.flight)
        flight.landed = nil
        flight.end = nil
        flight.panel.orderOut(nil)
        idle.append(flight)
    }

    /// The sticky's picture flies from `frame` (global points) up to the bead of `screen` over
    /// `Motion.dictationDrawUp`, ease-in: scale to `dictationDrawUpScale`, tilt to 0, and the last
    /// `dictationDrawUpFade` of it fades out. The picture's middle ends at the edge, at the bead.
    /// `shown` runs in the same turn as the flight's panel shows, after its first frame: the sticky's panel goes
    /// then, so the two are never on screen together, each with a shadow, and never both gone.
    func flyUp(image: NSImage, from frame: CGRect, tilt: Double, on screen: NSScreen, shown: (() -> Void)? = nil,
               landed: @escaping () -> Void) {
        let anchor = ScreenResolver.anchor(of: screen)
        let window = OutStickyGeometry.flightFrame(from: frame, to: anchor, screen: screen.frame,
                                                   metrics: Theme.outStickyMetrics)
        let flight = take(frame: window)
        let model = flight.model
        let from = Self.local(CGPoint(x: frame.midX, y: frame.midY), in: window)
        let scale = CGFloat(Motion.dictationDrawUpScale)
        let to = Self.local(anchor, in: window)
        model.content = .picture(image)
        model.size = frame.size
        model.x = from.x
        model.y = from.y
        model.scale = 1
        model.tilt = tilt
        model.opacity = 1
        flight.end = { model.x = to.x; model.y = to.y; model.scale = scale; model.tilt = 0; model.opacity = 0 }
        begin(flight, shown: shown, landed: landed)
        let fade = min(Motion.dictationDrawUpFade, Motion.dictationDrawUp)
        withAnimation(Motion.easeIn(Motion.dictationDrawUp), completionCriteria: .logicallyComplete) {
            model.x = to.x
            model.y = to.y
            model.scale = scale
            model.tilt = 0
        } completion: { [weak self, run = flight.run] in
            self?.land(flight, run: run)
        }
        withAnimation(Motion.easeIn(fade).delay(Motion.seconds(Motion.dictationDrawUp - fade))) {
            model.opacity = 0
        }
    }

    /// A press during a flight: every flight jumps to its end and calls its `landed` (DESIGN.md 0, third
    /// principle: no animation blocks input).
    func finishAll() {
        for flight in Array(flying.values) {
            var jump = Transaction()
            jump.disablesAnimations = true
            withTransaction(jump) { flight.end?() }
            land(flight)
        }
    }

    // MARK: Panels

    private func take(frame: CGRect) -> Flight {
        #if DEBUG
        checkMade += 1
        #endif
        if let flight = idle.popLast() {
            flight.panel.setFrame(frame, display: false)
            return flight
        }
        let panel = OverlayPanel(frame: frame, acceptsKeyboard: false)
        panel.title = "Ztickies Flight"
        // One level above the spread (`.statusBar`) and the menu bar, so the drop shows on its way from the bead.
        // At `.floating` the flight would pass under the menu bar and an open board.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        // `.canJoinAllSpaces`: without it the flight shows only in the Space where its panel was first made.
        // `.stationary`: without it a Space change would slide the flight away with the desktop.
        // `.ignoresCycle`: without it Command-` could cycle onto the flight.
        // `.fullScreenAuxiliary`, always: without it a dictation over a full-screen app has no flight.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        // `.none`: without it AppKit plays its own open and close animation at each order in and out, on a
        // dispatch thread of its own, over the flight's motion. While the display sleeps those animations never
        // end: each keeps its thread until the app has none left for the speech model (the dictation check, Nov 18).
        panel.animationBehavior = .none
        // For good: a flight never takes a click, so a click during it reaches the app underneath.
        panel.ignoresMouseEvents = true
        let model = FlightModel()
        let hosting = NSHostingView(rootView: FlightView(model: model))
        // A plain view holds the hosting view: with the flipped hosting view as the content view, `cacheDisplay`
        // (the film) draws the drop's shadow upside down (the stills, Nov 18).
        let container = NSView(frame: CGRect(origin: .zero, size: frame.size))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        return Flight(panel: panel, hosting: hosting, model: model)
    }

    /// The panel comes on at alpha 0, so its first frame is drawn unseen; on the next main-queue turn it shows
    /// and `shown` runs, in that one turn.
    private func begin(_ flight: Flight, shown: (() -> Void)? = nil, landed: @escaping () -> Void) {
        flight.landed = landed
        flight.run += 1
        flight.shown = false
        flying[ObjectIdentifier(flight)] = flight
        flight.panel.alphaValue = 0
        flight.panel.orderFrontRegardless()
        let run = flight.run
        DispatchQueue.main.async { [weak self] in
            guard let self, flight.run == run, flying[ObjectIdentifier(flight)] != nil else {
                shown?()
                return
            }
            flight.panel.alphaValue = 1
            #if DEBUG
            // While the film runs the panel stays transparent; the film photographs its view.
            if filming { flight.panel.alphaValue = 0 }
            #endif
            flight.shown = true
            shown?()
        }
    }

    /// Ends a flight once: from its animation's completion or from `finishAll`, whichever comes first.
    private func land(_ flight: Flight, run: Int? = nil) {
        if let run, run != flight.run { return }
        guard flying.removeValue(forKey: ObjectIdentifier(flight)) != nil else { return }
        let landed = flight.landed
        flight.landed = nil
        flight.end = nil
        flight.panel.orderOut(nil)
        idle.append(flight)
        landed?()
    }

    /// A global point (y up) in a panel's own points (top-left origin).
    private static func local(_ point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
    }
}
