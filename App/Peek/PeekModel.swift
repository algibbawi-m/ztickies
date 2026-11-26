import AppKit
import SwiftUI
import ZtickiesCore

/// Drives the bead and the drop (DESIGN.md 4 and 5) in one peek window. Coordinates are
/// window-local points with the origin at the top-left; the window's top is the screen's top.
@MainActor @Observable
final class PeekModel {
    enum Stage: Equatable { case rest, gathering, dripping, open, retracting, handedOver }

    struct GlassShape: Equatable {
        var center: CGPoint
        var size: CGSize
        var radius: CGFloat
        var opacity: Double
    }

    let windowSize: CGSize
    let topInset: CGFloat
    let hasNotch: Bool
    /// The shelf's frame in window-local points. It fits the stickies, so it is set again before each open.
    private(set) var shelf: CGRect
    /// The stickies on the shelf, in the spread's order.
    private(set) var cards: [SpreadCard] = []
    var boardMenu: BoardMenuState?

    func replaceCards(_ cards: [SpreadCard]) {
        self.cards = cards
        scroll = 0
        openID += 1
    }
    /// "Click to spread", for the first three opens.
    private(set) var hint = false
    /// How far the minis are scrolled. The spread starts its hand-over from the same place.
    var scroll: CGFloat = 0
    /// A new number for each open, so the minis start unscrolled.
    private(set) var openID = 0

    var anchor: GlassShape
    var body: GlassShape
    /// The water at the edge, for the water-drop path: bead, swell, neck and stub. `anchor` is its plain
    /// capsule for the two older paths; the view draws one or the other.
    var liquid: Liquid
    /// The water's lean toward a carried out sticky (round 4): points sideways per point of depth, positive to the
    /// right, a shear, so the cap stays one round cap. Apart from `liquid`, so no `liquid = Theme.drop…` resets it.
    var lean: CGFloat = 0
    var liquidOpacity: Double
    var contentShown = false
    var minisRisen = false
    private(set) var stage: Stage = .rest
    private(set) var path: DropPath = .merge
    private(set) var reduced = false
    @ObservationIgnored var onFinished: (() -> Void)?
    @ObservationIgnored private var runID = 0
    @ObservationIgnored private var gatherID = 0
    @ObservationIgnored private var animating = false

    init(windowSize: CGSize, topInset: CGFloat, hasNotch: Bool, shelf: CGRect, beadShown: Bool = true) {
        self.windowSize = windowSize
        self.topInset = topInset
        self.hasNotch = hasNotch
        self.shelf = shelf
        self.beadShown = beadShown
        // The bead at rest; `beadShape` gives the same value once the model exists.
        let bead = GlassShape(center: CGPoint(x: windowSize.width / 2, y: hasNotch ? topInset + Theme.beadHeight / 2 : 0),
                              size: CGSize(width: Theme.beadWidth, height: Theme.beadHeight),
                              radius: Theme.beadHeight / 2, opacity: beadShown ? Theme.beadOpacity : 0)
        anchor = bead
        liquid = .rest(depth: hasNotch ? Theme.beadHeight : Theme.beadHeight / 2)
        liquidOpacity = bead.opacity
        body = GlassShape(center: bead.center, size: CGSize(width: Theme.meniscusHeight, height: Theme.meniscusHeight),
                          radius: Theme.meniscusHeight / 2, opacity: 0)
    }

    /// Sets what the next open shows. Only at rest: the shelf never changes size under the pointer.
    func configure(shelf: CGRect, cards: [SpreadCard], hint: Bool) {
        guard stage == .rest else { return }
        self.shelf = shelf
        self.cards = cards
        self.hint = hint
        scroll = 0
        openID += 1
    }

