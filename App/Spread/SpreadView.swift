import AppKit
import SwiftUI
import ZtickiesCore

/// The spread (DESIGN.md 3.2 z-order): tint and wash over the AppKit blur, then cards, then the shoe.
struct SpreadView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let model: SpreadModel
    let scale: CGFloat
    let fieldCreated: (NSTextField) -> Void
    let close: () -> Void
    var focusCard: (Int, CGPoint) -> Void = { _, _ in }
    var leaveFocus: () -> Void = {}
    var editorReady: (EditorTextView) -> Void = { _ in }
    var act: (CardAction, String) -> Void = { _, _ in }
    var newCard: () -> Void = {}
    /// The toast's Undo, whatever its kind.
    var undoToast: () -> Void = {}
    var searchChanged: (String) -> Void = { _ in }
    /// The search field's clear button, as Escape with a word typed (visual pass block 6).
    var clearSearch: () -> Void = {}
    var find: (FindAction) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var boardCommand: (BoardCommand) -> Void = { _ in }
    /// The New Board name bar's field, as SwiftUI reports it, and the bar's two answers.
    var boardNameCreated: (NSTextField) -> Void = { _ in }
    var acceptBoardName: () -> Void = {}
    var cancelBoardName: () -> Void = {}
    /// The Remind Me bar's title field, as SwiftUI reports it, and the bar's two answers.
    var reminderTitleCreated: (NSTextField) -> Void = { _ in }
    var addReminder: () -> Void = {}
    var cancelReminder: () -> Void = {}
    /// Delete now confirmation's two answers (visual pass block 4).
    var cancelDeleteDone: () -> Void = {}
    var confirmDeleteDone: () -> Void = {}

    /// The spread window's own coordinates, top-left origin: a drag is measured in these.
    static let space = "spread"

    var body: some View {
        ZStack(alignment: .topLeading) {
            BackdropLayers(model: model, glass: Surface.usesGlass(reduceTransparency: reduceTransparency))
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityLabel("Spread backdrop. Click to close.")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { close() }
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
                        .accessibilityHidden(true)
                    // Under the cards, above the backdrop: where the card ready to trade will land (SPATIAL.md 4.5).
                    if let mark = model.tradeMark, model.layout.slots.indices.contains(mark.home) {
                        LandingMark(mark: mark, slot: model.layout.slots[mark.home])
                            .id(mark.cardID)
                            .transition(MarkFade(model: model))
                    }
                    // Identity is the sticky, not its place: when the order changes, a card moves to its new slot.
                    // Reduce Motion: a traded card is drawn afresh, so it fades in at its new place.
                    ForEach(model.inDrawingOrder(model.renderedIndices).map {
                        Placed(index: $0, card: model.cards[$0], fresh: model.crossFading[model.cards[$0].id] ?? 0)
                    }) { placed in
                        let card = placed.card
                        CardFlight(model: model, card: card, index: placed.index,
                                   image: CardSnapshot.image(card, side: model.layout.side, scheme: scheme, scale: scale),
                                   focus: { point in focusCard(placed.index, point) },
                                   act: { act($0, card.id) })
                            .opacity(model.focus?.card.id == card.id ? 0 : 1)
                            // Reduce Motion: the card fades out in its slot while the editor fades in (section 13).
                            .animation(model.reduced ? Motion.linear(Motion.values.reducedFocus) : nil,
                                       value: model.focus?.card.id == card.id)
                            .transition(Leave(model: model, id: card.id, anchor: anchor(of: placed.index)))
                    }
                    // Reduce Motion: the traded cards' old pictures fade out where they were.
                    ForEach(model.tradeGhosts) { ghost in
                        TradeGhostView(ghost: ghost, side: model.layout.side,
                                       image: CardSnapshot.image(ghost.card, side: model.layout.side, scheme: scheme,
                                                                 scale: scale))
                            .zIndex(Theme.carriedZ)
                    }
                    // While a trade is ready, a badge on the carried card's top edge: the cue where the eye is. Over the
                    // glass where a drop tears off, the tear-off hint in its place (visual pass block 5); never both.
                    // A view of its own, so it stays upright through the swing and does not fly with a card at the drop.
                    if model.tearOffReady {
                        TearBadge()
                            .position(model.tearBadgePoint)
                            .zIndex(Theme.carriedZ + 1)
                            .transition(BadgeFade(model: model, tear: true))
                    } else if model.drag?.ready != nil {
                        TradeBadge()
                            .position(model.tradeBadgePoint)
                            .zIndex(Theme.carriedZ + 1)
                            .transition(BadgeFade(model: model))
                    }
                    // A tear-off let go: the badge's picture fades out where it was (visual pass, design review).
                    if let point = model.tearBadgeLeaving {
                        TearBadgeLeavingView()
                            .position(point)
                            .id(model.tearBadgeRun)
                            .zIndex(Theme.carriedZ + 1)
                    }
                }
                .frame(width: model.screenSize.width, height: model.layout.contentHeight, alignment: .topLeading)
                .id(model.deckID)
                // Reduce Motion at a board switch (visual pass block 1): the new deck fades in while the old one's
                // pictures fade out above it (`gathering`). Every other new deck comes with no animation.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            .scrollPosition(Bindable(model).scrollPosition)
            // The Remind Me bar stays under its card: the board does not scroll while it shows.
            .scrollDisabled(!model.layout.scrolls || model.collecting || model.focus != nil || model.reminder != nil)
            .allowsHitTesting(model.focus == nil)
            .accessibilityHidden(model.focus != nil)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                model.scrollOffset = offset
            }
            // A reused hosting view otherwise keeps the native scroll offset from the last opening,
            // while the new model draws the top row: the viewport stays blank until a scroll event.
            // Model identity is stable during interruptions, unlike the cards' changing deckID.
            .id(ObjectIdentifier(model))
            // Reserved for strings: above the cards, below the future Focus scrim (SPATIAL.md 8).
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            // Stickies kept on screen while the board is open (visual pass block 5): above the cards, as the paper is
            // off the board; under Focus and the toolbar. They do not scroll: the floating paper does not.
            ForEach(model.keptPapers) { paper in
                let card = model.cards.first { $0.id == paper.card.id }
                KeptPaperView(paper: paper, text: card.map { $0.text.isEmpty ? $0.title : $0.title + "\n" + $0.text }
                                  ?? paper.text,
                              shown: model.backdropShown, scale: scale) { act(.putAwayFromScreen, paper.card.id) }
            }
            if let focus = model.focus {
                FocusView(model: focus, scale: scale, leave: leaveFocus, editorReady: editorReady,
                          act: { act($0, focus.card.id) }, canDeleteDone: model.showsDone,
                          formatBarHidden: model.reminder != nil)
                    .id(ObjectIdentifier(focus))
            }
            if let leaving = model.leavingFocus {
                ZStack(alignment: .topLeading) { FocusPaper(model: leaving, scheme: scheme) }
                    .frame(width: model.screenSize.width, height: model.screenSize.height)
                    .allowsHitTesting(false)
                    .id(ObjectIdentifier(leaving))
                    .onAppear { leaving.slideAway() }
            }
            if model.cards.isEmpty, model.filtered, model.dealt, !model.collecting {
                // In the placeholder's style, where the first row of cards would be (visual pass block 6). VoiceOver
                // reads it.
                Text("No stickies match")
                    .font(.system(size: Theme.placeholderFont))
                    .foregroundStyle(Theme.needsBackdropTextProtection(model.backdropAppearance) ? .primary : .secondary)
                    .background {
                        if Theme.needsBackdropTextProtection(model.backdropAppearance) {
                            Capsule().fill(Theme.plainChromeFill)
                                .padding(.horizontal, -Theme.backdropTextHorizontalPadding)
                                .padding(.vertical, -Theme.backdropTextVerticalPadding)
                        }
                    }
                    .position(x: model.screenSize.width / 2, y: model.firstRowCentreY)
                    .allowsHitTesting(false)
            }
            // The old board's cards gathering into the shoe: over the grid, under the shoe (DESIGN.md 7.4's start state).
            ForEach(model.gathering) { flight in
                FlyingCardView(flight: flight, scale: scale)
            }
            ShoeView(model: model, fieldCreated: fieldCreated, newCard: newCard, searchChanged: searchChanged,
                     clearSearch: clearSearch, find: find,
                     openSettings: openSettings, boardCommand: boardCommand)
            // The New Board name bar, under the shoe. Its own frame-sized stack, so it grows from its own corner.
            let nameFrame = model.boardNameFrame
            ZStack(alignment: .topLeading) {
                if let draft = model.boardName {
                    BoardNameBar(draft: draft, created: boardNameCreated, accept: acceptBoardName, cancel: cancelBoardName)
                        .transition(BoardNameBar.transition(reduced: model.reduced))
                }
            }
            .frame(width: nameFrame.width, height: nameFrame.height, alignment: .topLeading)
            .offset(x: nameFrame.minX, y: nameFrame.minY)
            // Delete now confirmation (visual pass block 4), under the shoe's far edge, in its own frame-sized stack.
            let clearFrame = model.deleteDoneFrame
            ZStack(alignment: .topTrailing) {
                if let question = model.deleteDone {
                    DeleteDoneBar(question: question, cancel: cancelDeleteDone, confirm: confirmDeleteDone)
                        .transition(DeleteDoneBar.transition(reduced: model.reduced,
                                                            rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft))
                }
            }
            .frame(width: clearFrame.isNull ? 0 : clearFrame.width, height: clearFrame.isNull ? 0 : clearFrame.height,
                   alignment: .topTrailing)
            .offset(x: clearFrame.isNull ? 0 : clearFrame.minX, y: clearFrame.isNull ? 0 : clearFrame.minY)
            // The Remind Me bar (visual pass block 2): under its sticky, or over it, in its own placement; and the
            // picture of it on its way into the card's bell.
            if let form = model.reminder {
                let place = model.reminderPlace(form)
                ReminderBar(form: form, reduced: model.reduced, titleCreated: reminderTitleCreated, add: addReminder,
                            cancel: cancelReminder)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { form.height = $0 }
                    .modifier(ReminderPlacement(frame: place.frame, above: place.above, screen: model.screenSize))
                    .id(ObjectIdentifier(form))
                    .transition(ReminderBar.transition(reduced: model.reduced, above: place.above))
            }
            if let leaving = model.reminderLeaving {
                ReminderLeavingView(leaving: leaving)
                    .modifier(ReminderPlacement(frame: leaving.frame, above: leaving.above, screen: model.screenSize))
                    .id(leaving.id)
            }
            // A card moved to another board, on its way into that board's bubble: over the shoe, so it is seen arriving.
            ForEach(model.movingToBubble) { flight in
                FlyingCardView(flight: flight, scale: scale)
            }
            // A dictation's drop and hanging paper: above the cards and the toolbar, under the toast (plan R6).
            if let dictation = model.dictation {
                BoardDictationLayer(model: model, dictation: dictation)
            }
            if let toast = model.toast {
                UndoToast(kind: toast.kind, message: toast.message, undo: undoToast)
                    // Measured here, before `position` fills the board, so the frame is the capsule's own.
                    .onGeometryChange(for: CGRect.self) { [space = Self.space] proxy in
                        proxy.frame(in: .named(space))
                    } action: { frame in
                        model.toastFrame = frame
                    }
                    .position(x: model.screenSize.width / 2,
                              y: model.screenSize.height - Theme.toastBottom - Theme.toastHeight / 2)
                    .transition(.opacity)
            }
        }
        .frame(width: model.screenSize.width, height: model.screenSize.height)
        .coordinateSpace(.named(Self.space))
    }
}

