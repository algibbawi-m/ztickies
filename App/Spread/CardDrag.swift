import SwiftUI
import ZtickiesCore

/// One drag to rearrange (SPATIAL.md 4). The rules are in ZtickiesCore's `Rearrange`.
struct CardDrag: Equatable {
    let cardID: String
    /// The card's place before the drag.
    let from: Int
    /// What a drop would do now (SPATIAL.md 4.5): stay, slide into an open place, or trade.
    var intent: DropIntent = .stay
    /// The place of every card while this one is carried.
    var places: [Int]
    /// The places the card may take: it stays on its own side of the pinned line.
    let range: ClosedRange<Int>
    /// The pointer minus the card's centre at pick-up: the card hangs from this point.
    let grab: CGSize
    /// Where the button went down. It names this gesture.
    let press: CGPoint

    /// The open place, where the others have made room; the card's own place when none is open.
    var gap: Int {
        if case .insert(let place) = intent { return place }
        return from
    }

    /// The card ready to trade with the carried one, if any.
    var ready: Int? {
        if case .swap(let other) = intent { return other }
        return nil
    }
}

/// What a drop asks for.
enum CardDrop: Equatable {
    case exact(CGPoint)
    /// Back in its own place: only the lean changes.
    case stay
    case move(MoveTarget)
    /// Trade places with this sticky (SPATIAL.md 4.5).
    case swap(UUID)
}

/// The board as it was when the card was picked up, cut into middles and gaps (SPATIAL.md 4.5), and who may
/// trade with whom. Fixed for the whole carry, so nothing shifts under the decision.
struct DropBoard {
    let zones: DropZones
    let mayTrade: (Int, Int) -> Bool
}

/// The ghost in the carried card's old place while another card is ready to trade (SPATIAL.md 4.5).
struct TradeMark: Equatable {
    /// The card that will land here: the ghost has its colour and its lean.
    let cardID: String
    let colorIndex: Int
    let lean: NoteLean
    /// The carried card's place before the drag.
    let home: Int
}

/// Reduce Motion: the old picture of a traded card, fading out where it was while the card fades in at its
/// new place (DESIGN.md 13).
struct TradeGhost: Identifiable, Equatable {
    let card: SpreadCard
    /// In the scrolling board's coordinates.
    let centre: CGPoint
    /// Design seconds it stays whole before it fades: a Done reflow's cross-fade waits for the marked card's fade.
    var delay: Double = 0
    var id: String { card.id }
}

struct CardCarry: Equatable {
    /// The pointer, in the spread window's coordinates (top-left origin).
    var pointer: CGPoint = .zero
    /// Degrees. The card swings against its direction of travel.
    var swing: Double = 0
    var lastMovement: TimeInterval = 0
}

/// How fast the pointer moves while a card is carried, in pt/s, in any direction, lightly smoothed.
struct CarrySpeed {
    var speed: Double = 0
    var point: CGPoint = .zero
    var time: TimeInterval = 0

    @MainActor mutating func add(_ point: CGPoint, time: TimeInterval) {
        // The Debug film plays the hand slowed down with everything else: its speed is measured in design time.
        let elapsed = (time - self.time) / MotionTuning.shared.filmSlowdown
        // Two events in the same instant say nothing about speed.
        guard elapsed > 0.001 else { return }
        let now = Double(hypot(point.x - self.point.x, point.y - self.point.y)) / elapsed
        speed += (now - speed) * Motion.carrySpeedShare
        self.point = point
        self.time = time
    }
}

extension SpreadModel {
    /// The carried card's centre, in the scrolling board's coordinates.
    var carriedCentre: CGPoint {
        carriedCentre(at: carry.pointer)
    }

    private func carriedCentre(at point: CGPoint) -> CGPoint {
        guard let drag else { return .zero }
        return CGPoint(x: point.x - drag.grab.width, y: point.y + scrollOffset - drag.grab.height)
    }

    var tearOffReady: Bool { tearOffPoint(at: carry.pointer) != nil }

    private func tearOffPoint(at point: CGPoint) -> CGPoint? {
        guard drag != nil, onTearOff != nil else { return nil }
        if tearOffModifier {
            let board = CGRect(origin: .zero, size: screenSize)
            return board.contains(point) && !shoeFinal.frame.contains(point) ? point : nil
        }
        #if DEBUG
        guard DragCheck.usesLegacyGrid else { return nil }
        return dropBoard?.zones.tearOff(centre: carriedCentre(at: point), pointer: point,
                                       board: CGRect(origin: .zero, size: screenSize), toolbar: shoeFinal.frame,
                                       margin: Theme.tearOffMargin(cardWidth: layout.side), canRearrange: canRearrange)
        #else
        return nil
        #endif
    }