    private var centerX: CGFloat { windowSize.width / 2 }
    /// The edge the water hangs from: the screen's top, or the notch's bottom.
    var anchorY: CGFloat { hasNotch ? topInset : 0 }
    /// The bead's depth at rest: a 4 pt lip under a notch; elsewhere half the bead is above the screen.
    var restDepth: CGFloat { hasNotch ? Theme.beadHeight : Theme.beadHeight / 2 }
    private var restLiquid: Liquid { .rest(depth: restDepth) }
    private var restOpacity: Double { beadShown ? Theme.beadOpacity : 0 }
    /// The free drop at the moment the thread breaks, and stretched as it falls.
    private var bulbReleased: GlassShape {
        GlassShape(center: CGPoint(x: centerX, y: anchorY + Theme.dropPinched.bulbDrop),
                   size: CGSize(width: Theme.bulbDiameter, height: Theme.bulbDiameter), radius: Theme.bulbRadius, opacity: 1)
    }

    var beadShape: GlassShape {
        // Notch screens: the bead hangs just under the notch. Others: it straddles the top edge.
        GlassShape(center: CGPoint(x: centerX, y: hasNotch ? anchorY + Theme.beadHeight / 2 : 0),
                   size: CGSize(width: Theme.beadWidth, height: Theme.beadHeight),
                   radius: Theme.beadHeight / 2, opacity: beadShown ? Theme.beadOpacity : 0)
    }

    /// The bead settings (DESIGN.md 4). Hidden, the screen draws nothing at rest; the drop still grows from here.
    private(set) var beadShown: Bool

    func setBeadShown(_ shown: Bool) {
        guard shown != beadShown else { return }
        beadShown = shown
        if stage == .rest, !animating { withTransaction(Self.instant) { anchor = beadShape; liquidOpacity = restOpacity } }
    }

    private var meniscusShape: GlassShape {
        GlassShape(center: CGPoint(x: centerX, y: hasNotch ? anchorY + Theme.meniscusHeight / 2 : 0),
                   size: CGSize(width: Theme.meniscusWidth, height: Theme.meniscusHeight),
                   radius: Theme.meniscusHeight / 2, opacity: 1)
    }

    private var bulbStart: GlassShape {
        GlassShape(center: meniscusShape.center, size: CGSize(width: Theme.meniscusHeight, height: Theme.meniscusHeight),
                   radius: Theme.meniscusHeight / 2, opacity: 1)
    }

    private var bulbLanded: GlassShape {
        GlassShape(center: CGPoint(x: centerX, y: topInset + Theme.bulbFall),
                   size: CGSize(width: Theme.bulbDiameter, height: Theme.bulbDiameter), radius: Theme.bulbRadius, opacity: 1)
    }

    var panelShape: GlassShape {
        GlassShape(center: CGPoint(x: shelf.midX, y: shelf.midY), size: shelf.size, radius: Theme.peekRadius, opacity: 1)
    }

    private var hiddenBody: GlassShape {
        var shape = bulbStart
        shape.opacity = 0
        return shape
    }

    // MARK: Stages

    func setStage(_ next: Stage) {
        let previous = stage
        guard next != previous else { return }
        stage = next
        let tuning = MotionTuning.shared
        reduced = Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        switch next {
        case .rest:
            if previous == .gathering { cancelGather() } else { snapToRest() }
        case .gathering:
            gather()
        case .dripping:
            path = tuning.dropPath
            drip(gathered: previous == .gathering)
        case .open:
            if previous == .retracting { reopen() } // after a drip, the drip itself already ended here
        case .retracting:
            retract()
        case .handedOver:
            // The spread window now draws the shelf at this exact place; hide ours in the same frame.
            runID += 1
            animating = false
            withTransaction(Self.instant) {
                body = hiddenBody
                anchor = beadShape
                restLiquidNow()
                contentShown = false
                minisRisen = false
            }
        }
    }