/// Puts the Remind Me bar in its place. Below the sticky its top edge is fixed and it grows downward; above, its
/// bottom edge is fixed and it grows upward, so "Other…" never moves the edge next to the sticky.
private struct ReminderPlacement: ViewModifier {
    let frame: CGRect
    let above: Bool
    let screen: CGSize

    func body(content: Content) -> some View {
        if above {
            content
                .frame(width: frame.width, height: max(0, frame.maxY), alignment: .bottomLeading)
                .offset(x: frame.minX)
        } else {
            content
                .frame(width: frame.width, height: max(0, screen.height - frame.minY), alignment: .topLeading)
                .offset(x: frame.minX, y: frame.minY)
        }
    }
}

/// The bar's picture after Add: it shrinks about the card's bell, so it moves into it, and fades (ease-out). After a
/// cancel, and under Reduce Motion, it only fades. It takes no click: a click acts on what is under it at once.
private struct ReminderLeavingView: View {
    let leaving: ReminderLeaving
    @State private var gone = false

    var body: some View {
        let shrinks = leaving.target != nil && !leaving.reduced
        ReminderBar(form: leaving.form, reduced: leaving.reduced, live: false)
            .scaleEffect(gone && shrinks ? Theme.reminderBarShrinkScale : 1, anchor: leaving.anchor)
            .opacity(gone ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { withAnimation(Motion.easeOut(leaving.duration)) { gone = true } }
    }
}

extension SpreadView {
    /// Where a card's centre is, as a share of the board: a leaving card shrinks about its own centre.
    fileprivate func anchor(of index: Int) -> UnitPoint {
        let place = model.place(of: index)
        guard model.layout.slots.indices.contains(place) else { return .center }
        let slot = model.layout.slots[place]
        return UnitPoint(x: slot.midX / max(1, model.screenSize.width), y: slot.midY / max(1, model.layout.contentHeight))
    }
}

/// How a card leaves the board (DESIGN.md 7.5). A deleted card drops, shrinks and fades; a card that a search
/// hides only fades. A card that joins the board fades in.
private struct Leave: Transition {
    /// Read when the card leaves, not when it was last drawn: only then is it known why it leaves.
    let model: SpreadModel
    let id: String
    let anchor: UnitPoint