    /// The trade badge's place on the carried card's top edge, at its centre (owner, Nov 17; `Theme.tradeBadgePlace`),
    /// in the scrolling board's coordinates, as the card is
    /// drawn: in its own tilt, swung about the point it hangs from, and grown while lifted. The badge sits here, upright.
    var tradeBadgePoint: CGPoint {
        guard let drag, cards.indices.contains(drag.from) else { return .zero }
        let centre = carriedCentre
        func turned(_ point: CGPoint, about anchor: CGPoint, degrees: Double) -> CGPoint {
            let angle = degrees * .pi / 180, dx = point.x - anchor.x, dy = point.y - anchor.y
            return CGPoint(x: anchor.x + dx * cos(angle) - dy * sin(angle), y: anchor.y + dx * sin(angle) + dy * cos(angle))
        }
        let leading: CGFloat = NSApp.userInterfaceLayoutDirection == .rightToLeft ? 1 : -1
        let along = leading * layout.side * (0.5 - Theme.tradeBadgePlace)
        var top = turned(CGPoint(x: centre.x + along, y: centre.y - layout.side / 2), about: centre,
                         degrees: cards[drag.from].tilt)
        top = turned(top, about: CGPoint(x: centre.x + drag.grab.width, y: centre.y + drag.grab.height),
                     degrees: carry.swing)
        // Over the glass where a drop tears off, the card rises a little more (visual pass block 5).
        let scale = reduced ? 1 : Theme.carriedScale * (tearOffReady ? Theme.tearOffLiftScale : 1)
        return CGPoint(x: centre.x + (top.x - centre.x) * scale, y: centre.y + (top.y - centre.y) * scale)
    }

    /// The tear-off hint's place: the trade badge's, kept inside the screen, as the hint is wider than the badge.
    var tearBadgePoint: CGPoint {
        let point = tradeBadgePoint
        let halfWidth = Theme.tearBadgeWidth / 2 + Theme.tearBadgeScreenMargin
        let halfHeight = Theme.tradeBadgeSize / 2 + Theme.tearBadgeScreenMargin
        return CGPoint(x: min(max(point.x, halfWidth), max(halfWidth, screenSize.width - halfWidth)),
                       y: max(point.y, scrollOffset + halfHeight))
    }

    /// Where a card is drawn now: its own place, or one along while another card is carried past it.
    func place(of index: Int) -> Int {
        guard let drag, drag.places.indices.contains(index) else { return index }
        return drag.places[index]
    }