    /// The spread's collect ended with the edge water taking the drop in. This window shows the same water
    /// from the next frame on, and lets it spring back to the bead.
    func settle(from water: Liquid) {
        guard stage == .rest, !animating else { return }
        gatherID += 1
        withTransaction(Self.instant) { liquid = water; lean = 0; liquidOpacity = 1 }
        withAnimation(Motion.peek.spring(Motion.values.stubRecoil)) { liquid = restLiquid; liquidOpacity = restOpacity }
    }

    /// A dictated sticky arrives at the top (INTEGRATIONS 2.3, "the bead brightens once"; owner's pick "Round").
    /// `opening`: it goes up by itself (its wait ended, or "Put away"), so the top opens into the half-ball as the
    /// flight starts. Released in the away zone the top is open already. At `wait`, when it lands, the top swells
    /// into the gulp and springs back to rest. The kept slip (`dictationLeave`) does not open first.
    /// The lean: opening, the top leans by `startLean` (toward the sticky) as it opens, holds it for half of
    /// `wait`, then straightens ease-in-out over the other half. Released in the zone, the lean it has goes to 0
    /// ease-in-out over `dictationDrawUp`. Either way the gulp is straight. The kept slip has no lean.
    /// Reduce Motion: shape steps only, and no lean. Opening steps to the carry shape; at landing the top steps to
    /// rest, or, from rest (the kept slip), to the carry shape for `dictationReducedFade` and then to rest.
    func answerDictation(after wait: TimeInterval = Motion.dictationLeave, opening: Bool = false, startLean: CGFloat = 0) {
        guard stage == .rest, !animating else { return }
        let reduced = Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        gatherID += 1
        let id = gatherID
        answerID = id
        if opening {
            if reduced {
                step(to: Theme.dropCarry, shape: meniscusShape, opacity: 1)
            } else {
                withAnimation(Motion.peek.easeOut(Motion.dictationAwayOpen)) {
                    anchor = meniscusShape
                    liquid = Theme.dropAway
                    lean = startLean
                    liquidOpacity = 1
                }
                // The sticky flies straight at the top, so the lean holds, then straightens as it arrives.
                if startLean != 0 {
                    afterSign(wait / 2, id: id) { [weak self] in
                        withAnimation(Motion.peek.easeInOut(wait / 2)) { self?.lean = 0 }
                    }
                }
            }
        } else if !reduced, lean != 0 {
            withAnimation(Motion.peek.easeInOut(Motion.dictationDrawUp)) { lean = 0 }
        }
        afterSign(wait, id: id) { [weak self] in
            guard let self else { return }
            if reduced {
                if self.liquid == self.restLiquid {
                    self.step(to: Theme.dropCarry, shape: self.meniscusShape, opacity: 1)
                    self.afterSign(Motion.dictationReducedFade, id: id) { [weak self] in self?.answered() }
                } else {
                    self.answered()
                }
                return
            }
            withAnimation(Motion.peek.easeOut(Motion.values.quickSwell)) {
                self.anchor = self.meniscusShape
                self.liquid = Theme.dropGulp
                if self.lean != 0 { self.lean = 0 } // the gulp is always straight
                self.liquidOpacity = 1
            }
            self.afterSign(Motion.values.quickSwell, id: id) { [weak self] in self?.answered() }
        }
    }

    /// The end of an answer: back to rest on `retract` (Reduce Motion: a step, the opacity fading). While another
    /// sticky is still carried, back to its carry sign's shape instead, on the same spring, so the rest bar never
    /// shows (and never leans) under a carry.
    private func answered() {
        answerID = -1
        let reduced = Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if let carry = carryShape(lastCarrySign) {
            if reduced {
                step(to: carry, shape: meniscusShape, opacity: 1)
            } else {
                withAnimation(Motion.peek.spring(Motion.values.retract)) {
                    anchor = meniscusShape
                    liquid = carry
                    lean = 0
                    liquidOpacity = 1
                }
            }
            return
        }
        if reduced {
            step(to: restLiquid, shape: beadShape, opacity: restOpacity)
        } else {
            withAnimation(Motion.peek.spring(Motion.values.retract)) {
                anchor = beadShape
                liquid = restLiquid
                lean = 0
                liquidOpacity = restOpacity
            }
        }
    }