    func body(content: Content, phase: TransitionPhase) -> some View {
        let gone = phase == .didDisappear
        let deleted = model.deletedID == id
        // Moved to another board: its picture flies to the board's bubble, so the card itself goes at once.
        let moved = gone && model.movedID == id
        let drops = gone && deleted && !model.reduced
        // The toolbar's unsaved card after a cancel (plan R17): the builder's placeholder for its flight back.
        let flown = model.dictation.map { $0.flownBack && $0.noteID?.uuidString == id } ?? false
        let v = Motion.values
        content
            .scaleEffect(drops ? Theme.deleteScale : 1, anchor: anchor)
            .offset(y: drops ? Theme.deleteDrop : 0)
            .opacity(phase.isIdentity ? 1 : 0)
            .transaction(value: phase) { transaction in
                // A card that joins keeps the board's own animation; a card that leaves has its own.
                if moved {
                    transaction.animation = nil
                } else if gone {
                    transaction.animation = deleted ? Motion.easeIn(v.deleteDuration)
                        : flown ? Motion.easeIn(Motion.boardDictationFlyBack) : Motion.easeIn(v.filterFade)
                }
            }
    }
}

/// One card at its place in the order.
private struct Placed: Identifiable {
    let index: Int
    let card: SpreadCard
    /// Reduce Motion: how often this card was drawn afresh after a trade.
    var fresh = 0
    var id: String { fresh == 0 ? card.id : "\(card.id)#\(fresh)" }
}

/// The landing mark (SPATIAL.md 4.5, DESIGN.md 8.4): a ghost of the card that will land in the carried card's
/// old place, in that card's paper and lean, with the trade glyph in its centre. Paper and ink only: nothing red,
/// no glass, nothing in the top-centre of the card.
private struct LandingMark: View {
    @Environment(\.colorScheme) private var scheme
    let mark: TradeMark
    let slot: CGRect