    /// The pointer moved with the button down, at least 4 pt from the press. Points are in the spread
    /// window's coordinates; `speed` is the pointer's horizontal speed in pt/s, for the swing.
    func dragChanged(cardID: String, press: CGPoint, location: CGPoint, speed: CGFloat) {
        if let cancelled = cancelledPress {
            if cancelled == press { return }
            cancelledPress = nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        if drag == nil {
            if !canRearrange, focus == nil, refusedPress != press, let onRefusedDrag {
                refusedPress = press
                onRefusedDrag()
            }
            guard canRearrange, focus == nil, !isAnimating, !collecting,
                  let index = cards.firstIndex(where: { $0.id == cardID }) else { return }
            let centre = cards[index].lean.center(in: layout.slots[index])
            landingID = nil
            travellingID = nil
            tradeLanding = false
            tradePair = []
            tradeGhosts = []
            let pinned = cards.map(\.pinned)
            drag = CardDrag(cardID: cardID, from: index, places: Array(cards.indices),
                            range: Rearrange.range(pinned: pinned, moving: [index]),
                            grab: CGSize(width: press.x - centre.x, height: press.y + scrollOffset - centre.y),
                            press: press)
            if freePlacementBoard == nil {
                dropBoard = DropBoard(zones: DropZones(slots: layout.gridSlots, middle: Motion.values.swapMiddle),
                                      mayTrade: Rearrange.sameSide(pinned: pinned))
            }
            carrySpeed = CarrySpeed(speed: 0, point: location, time: now)
            startDragTicker()
        }
        guard drag?.cardID == cardID else { return }
        let v = Motion.values
        carrySpeed.add(location, time: now)
        carry.pointer = location
        carry.lastMovement = now
        // Paper held by one point trails behind it (SPATIAL.md 4.1). Reduce Motion: no swing (4.4).
        carry.swing = reduced ? 0 : min(v.swingLimit, max(-v.swingLimit, Double(speed) * v.swingPerSpeed))
        updateIntent()
    }

    /// The card tears off over empty glass, or lands in the grid with a lean from how it was let go (SPATIAL.md 4.5).
    func dragEnded(cardID: String, releasedAt: CGPoint? = nil) {
        if cancelledPress != nil {
            cancelledPress = nil
            return
        }
        guard let drag, drag.cardID == cardID else { return }
        if let point = tearOffPoint(at: releasedAt ?? carry.pointer) {
            // Visual pass block 5: the paper lifts off the board at once. Asked while the card is still carried, so
            // its picture starts under the pointer as it is drawn; the card itself is in its place, out, with no
            // flight. If no paper was placed (the sticky could not be kept), the card goes home as after any drop.
            placedKeep = nil
            // Where the "Keep on Screen" badge is now, before the carry that places it ends.
            let badge = tearOffReady ? tearBadgePoint : nil
            onTearOff?(cardID, point)
            if placedKeep == cardID {
                placedKeep = nil
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    endCarry()
                    // Visual pass, design review: the badge fades out where it was (`TearBadgeLeavingView`), not at
                    // once and not with the paper. `finishNow()` takes it away at once.
                    if let badge {
                        tearBadgeRun += 1
                        tearBadgeLeaving = badge
                    }
                }
                if badge != nil {
                    let run = tearBadgeRun
                    let seconds = Motion.seconds(Motion.tearBadgeReleaseFade)
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(seconds))
                        guard let self, self.tearBadgeRun == run, self.tearBadgeLeaving != nil else { return }
                        self.tearBadgeLeaving = nil
                    }
                }
            } else {
                land(cardID)
                finishDrag(cards: nil)
            }
            return
        }
        if freePlacementBoard != nil {
            let point = releasedAt ?? carry.pointer
            let board = CGRect(origin: .zero, size: screenSize)
            land(cardID)
            if board.contains(point), !shoeFinal.frame.contains(point), let onDrop {
                onDrop(cardID, .exact(carriedCentre(at: point)), cards[drag.from].lean)
            } else {
                finishDrag(cards: nil)
            }
            return
        }
        let v = Motion.values
        // As if the pointer were at rest: a quick flick onto a middle still trades.
        let final = dropBoard.map {
            Rearrange.dropIntent(current: drag.intent, carried: carriedCentre, zones: $0.zones, moving: [drag.from],
                                 range: drag.range, rule: v.dropRule, mayTrade: $0.mayTrade)
        } ?? drag.intent
        let landing: Int
        switch final {
        case .stay: landing = drag.from
        case .insert(let place): landing = place
        case .swap(let other): landing = other
        }
        let lean = Rearrange.lean(carried: carriedCentre, slot: layout.slots[landing], swing: carry.swing,
                                  grab: Double(drag.grab.width / max(1, layout.side / 2)),
                                  previousTilt: cards[drag.from].tilt,
                                  swingShare: v.dropSwingShare, grabTilt: v.dropGrabTilt,
                                  loose: Preferences.loosePaper)
        var drop = CardDrop.stay
        switch final {
        case .stay:
            break
        case .swap(let other):
            if let id = UUID(uuidString: cards[other].id) { drop = .swap(id) }
        case .insert(let gap):
            // Directly after the card it was dropped behind (SPATIAL.md 4.2); at the front of its side
            // of the pinned line there is none, so directly before the next one.
            let order = Rearrange.order(count: cards.count, moving: [drag.from], gap: gap)
            if gap > drag.range.lowerBound, let id = UUID(uuidString: cards[order[gap - 1]].id) {
                drop = .move(.after(id))
            } else if gap + 1 < order.count, let id = UUID(uuidString: cards[order[gap + 1]].id) {
                drop = .move(.before(id))
            }
        }
        dragTicker?.cancel()
        if case .swap(let other) = final {
            // Both cards move in the same instant. The one that goes home stays above the others on its way,
            // and the landing mark fades as it arrives.
            travellingID = cards[other].id
            tradeLanding = tradeMark?.cardID == cards[other].id
            // Reduce Motion: the two are drawn afresh at their new places, so they cross-fade (DESIGN.md 13).
            if reduced {
                tradePair = [cardID, cards[other].id]
                tradeGhosts = [TradeGhost(card: cards[drag.from], centre: carriedCentre),
                               TradeGhost(card: cards[other], centre: cards[other].lean.center(in: layout.slots[other]))]
            }
        }
        land(cardID)
        if let onDrop {
            onDrop(cardID, drop, lean)
        } else {
            finishDrag(cards: nil)
        }
    }

    /// The drop was stored (or refused): the carried card flies the last points into its slot.
    /// `cards` is the new order; nil puts everything back.
    func finishDrag(cards: [SpreadCard]?) {
        // Reduce Motion: a trade cross-fades, 0.15 s (DESIGN.md 13); other drops change places with no travel.
        let reducedAnimation = tradePair.isEmpty ? nil : Motion.linear(Motion.values.reducedTrade)
        withAnimation(reduced ? reducedAnimation : Motion.spring(Motion.values.settle)) {
            if let cards {
                for id in tradePair { crossFading[id, default: 0] += 1 }
                replaceCards(cards)
            } else { endCarry() }
        }
    }

    /// Escape while carrying, or the spread is closing: everything goes back as it was.
    func cancelDrag() {
        guard let drag else { return }
        // The mouse button is still down: the rest of this gesture must not pick the card up again.
        cancelledPress = drag.press
        land(drag.cardID)
        withAnimation(reduced ? nil : Motion.spring(Motion.values.settle)) { endCarry() }
    }

    /// Ends the carry with no write. Called inside the animation that moves the cards to their places.
    func endCarry() {
        dragTicker?.cancel()
        dragTicker = nil
        drag = nil
        dropBoard = nil
        carry = CardCarry()
        tradeMark = nil
    }

    private func land(_ cardID: String) {
        landingID = cardID
        let settle = Motion.seconds(Motion.values.settle.response * 2)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(settle))
            guard let self, landingID == cardID, drag == nil else { return }
            landingID = nil
            travellingID = nil
            tradeLanding = false
            tradePair = []
            tradeGhosts = []
        }
    }

    /// Asks the board what a drop would do now, and shows it.
    private func updateIntent() {
        guard freePlacementBoard == nil else { return }
        guard let drag, let dropBoard else { return }
        let intent: DropIntent = if tearOffReady {
            .stay
        } else {
            Rearrange.intent(current: drag.intent, carried: carriedCentre, zones: dropBoard.zones,
                             moving: [drag.from], range: drag.range, speed: carrySpeed.speed,
                             rule: Motion.values.dropRule, mayTrade: dropBoard.mayTrade)
        }
        guard intent != drag.intent else { return }
        let places = Rearrange.places(count: cards.count, moving: [drag.from], intent: intent)
        // Reduce Motion: the others change places with no travel (SPATIAL.md 4.4).
        withAnimation(reduced ? nil : Motion.spring(Motion.values.settle)) {
            self.drag?.intent = intent
            if places != drag.places { self.drag?.places = places }
            // The landing mark shows at home while a card is ready to trade. Its fades are its own (`MarkFade`).
            if case .swap(let other) = intent {
                let card = cards[other]
                tradeMark = TradeMark(cardID: card.id, colorIndex: card.colorIndex, lean: card.lean, home: drag.from)
            } else {
                tradeMark = nil
            }
        }
    }

    private func startDragTicker() {
        dragTicker?.cancel()
        dragTicker = Task { @MainActor [weak self] in
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Motion.dragTick))
                guard let self, !Task.isCancelled, drag != nil else { return }
                let now = ProcessInfo.processInfo.systemUptime
                dragTick(elapsed: min(0.05, now - last), now: now)
                last = now
            }
        }
    }

    /// Runs while a card is carried: things that change although the pointer does not move.
    private func dragTick(elapsed: TimeInterval, now: TimeInterval) {
        let v = Motion.values
        if now - carry.lastMovement > Motion.seconds(v.swingRest) {
            if carry.swing != 0 { carry.swing = 0 }
            // The pointer has stopped: it counts as slow, so the board answers on this tick (SPATIAL.md 4.5).
            carrySpeed.speed = 0
        }
        if layout.scrolls {
            // Near the shoe or the bottom the board scrolls under the card, faster the closer it is.
            let zone = Theme.edgeScrollZone
            let top = shoeFinal.center.y + shoeFinal.size.height / 2
            let y = carry.pointer.y
            var speed = 0.0
            if y < top + zone {
                speed = -v.edgeScrollSpeed * Double(min(1, (top + zone - y) / zone))
            } else if y > screenSize.height - zone {
                speed = v.edgeScrollSpeed * Double(min(1, (y - (screenSize.height - zone)) / zone))
            }
            let limit = max(0, layout.contentHeight - layout.viewportHeight)
            let target = min(limit, max(0, scrollOffset + CGFloat(speed * elapsed)))
            if abs(target - scrollOffset) > 0.01 { scrollPosition.scrollTo(y: target) }
        }
        updateIntent()
    }
}