    /// A dictation starts: as the out sticky's drop leaves the top, the top buds and springs back (owner's pick
    /// "Round"). Only at rest, and never while a carry sign or an answer holds the water. Reduce Motion: a step to
    /// the bud, held `dictationReducedFade`, then a step to rest.
    func dictationStarts() {
        guard stage == .rest, !animating, lastCarrySign == .rest, !answering else { return }
        gatherID += 1
        let id = gatherID
        if Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
            step(to: Theme.dropBud, shape: meniscusShape, opacity: 1)
            afterSign(Motion.dictationReducedFade, id: id) { [weak self] in
                guard let self else { return }
                self.step(to: self.restLiquid, shape: self.beadShape, opacity: self.restOpacity)
            }
            return
        }
        withAnimation(Motion.peek.easeOut(Motion.values.quickSwell)) {
            anchor = meniscusShape
            liquid = Theme.dropBud
            liquidOpacity = 1
        }
        afterSign(Motion.values.quickSwell, id: id) { [weak self] in
            guard let self else { return }
            withAnimation(Motion.peek.spring(Motion.values.stubRecoil)) {
                self.anchor = self.beadShape
                self.liquid = self.restLiquid
                self.liquidOpacity = self.restOpacity
            }
        }
    }

    /// An answer holds the water until it is back at rest: nothing else has taken it over since.
    @ObservationIgnored private var answerID = -1
    private var answering: Bool { answerID == gatherID }

    /// Reduce Motion: the shape steps with no motion, and never leans; the opacity may fade along.
    private func step(to water: Liquid, shape: GlassShape, opacity: Double) {
        withTransaction(Self.instant) {
            liquid = water
            lean = 0
            anchor = shape
        }
        withAnimation(Motion.peek.easeOut(Motion.dictationReducedFade)) { liquidOpacity = opacity }
    }

    /// `action` after `seconds`, unless something else has taken the water over since (`gatherID`). Not tied to
    /// a peek's run, so a sign never waits for ever.
    private func afterSign(_ seconds: Double, id: Int, _ action: @escaping @MainActor () -> Void) {
        let delay = Motion.peek.seconds(max(0, seconds))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.gatherID == id else { return }
            guard self.stage == .rest, !self.animating else {
                self.answerID = -1
                return
            }
            action()
        }
    }

    /// The edge water at rest, with no motion. Left alone when it is already there, so a stub that is
    /// still springing back to the bead is not cut short.
    private func restLiquidNow() {
        gatherID += 1
        if liquid != restLiquid { liquid = restLiquid }
        if lean != 0 { lean = 0 }
        if liquidOpacity != restOpacity { liquidOpacity = restOpacity }
    }

    /// The last sign `carrySign` showed, for the dictation check.
    private(set) var lastCarrySign = OutStickies.BeadSign.rest

    /// An out sticky is carried (docs/plans/2026-11-17-dictated-sticky-stays.md 5.1, 5.5; owner's pick "Round"):
    /// the top swells into the carry shape, opens into the half-ball over the away zone, closes back to the carry
    /// shape when the sticky leaves the zone, and goes back to rest when the carry ends. Only at rest: a
    /// gathering, dripping or open peek is never interrupted by a carry. Released in the zone, the answer
    /// (`answerDictation`) takes the water back to rest itself, so a rest sign during it changes nothing.
    /// Reduce Motion: the same shapes, stepped to with no motion.
    func carrySign(_ sign: OutStickies.BeadSign) {
        let before = lastCarrySign
        // Recorded whatever the stage: a rest sign that comes while the peek gathers or opens must still end the
        // carry, or `dictationStarts` would wait for a rest that never comes. The water itself is the peek's then.
        lastCarrySign = sign
        guard stage == .rest else { return }
        if answering, sign == .rest { return }
        // A spring under way (a collect's, a dictation's answer, an earlier sign) is taken over from where it is.
        gatherID += 1
        answerID = -1
        if Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
            switch sign {
            case .swollen: step(to: Theme.dropCarry, shape: meniscusShape, opacity: 1)
            case .open: step(to: Theme.dropAway, shape: meniscusShape, opacity: 1)
            case .rest: step(to: restLiquid, shape: beadShape, opacity: restOpacity)
            }
            return
        }
        let v = Motion.values
        switch sign {
        case .swollen:
            // Out of the zone again: the half-ball closes on `retract`; a carry's start swells on `dictationCarryBead`.
            let animation = before == .open ? Motion.peek.spring(v.retract) : Motion.peek.easeOut(Motion.dictationCarryBead)
            withAnimation(animation) {
                anchor = meniscusShape
                liquid = Theme.dropCarry
                liquidOpacity = 1
            }
        case .open:
            withAnimation(Motion.peek.spring(v.lift)) {
                anchor = meniscusShape
                liquid = Theme.dropAway
                liquidOpacity = 1
            }
        case .rest:
            withAnimation(Motion.peek.spring(v.retract)) {
                anchor = beadShape
                liquid = restLiquid
                lean = 0
                liquidOpacity = restOpacity
            }
        }
    }

    /// A carried out sticky moved (round 4): while the top shows the carry shape or the open half-ball, it leans
    /// toward the paper's centre (`OutStickyGeometry.topLean`) on `dictationLean`. Only the lean changes, so a
    /// shape spring under way keeps running. Reduce Motion: no lean.
    func carryLean(_ value: CGFloat) {
        // Reduce Motion: no lean, and a lean left from before it was switched on mid-carry goes.
        if Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
            if lean != 0 { withTransaction(Self.instant) { lean = 0 } }
            return
        }
        // The rest bar never leans: only the carry shape or the open half-ball does.
        guard stage == .rest, lastCarrySign != .rest, !answering, liquid != restLiquid, value != lean else { return }
        withAnimation(Motion.peek.spring(Motion.dictationLean)) { lean = value }
    }

    /// The water a carry sign shows; nil for rest.
    private func carryShape(_ sign: OutStickies.BeadSign) -> Liquid? {
        switch sign {
        case .swollen: Theme.dropCarry
        case .open: Theme.dropAway
        case .rest: nil
        }
    }

    #if DEBUG
    /// The water at the edge is at rest, straight: for the dictation check.
    var checkWaterAtRest: Bool { liquid == restLiquid && lean == 0 }
    #endif

    var isAnimating: Bool { animating }

    /// A click during the drop or retract jumps to its end first (DESIGN.md 0).
    func finishNow() {
        guard animating else { return }
        runID += 1
        withTransaction(Self.instant) {
            restLiquidNow()
            if stage == .retracting {
                body = hiddenBody
                anchor = beadShape
                contentShown = false
                minisRisen = false
            } else {
                anchor = beadShape
                body = panelShape
                contentShown = true
                minisRisen = true
            }
        }
        complete()
    }

    private func gather() {
        // Never multiplied by the motion setting (DESIGN.md 14); only the Debug film slows it.
        let delay = Motion.hoverDelay * MotionTuning.shared.filmSlowdown
        gatherID += 1
        // The peek never leans: a lean left from a carry goes with the gather.
        if lean != 0 { withAnimation(.easeOut(duration: delay)) { lean = 0 } }
        if reduced {
            withAnimation(.easeOut(duration: delay)) { anchor.opacity = 1; liquidOpacity = 1 }
        } else if delay >= Motion.values.gatherMinimum {
            withAnimation(.easeOut(duration: delay)) { anchor = meniscusShape }
            // The water drop: the bead grows heavy, then starts down and a neck forms, all inside the wait.
            let dome = delay * Motion.values.domeShare, swell = delay * Motion.values.swellShare
            withAnimation(.easeOut(duration: dome)) { liquid = Theme.dropDome; liquidOpacity = 1 }
            let gather = gatherID
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(dome))
                guard let self, self.gatherID == gather, self.stage == .gathering else { return }
                withAnimation(.easeInOut(duration: swell - dome)) { self.liquid = Theme.dropSwollen }
                try? await Task.sleep(for: .seconds(swell - dome))
                guard self.gatherID == gather, self.stage == .gathering else { return }
                withAnimation(.easeIn(duration: delay - swell)) { self.liquid = Theme.dropSagging }
            }
        }
    }

    /// The pointer left before the drop let go: surface tension pulls the water back to the bead.
    private func cancelGather() {
        gatherID += 1
        withAnimation(Motion.peek.spring(Motion.values.retract)) { anchor = beadShape }
        withAnimation(Motion.peek.spring(Motion.values.stubRecoil)) { liquid = restLiquid; liquidOpacity = restOpacity }
    }

    private func drip(gathered: Bool) {
        #if DEBUG
        FrameMeter.shared.begin("Drop, path \(MotionTuning.shared.dropPath.rawValue.prefix(1))\(reduced ? " (reduced)" : "")")
        #endif
        runID += 1
        gatherID += 1
        animating = true
        if lean != 0 { withTransaction(Self.instant) { lean = 0 } } // the peek never leans
        let run = runID
        let v = Motion.values
        if reduced {
            // The edge water goes to rest too: a carry's cap or half-ball must not stay at the top while it is open.
            withTransaction(Self.instant) {
                body = panelShape; body.opacity = 0; minisRisen = true
                liquid = restLiquid; lean = 0
            }
            withAnimation(Motion.peek.linear(v.reducedPanelIn)) {
                body.opacity = 1; contentShown = true; anchor = beadShape; liquidOpacity = restOpacity
            }
            finish(after: v.reducedPanelIn, run: run)
            return
        }
        if !gathered { withTransaction(Self.instant) { anchor = meniscusShape } }
        switch path {
        case .liquid:
            // Path B, the water drop. The neck thins to a thread; the thread breaks; the stub springs back
            // to the bead while the free drop falls, longer than wide, and flattens into the shelf.
            let pinch = gathered ? v.pinchDuration : v.quickSwell
            withAnimation(Motion.peek.easeIn(pinch)) { liquid = Theme.dropPinched; liquidOpacity = 1 }
            after(pinch, run: run) { [self] in
                withTransaction(Self.instant) { liquid = Theme.dropStub; body = bulbReleased }
                withAnimation(Motion.peek.spring(v.stubRecoil)) { liquid = restLiquid; liquidOpacity = restOpacity }
                withAnimation(Motion.peek.gravity(v.fallDuration)) { body.center = bulbLanded.center }
                withAnimation(Motion.peek.easeOut(v.fallDuration)) {
                    body.size = Theme.dropStretch
                    body.radius = Theme.dropStretch.width / 2
                }
            }
            bloom(startingAt: pinch + v.fallDuration - v.landingOverlap, run: run)
        case .merge:
            // Path A: the bulb leaves the meniscus; the container merges them into one body until they part.
            withTransaction(Self.instant) { body = bulbStart }
            withAnimation(Motion.peek.gravity(v.gravityDuration)) { body = bulbLanded }
            after(v.gravityDuration * v.neckSnapFraction, run: run) { [self] in
                withAnimation(Motion.peek.spring(v.stubRecoil)) { anchor = beadShape }
            }
            bloom(startingAt: v.gravityDuration - v.bloomOverlap, run: run)
        case .grow:
            // Path C: no drip. The gathered bead itself grows into the shelf, anchored at the top.
            withTransaction(Self.instant) { body = anchor; anchor.opacity = 0 }
            bloom(startingAt: 0, run: run)
            after(v.bloom.response, run: run) { [self] in
                withTransaction(Self.instant) { anchor = beadShape }
            }
        }
    }

    private func bloom(startingAt start: Double, run: Int) {
        let v = Motion.values
        let panel = panelShape
        after(start, run: run) { [self] in
            // A drop that lands spreads sideways first: width leads height.
            withAnimation(Motion.peek.spring(v.bloom)) {
                body.center = panel.center
                body.size.width = panel.size.width
                body.radius = panel.radius
                body.opacity = 1
            }
        }
        after(start + v.bloomLead, run: run) { [self] in
            withAnimation(Motion.peek.spring(v.bloom)) { body.size.height = panel.size.height }
        }
        after(start + v.fillDelay, run: run) { [self] in
            withAnimation(Motion.peek.easeOut(v.fillDuration)) { contentShown = true }
            minisRisen = true
        }
        finish(after: start + v.bloom.response, run: run)
    }

    private func reopen() {
        runID += 1
        animating = true
        let run = runID
        let v = Motion.values
        if reduced {
            withAnimation(Motion.peek.linear(v.reducedPanelIn)) { body = panelShape; contentShown = true }
            finish(after: v.reducedPanelIn, run: run)
            return
        }
        withAnimation(Motion.peek.spring(v.bloom)) { body = panelShape; anchor = beadShape }
        withAnimation(Motion.peek.spring(v.stubRecoil)) { liquid = restLiquid; liquidOpacity = restOpacity }
        withAnimation(Motion.peek.easeOut(v.fillDuration)) { contentShown = true }
        minisRisen = true
        finish(after: v.bloom.response, run: run)
    }

    private func retract() {
        runID += 1
        animating = true
        let run = runID
        let v = Motion.values
        if reduced {
            withAnimation(Motion.peek.linear(v.reducedRetract)) { body.opacity = 0; contentShown = false }
            after(v.reducedRetract, run: run) { [self] in
                withTransaction(Self.instant) { body = hiddenBody; minisRisen = false }
            }
            finish(after: v.reducedRetract, run: run)
            return
        }
        withAnimation(Motion.peek.easeIn(v.retractContent)) { contentShown = false }
        minisRisen = false
        withAnimation(Motion.peek.spring(v.retract)) { body = bulbLanded }
        after(v.retractShrink, run: run) { [self] in
            withAnimation(Motion.peek.easeIn(v.retractUp)) { body = bulbStart }
            // The edge water reaches down for the drop as it arrives, then springs back to the bead.
            withAnimation(Motion.peek.easeIn(v.retractUp)) { liquid = Theme.dropSwallow; liquidOpacity = 1 }
        }
        after(v.retractShrink + v.retractUp, run: run) { [self] in
            withTransaction(Self.instant) { body = hiddenBody }
            withAnimation(Motion.peek.spring(v.stubRecoil)) { liquid = restLiquid; liquidOpacity = restOpacity }
        }
        finish(after: v.retractShrink + v.retractUp, run: run)
    }

    private func snapToRest() {
        runID += 1
        animating = false
        withTransaction(Self.instant) {
            anchor = beadShape
            body = hiddenBody
            contentShown = false
            minisRisen = false
        }
        // The stub may still be springing back; its end value is already the bead.
        gatherID += 1
        if liquid != restLiquid || liquidOpacity != restOpacity {
            withTransaction(Self.instant) { liquid = restLiquid; liquidOpacity = restOpacity }
        }
    }

    private func finish(after seconds: Double, run: Int) {
        after(seconds, run: run) { [self] in complete() }
    }

    private func complete() {
        #if DEBUG
        FrameMeter.shared.end()
        #endif
        animating = false
        onFinished?()
    }

    private func after(_ seconds: Double, run: Int, _ action: @escaping @MainActor () -> Void) {
        let delay = Motion.peek.seconds(max(0, seconds))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.runID == run else { return }
            action()
        }
    }

    private static var instant: Transaction {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        return transaction
    }
}