    var body: some View {
        let side = slot.width
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius(side: side), style: .continuous)
        let paper = Theme.paper(mark.colorIndex, scheme)
        let ink = Theme.ink(scheme)
        // Increase Contrast: the edge is a 1 pt ink stroke at 40 %, and the glyph's secondary ink rises to 85 %.
        let edge = ink.opacity(Theme.increasedContrast ? Theme.contrastEdge : Theme.landingMarkEdge)
        ZStack {
            shape.fill(paper.opacity(scheme == .dark ? Theme.landingMarkPaperDark : Theme.landingMarkPaper))
            shape.strokeBorder(edge, lineWidth: Theme.increasedContrast ? Theme.contrastEdgeWidth : Theme.landingMarkEdgeWidth)
            Image(systemName: Theme.tradeGlyph)
                .font(.system(size: max(Theme.tradeGlyphMinimum, side * Theme.tradeGlyphShare), weight: .semibold))
                .foregroundStyle(ink.opacity(Theme.tradeGlyphInk))
        }
        .frame(width: side, height: side)
        .rotationEffect(.degrees(mark.lean.tiltDegrees))
        .position(mark.lean.center(in: slot))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The landing mark fades in with `fadeIn` and out with `fadeOut`. At a trade's drop it fades as the card
/// arrives, so it waits for the card's flight. Reduce Motion: 0.15 s each way (DESIGN.md 13).
private struct MarkFade: Transition {
    let model: SpreadModel

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .transaction(value: phase) { transaction in
                let v = Motion.values
                if model.reduced {
                    transaction.animation = Motion.linear(v.reducedTrade)
                } else if phase == .didDisappear {
                    let fade = Motion.easeIn(v.fadeOut)
                    transaction.animation = model.tradeLanding ? fade.delay(Motion.seconds(v.settle.response)) : fade
                } else {
                    transaction.animation = Motion.easeOut(v.fadeIn)
                }
            }
    }
}

/// The trade badge: an accent circle with the trade glyph in white, a little off the card (a third of the lifted
/// shadow). Paper-free and not red, so it does not read as a string's knot. VoiceOver: nothing new to read.
private struct TradeBadge: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let share = Theme.tradeBadgeShadowShare
        Image(systemName: Theme.tradeGlyph)
            .font(.system(size: Theme.tradeBadgeGlyph, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: Theme.tradeBadgeSize, height: Theme.tradeBadgeSize)
            .background(Circle().fill(Color.accentColor))
            .shadow(color: .black.opacity(Theme.liftedShadow(scheme) * share),
                    radius: Theme.liftedShadowBlur / 2 * share, y: Theme.liftedShadowY * share)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The tear-off hint (visual pass block 5): the trade badge's family, a capsule of its height in the accent colour
/// and its shadow, holding the out glyph and "Keep on Screen" in white. VoiceOver: nothing new to read; Keep on
/// Screen is one of the card's actions.
private struct TearBadge: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let share = Theme.tradeBadgeShadowShare
        HStack(spacing: Theme.tearBadgeGap) {
            Image(systemName: Theme.outMarkGlyph)
                .font(.system(size: Theme.tearBadgeGlyphFont, weight: .semibold))
            Text(Theme.tearBadgeText)
                .font(.system(size: Theme.tearBadgeFont, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Theme.tearBadgePadding)
        .frame(height: Theme.tradeBadgeSize)
        .background(Capsule().fill(Color.accentColor))
        .fixedSize()
        .shadow(color: .black.opacity(Theme.liftedShadow(scheme) * share),
                radius: Theme.liftedShadowBlur / 2 * share, y: Theme.liftedShadowY * share)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The badge grows in from 0.6 and fades in on its spring, and leaves the same way when the trade is no longer
/// ready. At a trade's drop it only fades, quickly, so it is gone before the two cards have travelled far.
/// Reduce Motion: a fade only. The tear-off hint comes and goes the same way; at its drop it only fades, quickly,
/// as the card's picture changes into the floating paper.
private struct BadgeFade: Transition {
    let model: SpreadModel
    var tear = false

    func body(content: Content, phase: TransitionPhase) -> some View {
        // The drop of a trade: the carry has ended and a card is on its way home. A tear-off: the carry has ended.
        let dropped = phase == .didDisappear && model.drag == nil && (tear || model.travellingID != nil)
        content
            .scaleEffect(phase.isIdentity || model.reduced || dropped ? 1 : Theme.tradeBadgeStartScale)
            .opacity(phase.isIdentity ? 1 : 0)
            .transaction(value: phase) { transaction in
                let v = Motion.values
                if tear && phase == .didDisappear && model.tearBadgeLeaving != nil {
                    // A tear-off placed its paper: `TearBadgeLeavingView` fades in this one's place.
                    transaction.animation = nil
                    return
                }
                // Visual pass, design review: a tear-off hint let go fades over `tearBadgeReleaseFade`.
                transaction.animation = dropped && tear ? Motion.linear(Motion.tearBadgeReleaseFade)
                    : model.reduced ? Motion.linear(v.reducedTrade)
                    : dropped ? Motion.linear(v.tradeBadgeDropFade) : Motion.spring(v.tradeBadge)
            }
    }
}

/// The tear-off hint at a release: it fades out where it was over `Motion.tearBadgeReleaseFade`, linear, while the
/// card's picture changes into the paper. Opacity only, so Reduce Motion is the same. It is put in place with no
/// animation and goes at once at `finishNow()`.
private struct TearBadgeLeavingView: View {
    @State private var shown = true

    var body: some View {
        TearBadge()
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(Motion.linear(Motion.tearBadgeReleaseFade)) { shown = false } }
    }
}

/// Reduce Motion: a traded card's old picture, fading out where it was (DESIGN.md 13).
private struct TradeGhostView: View {
    let ghost: TradeGhost
    let side: CGFloat
    let image: NSImage
    @State private var shown = true

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .frame(width: side + 2 * Theme.snapshotMargin, height: side + 2 * Theme.snapshotMargin)
            .rotationEffect(.degrees(ghost.card.tilt))
            .opacity(shown ? 1 : 0)
            .position(ghost.centre)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(Motion.linear(Motion.values.reducedTrade).delay(Motion.seconds(ghost.delay))) { shown = false }
            }
    }
}

/// Undo offer (DESIGN.md 7.5): a glass capsule at the bottom, the one word that acts set apart by weight.
/// A dictation on the board shows "Added to sticky · Undo" or "New sticky · Undo" the same way (plan R11).
struct UndoToast: View {
    let kind: SpreadToast.Kind
    /// The text of a plain message.
    var message: String?
    let pointed: Bool?
    let undo: () -> Void

    init(kind: SpreadToast.Kind, message: String? = nil, pointed: Bool? = nil, undo: @escaping () -> Void) {
        self.kind = kind
        self.message = message
        self.pointed = pointed
        self.undo = undo
    }

    var body: some View {
        HStack(spacing: Theme.formatBarInset) {
            switch kind {
            case .message: Text(message ?? "")
            case .markedDone: undoable("Done", label: "Undo Mark Done")
            case .restoredDone: undoable("Restored", label: "Undo restore")
            case .reminder: undoable(message ?? "Added to Reminders", label: "Undo reminder")
            case .added: undoable("Added to sticky", label: "Undo the added words")
            case .created: undoable("New sticky", label: "Undo the new sticky")
            }
        }
        .font(.system(size: Theme.placeholderFont))
        .padding(.horizontal, Theme.toastInset)
        .frame(height: Theme.toastHeight)
        .chromeSurface(Capsule())
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func undoable(_ what: String, label: String) -> some View {
        Text(what).foregroundStyle(.secondary)
        Text(verbatim: "·").foregroundStyle(.tertiary).accessibilityHidden(true)
        Button(action: undo) {
            Text("Undo")
                .fontWeight(.semibold)
                .padding(.horizontal, Theme.stickyButtonTextInset)
                .frame(minHeight: Theme.footerTarget)
                .modifier(StickyButtonHighlight(ink: .primary, pointed: pointed, restingInk: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The board and its Settings sample share the same colour layers. The board's actual blur sits under these.
struct BoardBackdropFill: View {
    @Environment(\.colorScheme) private var scheme
    let glass: Bool
    var appearance: BoardBackdropAppearance = .saved

    var body: some View {
        ZStack {
            if glass {
                Theme.backdropFrosted(scheme, appearance: appearance)
                Theme.backdrop(scheme, appearance: appearance)
            } else {
                Theme.plainBackdrop(scheme)
                Theme.backdropPlainTint(scheme, appearance: appearance)
            }
        }
    }
}

private struct BackdropLayers: View {
    @Environment(\.colorScheme) private var scheme
    let model: SpreadModel
    let glass: Bool

    var body: some View {
        let size = model.screenSize
        let shown = model.backdropShown
        let v = Motion.values
        ZStack {
            BoardBackdropFill(glass: glass, appearance: model.backdropAppearance).opacity(shown ? 1 : 0)
            // The wash, brightest at the source point (DESIGN.md 7.1): the system accent with one board, the open
            // board's tint with more (visual pass block 1). A new board's tint cross-fades in over the old one.
            ZStack {
                if let wash {
                    RadialGradient(colors: [wash.color, wash.color.opacity(0)], center: anchor, startRadius: 0,
                                   endRadius: Theme.washRadiusFactor * max(size.width, size.height))
                        .id(wash.key)
                        .transition(.opacity)
                }
            }
            .animation(Motion.easeOut(model.reduced ? v.boardWashReducedFade : v.boardWashFade), value: wash?.key)
            // Owner, Nov 13: the wash comes with the backdrop; it does not pour down or grow.
            .opacity(shown ? 1 : 0)
            .animation(shown ? Motion.easeOut(model.reduced ? v.reducedBackdrop : v.washIn)
                             : Motion.spread.easeIn(model.reduced ? v.reducedCollect : v.washOut), value: shown)
        }
        .frame(width: size.width, height: size.height)
    }

    private var anchor: UnitPoint {
        UnitPoint(x: 0.5, y: model.anchorY / max(1, model.screenSize.height))
    }

    /// The wash's colour at its centre, and what it shows, for the cross-fade; nil for none. One board: the system
    /// accent on glass, nothing on the plain backdrop, as before boards had colours. More boards: the open board's
    /// tint (Stone has none), at half strength on the plain backdrop. All boards: none.
    private var wash: (key: String, color: Color)? {
        let dark = scheme == .dark
        let coverage = glass ? Theme.backdropBlurOpacity(model.backdropAppearance) : 1
        guard let menu = model.boardMenu, menu.boards.count > 1 else {
            let strength = dark ? Theme.washDark : Theme.washLight
            return glass ? ("accent", Color.accentColor.opacity(strength * coverage)) : nil
        }
        guard let open = menu.selected, let board = menu.boards.first(where: { $0.id == open }),
              let tint = Theme.boardTint(board.color) else { return nil }
        let strength = glass ? (dark ? Theme.boardWashDark : Theme.boardWashLight)
            : (dark ? Theme.plainBoardWashDark : Theme.plainBoardWashLight)
        return (board.color.rawValue, tint.opacity(strength * coverage))
    }
}

/// One card's flight from the shoe to its slot. x is quicker than y, so each card makes an arc (7.4).
/// What VoiceOver says about a card and can do with it: its colour, whether it is pinned, its first line and
/// its place; and every action the pointer has, the moves among them (SPATIAL.md 4.3: no function is drag-only).
private struct CardVoice: ViewModifier {
    let card: SpreadCard
    let index: Int
    let count: Int
    let selected: Bool
    let isOnScreen: Bool
    let showsDone: Bool
    let focus: (CGPoint) -> Void
    let act: (CardAction) -> Void

    func body(content: Content) -> some View {
        let position = "\(index + 1) of \(count)"
        let value = isOnScreen ? "\(position), on screen" : position
        let accessibleCard = content
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { focus(CGPoint(x: 0.5, y: 0.5)) }
            .accessibilityActions {
                if card.isDone {
                    Button("Restore") { act(.restoreDone) }
                    if showsDone { Button("Delete now") { act(.deleteDone) } }
                } else {
                    Button("Mark Done") { act(.markDone) }
                    Button("Remind Me…") { act(.remind(nil)) }
                    Button(card.pinned ? "Unpin" : "Pin") { act(.togglePin) }
                    if !isOnScreen { Button(CardHover.keepOnScreenTitle) { act(.pinToScreen) } }
                    Button("Duplicate") { act(.duplicate) }
                    Button("Move earlier") { act(.move(later: false)) }
                    Button("Move later") { act(.move(later: true)) }
                }
            }
        return accessibleCard
            .accessibilityAction(named: "Share") { act(.share) }
            .accessibilityAction(named: "Export as Markdown") { act(.export(.markdown)) }
            .accessibilityAction(named: "Export as Rich Text") { act(.export(.rtf)) }
            .accessibilityLabel(card.accessibilityName)
            .accessibilityValue(value)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The ring round the card the arrow keys chose: its inner edge is 3 pt outside the paper.
private struct SelectionRing: View {
    let side: CGFloat

    var body: some View {
        let reach = Theme.selectionRingGap + Theme.selectionRingWidth
        RoundedRectangle(cornerRadius: Theme.cardRadius(side: side) + reach, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: Theme.selectionRingWidth)
            .padding(Theme.snapshotMargin - reach)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct CardFlight: View {
    @Environment(\.colorScheme) private var scheme
    let model: SpreadModel
    let card: SpreadCard
    let index: Int
    let image: NSImage
    let focus: (CGPoint) -> Void
    let act: (CardAction) -> Void
    @State private var pressed = false
    @Environment(\.displayScale) private var shadowScale

    var body: some View {
        // When the order shrinks at once (a search hides most cards), SwiftUI can ask a card that has just
        // left to draw one more time before it takes the card away. Such a card has no place: it draws nothing.
        // (A crash, "index out of range", showed this when the first search was typed.)
        if model.cards.indices.contains(index), model.cards[index].id == card.id,
           model.layout.slots.indices.contains(model.place(of: index)) {
            flight
        }
    }

    @ViewBuilder private var flight: some View {
        let drag = model.drag
        let carried = drag?.cardID == card.id
        // While another card is carried past, this one is drawn one place along, in its own lean.
        let place = model.place(of: index)
        let slot = model.layout.slots[place]
        let target = carried ? model.carriedCentre : card.lean.center(in: slot)
        // Reduce Motion: the carried card follows the pointer at its normal size, with no swing (SPATIAL.md 4.4).
        let lifted = carried && !model.reduced
        let v = Motion.values
        // The others make room one after another, the nearest to the gap first.
        let roomDelay: Double = drag.map { Motion.seconds(v.ripple) * Double(max(0, abs(place - $0.gap) - 1)) } ?? 0
        // Scroll content moves; the shoe does not. Convert its centre to content coordinates.
        let start = CGPoint(x: model.shoeFinal.center.x, y: model.shoeFinal.center.y + model.scrollOffset)
        let dx = target.x - start.x
        let dy = target.y - start.y
        let dealt = model.dealt || (!model.collecting && !model.flightIndices.contains(index))
        let travel = !model.reduced
        let lean = DealPlan.startRotation(dx: dx, screenWidth: model.screenSize.width, timing: Motion.dealTiming)
        let side = model.layout.side + 2 * Theme.snapshotMargin
        let grab = drag?.grab ?? .zero
        let hang = UnitPoint(x: 0.5 + grab.width / side, y: 0.5 + grab.height / side)
        let mark = model.mark(of: card.id)
        // The pointer is on this card, and nothing else is going on. A card that lands under a resting pointer
        // waits for the deal to end before it lifts: no card answers the pointer while the cards are in the air.
        // While a dictation runs no card answers the pointer (plan R9); the card it writes onto is raised by the
        // session instead, with no footer. Reduce Motion: no lift, the hover's edge stroke.
        let dictation = model.dictation
        let targeted = dictation.map { ($0.kind == .card || $0.kind == .toolbar) && $0.noteID?.uuidString == card.id }
            ?? false
        let hovered = mark.hovered && drag == nil && model.dealt && !model.isAnimating && model.focus == nil
            && dictation == nil
        // The card the Remind Me bar belongs to keeps the hover's lift while the bar shows (visual pass block 2).
        let reminding = model.reminder?.cardID == card.id && model.focus == nil
        let raised = (hovered || targeted || reminding) && !model.reduced
        let wordsShown = targeted && dictation?.cardWordsShown == true
        let squeezed = pressed && drag == nil && !model.reduced
        let selected = mark.selected && model.focus == nil && !model.collecting
        let isOnScreen = model.notesOut.contains(card.id)
        // Visual pass block 5: a card whose sticky is on screen is a ghost of itself; carried, it is paper again.
        // Into the ghost at once (its paper has just left); back to full paper with a short fade.
        let ghost = isOnScreen && !carried
        let ghostFade: Animation? = ghost ? nil : Motion.easeOut(Motion.outGhostFade)
        // Over the glass where a drop tears off, the carried card rises a little more. Reduce Motion: no rise, its
        // edge darkens instead.
        let tearing = carried && model.tearOffReady
        // Ready to trade (SPATIAL.md 4.5): out from under the carried card toward its home, lifted, leaning further
        // in the direction it will travel. Reduce Motion: it stays put and gets the hover's edge stroke.
        let ready = drag?.ready == index
        let readyPose = ready && !model.reduced
        let readyWay = readyDirection(home: drag?.from)
        ZStack {
            // A colour change cross-dissolves (DESIGN.md 8.2): the new paper fades in over the old.
            Image(nsImage: image)
                .resizable()
                .id(card.colorIndex)
                .transition(.opacity)
        }
            .animation(Motion.linear(v.colourChange), value: card.colorIndex)
            // The ghost of a sticky on screen: its paper and writing at reduced strength (DESIGN.md 8.4's landing mark).
            .opacity(ghost ? (scheme == .dark ? Theme.outGhostPaperDark : Theme.outGhostPaper) : 1)
            .animation(ghostFade, value: ghost)
            .frame(width: side, height: side)
            .background {
                // Keep the ghost's contrast against its paper independent of a fully clear desktop.
                if ghost && Theme.needsBackdropTextProtection(model.backdropAppearance) {
                    RoundedRectangle(cornerRadius: Theme.cardRadius(side: side), style: .continuous)
                        .fill(Theme.backdropPaper(scheme))
                        .padding(Theme.snapshotMargin)
                }
            }
            // The lifted shadow (DESIGN.md 8.1), under a carried card and a hovered one. Not under a ghost: it would
            // show through its paper. Deeper while a drop would tear the card off.
            .background {
                ZStack {
                    if (lifted || raised || readyPose) && !ghost {
                        let reach = model.layout.side + 2 * Theme.liftShadowMargin
                        Image(nsImage: CardSnapshot.liftShadow(side: model.layout.side, scheme: scheme, scale: shadowScale))
                            .resizable()
                            .frame(width: reach, height: reach)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .animation(model.reduced ? nil : Motion.spring(v.lift), value: lifted || raised || readyPose)
                ZStack {
                    if tearing && !model.reduced {
                        let reach = model.layout.side + 2 * Theme.liftShadowMargin
                        Image(nsImage: CardSnapshot.liftShadow(side: model.layout.side, scheme: scheme, scale: shadowScale))
                            .resizable()
                            .frame(width: reach, height: reach)
                            .opacity(Theme.tearOffShadowBoost)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .animation(Motion.spring(Motion.tearOffLift), value: tearing)
            }
            .overlay {
                ZStack {
                    if ghost {
                        RoundedRectangle(cornerRadius: Theme.cardRadius(side: model.layout.side), style: .continuous)
                            .strokeBorder(Theme.ink(scheme).opacity(Theme.outGhostEdge), lineWidth: Theme.outGhostEdgeWidth)
                            .padding(Theme.snapshotMargin)
                            .transition(.opacity)
                    } else if tearing && model.reduced {
                        RoundedRectangle(cornerRadius: Theme.cardRadius(side: model.layout.side), style: .continuous)
                            .strokeBorder(Theme.ink(scheme).opacity(Theme.reducedHoverEdge),
                                          lineWidth: Theme.reducedHoverEdgeWidth)
                            .padding(Theme.snapshotMargin)
                            .transition(.opacity)
                    }
                }
                .animation(ghost ? ghostFade : Motion.linear(v.reducedTrade), value: ghost)
                .animation(Motion.linear(v.reducedTrade), value: tearing && model.reduced)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            // The session's live words, on this card alone, over its picture (plan R7). Inside the flight, so they
            // turn and lift with the card.
            .overlay {
                ZStack {
                    if wordsShown, let dictation {
                        BoardCardWords(card: card, dictation: dictation, side: model.layout.side)
                            .transition(.opacity)
                    }
                }
                .animation(BoardCardWords.fade(dictation, reduced: model.reduced), value: wordsShown)
                .padding(Theme.snapshotMargin)
            }
            .overlay {
                CardHover(model: model, card: card, side: model.layout.side, hovered: hovered, act: act,
                          targeted: targeted || reminding)
                    .padding(Theme.snapshotMargin)
            }
            // The out glyph (visual pass block 5): in the top-trailing corner with the pin and the bell, at their size,
            // inset and ink, and left of them when they show; the title starts in the leading corner. It goes with the
            // ghost's fade when the sticky is put away.
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if isOnScreen {
                        Image(systemName: Theme.outMarkGlyph)
                            .font(.system(size: Theme.pinGlyph))
                            .foregroundStyle(Theme.ink(scheme).opacity(Theme.secondaryInk))
                            .transition(.opacity)
                    }
                }
                .animation(isOnScreen ? nil : Motion.easeOut(Motion.outGhostFade), value: isOnScreen)
                .padding(.top, Theme.snapshotMargin + Theme.pinInset)
                // `cornerMarkGap` of ink past the bell or the pin (visual pass, design review).
                .padding(.trailing, Theme.snapshotMargin + Theme.pinInset
                                    + Theme.cornerMarkOffsets(pinned: card.pinned, bell: card.reminderDate != nil).out)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                // The bell, as heavy as the pin beside it (visual pass block 2). Just after Add it waits for the bar to
                // arrive, then fades in and pulses once. Reduce Motion: it fades in as the bar fades out, no pulse.
                let bellShown = card.reminderDate != nil && model.reminderLeaving?.bellCardID != card.id
                ZStack {
                    if bellShown {
                        Image(systemName: Theme.reminderCardGlyph)
                            .font(.system(size: Theme.pinGlyph))
                            .foregroundStyle(Theme.ink(scheme).opacity(Theme.secondaryInk))
                            .transition(.opacity)
                    }
                }
                .animation(Motion.easeOut(Motion.reminderBellFade), value: bellShown)
                .phaseAnimator([1, Theme.reminderBellPulseScale], trigger: model.reminderPulses[card.id] ?? 0) { bell, scale in
                    bell.scaleEffect(scale)
                } animation: { _ in
                    Motion.spring(Motion.reminderBellPulse)
                }
                .padding(.top, Theme.snapshotMargin + Theme.pinInset)
                // `cornerMarkGap` of ink past the pin (visual pass, design review).
                .padding(.trailing, Theme.snapshotMargin + Theme.pinInset
                                    + Theme.cornerMarkOffsets(pinned: card.pinned, bell: true).bell)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            // The keyboard's choice (DESIGN.md 7.5): an accent ring outside the paper, on the same curve.
            .overlay {
                if selected { SelectionRing(side: model.layout.side) }
            }
            .overlay {
                if ready && model.reduced {
                    RoundedRectangle(cornerRadius: Theme.cardRadius(side: model.layout.side), style: .continuous)
                        .strokeBorder(Theme.ink(scheme).opacity(Theme.reducedHoverEdge), lineWidth: Theme.reducedHoverEdgeWidth)
                        .padding(Theme.snapshotMargin)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            // Where a search match comes from (visual pass block 6): the board's tag at the bottom-leading corner, its
            // circle on the centre line of the hover foot's row, so nothing moves when the foot appears; the foot's
            // leading words give way to it. A done match's tag follows the tick, on the tick's centre line; while the
            // foot's paper covers the picture's tick, the same tick is drawn again here, in the same place.
            .overlay(alignment: .bottomLeading) {
                if let board = card.boardName {
                    let side = model.layout.side
                    let tickGap = Theme.doneCardNameGap
                    ZStack(alignment: .bottomLeading) {
                        if card.isDone {
                            Image(systemName: Theme.doneCardGlyph)
                                .font(.system(size: Theme.pinGlyph))
                                .foregroundStyle(Theme.ink(scheme).opacity(Theme.secondaryInk))
                                .opacity(hovered ? 1 : 0)
                                .overlay(alignment: .trailing) {
                                    BoardTag(name: board, side: side, scheme: scheme)
                                        .alignmentGuide(.trailing) { $0[.leading] - tickGap }
                                }
                                .padding(Theme.pinInset)
                        } else {
                            BoardTag(name: board, side: side, scheme: scheme)
                                .frame(height: Theme.footerHeight)
                                .padding(.leading, Theme.cardPadding(side: side))
                                // Give the leading action the foot when the pointer is on this card.
                                .offset(y: hovered && !isOnScreen ? -Theme.footerHeight : 0)
                        }
                    }
                    .padding(Theme.snapshotMargin)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .animation(Motion.linear(v.reducedTrade), value: ready && model.reduced)
            // Hover: the card comes 3 pt up off the board (7.5). Press: it gives a little.
            .scaleEffect(squeezed ? Theme.pressScale : (raised ? Theme.hoverScale : 1))
            .offset(y: raised ? -Theme.hoverRise : 0)
            .animation(Motion.spring(v.lift), value: raised)
            .animation(Motion.easeOut(v.press), value: squeezed)
            .contentShape(Rectangle().inset(by: Theme.snapshotMargin))
            .onTapGesture { location in
                guard model.drag == nil else { return }
                let side = model.layout.side
                focus(CGPoint(x: min(1, max(0, (location.x - Theme.snapshotMargin) / side)),
                              y: min(1, max(0, (location.y - Theme.snapshotMargin) / side))))
            }
            .contextMenu {
                if card.isDone {
                    Button("Restore") { act(.restoreDone) }
                    if model.showsDone { Button("Delete now", role: .destructive) { act(.deleteDone) } }
                } else {
                    Button("Mark Done") { act(.markDone) }
                    Button("Remind Me…") { act(.remind(nil)) }
                    Button(card.pinned ? "Unpin" : "Pin") { act(.togglePin) }
                    Button("Keep on Screen") { act(.keepOnScreen) }
                    Button("Duplicate") { act(.duplicate) }
                    if let otherBoards = model.boardMenu?.boards.filter({ $0.id != card.boardID }), !otherBoards.isEmpty {
                        Menu("Move to") {
                            ForEach(otherBoards) { board in
                                Button(board.name) { act(.moveToBoard(board.id)) }
                            }
                        }
                    }
                    // Gone while Sticky colours shows one colour or random ones: a choice there would not show.
                    if model.colourPicking {
                        Menu("Colour") {
                            ForEach(Array(NoteColor.allCases.enumerated()), id: \.offset) { index, color in
                                Button { act(.color(color)) } label: {
                                    if index == card.colorIndex { Label(Theme.paperNames[index], systemImage: "checkmark") }
                                    else { Text(Theme.paperNames[index]) }
                                }
                            }
                        }
                    }
                }
                Button("Copy") { act(.copy) }
                Button("Share…") { act(.share) }
                Menu("Export") {
                    Button("As Markdown…") { act(.export(.markdown)) }
                    Button("As Rich Text…") { act(.export(.rtf)) }
                }
            }
            // A press becomes a drag after 4 pt; under that it is still a click (SPATIAL.md 4.1).
            .gesture(DragGesture(minimumDistance: Theme.dragThreshold, coordinateSpace: .named(SpreadView.space))
                .onChanged { value in
                    model.dragChanged(cardID: card.id, press: value.startLocation, location: value.location,
                                      speed: value.velocity.width)
                }
                .onEnded { value in model.dragEnded(cardID: card.id, releasedAt: value.location) })
            // The press itself, for the squeeze. It is the outermost gesture and simultaneous, so it only watches:
            // placed under the click it would win every press, and no click would open a sticky.
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressed { pressed = true } }
                .onEnded { _ in pressed = false })
            .modifier(CardVoice(card: card, index: index, count: model.cards.count, selected: selected, isOnScreen: isOnScreen,
                                showsDone: model.showsDone,
                                focus: focus, act: act))
            // Each property gets its own animation: the nearest `.animation(_:value:)` wins for what it wraps.
            // (The scoped `.animation(_:body:)` form left the offsets unanimated: the motion film showed
            // cards appearing at their slots instead of flying from the shoe.)
            .rotationEffect(.degrees(travel && !dealt ? lean : card.tilt))
            .animation(animation(\.dealSpin), value: dealt)
            // The carried card swings about the point it hangs from.
            .rotationEffect(.degrees(carried ? model.carry.swing : 0), anchor: hang)
            .animation(model.reduced ? nil : Motion.spring(carried ? v.carrySwing : v.settle),
                       value: carried ? model.carry.swing : 0)
            .scaleEffect(travel && !dealt ? v.dealStartScale : (lifted ? Theme.carriedScale : 1))
            .animation(animation(\.dealScale), value: dealt)
            // Comes off the board on `lift`; scale and shadow return with the drop, on `settle`.
            .animation(model.reduced ? nil : Motion.spring(lifted ? v.lift : v.settle), value: lifted)
            // A little higher over the glass where a drop tears off (visual pass block 5), and back over the grid.
            .scaleEffect(tearing && !model.reduced ? Theme.tearOffLiftScale : 1)
            .animation(model.reduced ? nil : Motion.spring(Motion.tearOffLift), value: tearing)
            // Ready to trade: on `lift`. At the drop it lets go on `settle`, while it flies home.
            .rotationEffect(.degrees(readyPose ? v.readyLean * readyWay.lean : 0))
            .scaleEffect(readyPose ? v.readyScale : 1)
            .offset(readyPose ? CGSize(width: readyWay.shift.dx * model.layout.side * v.readyShift,
                                       height: readyWay.shift.dy * model.layout.side * v.readyShift) : .zero)
            .animation(Motion.spring(readyPose ? v.lift : v.settle), value: readyPose)
            .opacity(dealt ? 1 : 0)
            .animation(opacityAnimation, value: dealt)
            .offset(y: travel && !dealt ? 0 : dy)
            .animation(animation(\.dealY), value: dealt)
            .offset(x: travel && !dealt ? 0 : dx)
            .animation(animation(\.dealX), value: dealt)
            .transaction { transaction in
                if carried {
                    // The carried card stays under the pointer exactly, with no lag.
                    transaction.animation = nil
                } else if drag != nil, let animation = transaction.animation {
                    transaction.animation = animation.delay(roomDelay)
                } else if model.rippling, let animation = transaction.animation {
                    // "Straighten all": one card after another, 0.01 s apart (SPATIAL.md 4).
                    let first = model.flightIndices.first ?? 0
                    transaction.animation = animation.delay(Motion.seconds(v.ripple) * Double(max(0, index - first)))
                }
            }
            .position(start)
            // In front of the cards at rest while something happens to this one (`CardDepth`). The card the pointer,
            // a dictation or the Remind Me bar is on comes in front of the stickies that cover it: its lift alone
            // would leave it under them. Nothing saved changes, and it is not a motion, so Reduce Motion keeps it.
            .zIndex({
                switch CardDepth.of(carried: carried || model.landingID == card.id,
                                    trading: ready || model.travellingID == card.id,
                                    pointed: (hovered || targeted || reminding) && !model.isAnimating) {
                case .carried: Theme.carriedZ
                case .trading: Theme.readyZ
                case .pointed: Theme.pointedZ
                case .resting: model.isAnimating ? Double(index) : 0
                }
            }())
    }

    /// Which way the card ready to trade goes: a unit step from its slot toward the carried card's home, and
    /// +1 to lean clockwise (home to the right), -1 anticlockwise. Straight above or below, it leans further the
    /// way it already leans.
    private func readyDirection(home: Int?) -> (shift: CGVector, lean: Double) {
        let slots = model.layout.slots
        guard let home, slots.indices.contains(home), slots.indices.contains(index) else { return (CGVector(), 0) }
        let dx = slots[home].midX - slots[index].midX, dy = slots[home].midY - slots[index].midY
        let length = max(1, hypot(dx, dy))
        let lean: Double = abs(dx) > 0.5 ? (dx > 0 ? 1 : -1) : (card.tilt < 0 ? -1 : 1)
        return (CGVector(dx: dx / length, dy: dy / length), lean)
    }

    private func animation(_ token: KeyPath<MotionValues, SpringToken>) -> Animation? {
        let v = Motion.values
        if !model.flightIndices.contains(index) { return nil }
        if model.reduced { return nil }
        if model.collecting {
            return Motion.spread.easeIn(v.collectDuration).delay(delay(model.collectDelays))
        }
        return Motion.spread.spring(v[keyPath: token]).delay(delay(model.departures))
    }

    private var opacityAnimation: Animation {
        let v = Motion.values
        if model.reduced {
            return Motion.spread.linear(model.collecting ? v.reducedCollect : v.reducedDeal)
        }
        if model.collecting {
            return Motion.spread.linear(v.collectFadeTail)
                .delay(delay(model.collectDelays) + Motion.spread.seconds(v.collectDuration - v.collectFadeTail))
        }
        return Motion.spread.linear(v.dealOpacity).delay(delay(model.departures))
    }

    private func delay(_ list: [Double]) -> Double { index < list.count ? list[index] : 0 }
}
