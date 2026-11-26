import AppKit
import SwiftUI
import ZtickiesCore

/// The 4-second toast at the bottom (DESIGN.md 7.5; plan R11): "Done · Undo", "Added to sticky · Undo",
/// "New sticky · Undo", or a plain message.
struct SpreadToast: Equatable {
    enum Kind: Equatable {
        case markedDone, restoredDone
        case reminder
        /// A dictation's words went onto the end of a sticky; Undo puts its old text back.
        case added
        /// A dictation made a new sticky; Undo moves it to Done.
        case created
        /// A plain message, with no Undo.
        case message
    }

    let id: Int
    var kind: Kind
    /// The sticky the toast's Undo acts on: the one completed, added to or made. Nil for a plain message.
    var noteID: UUID?
    var message: String?
}

/// What the board shows of one dictation while it runs (plan `docs/plans/2026-11-18-open-board-pointer-plan.md`,
/// R6, R7 and R24). The board sets it from the effects its `BoardDictation` returns; the drop, the hanging paper
/// and the card's live words are drawn from it. `SpreadModel.dictation` is nil when no session runs.
@MainActor @Observable
final class BoardDictationModel {
    let kind: BoardDictation.Kind
    /// The sticky whose card the words go onto (the card kind), or the one open in Focus (the caret kind). In the
    /// toolbar case, the new card's sticky once the board has made its draft (nil until then).
    var noteID: UUID?
    /// The pointer at the hold, in board coordinates (top-left, y down): where the drop hangs on the glass.
    let tip: CGPoint
    /// The live words, from the same `ListeningModel` the listening views read. Set by whoever starts the session;
    /// nil draws no words.
    var session: ListeningModel?
    /// On a card, or the toolbar's new card: the centre of its top edge as the session draws it (its tilt and the
    /// session's lift), in board coordinates. Set by the board at the hold; the scroll cannot change in a session.
    var edgeCentre: CGPoint?
    /// On the glass: where the hanging paper sits. Set by the board at the hold.
    var paper: BoardPaperGeometry?
    /// At the caret: the Focus whose editor takes the words. Set by the board at the hold; the drop sits on its
    /// editor's top edge and follows it as the words make it taller. Weak: a Focus that has ended shows no drop.
    weak var focus: FocusModel?
    /// The hanging paper's height as its words need it, measured by the view; the geometry holds it between one
    /// line and the card side.
    var paperHeight: CGFloat = 0

    /// Where the drop's centre is, in board coordinates (plan R6): on the centre of the card's top edge, or of the
    /// hanging paper's top edge on the glass, or of the Focus editor's top edge at the caret. Nil while there is
    /// nothing to wear it (the toolbar case before the board has made its card, a Focus that has ended).
    var dropCenter: CGPoint? {
        if kind == .caret { return focus?.dictationDropCentre }
        if let paper {
            let drop = paper.drop(height: paperHeight)
            return CGPoint(x: drop.midX, y: drop.midY)
        }
        return edgeCentre
    }

    /// The drop is in the picture: until it has shrunk away.
    var dropShown: Bool { dropCenter != nil && !dropGone }
    /// Nothing was saved and the drop has gone: the words go with it.
    private var leftUnsaved: Bool { dropGone && !ticked }
    /// The hanging paper is in the picture: from the hold until it becomes a card, or goes with the drop.
    var paperShown: Bool { kind == .glass && paper != nil && !slid && !leftUnsaved }
    /// The card's live words are in the picture: from the hold until the text is back at the top of its note,
    /// the words faded on a cancel, the toolbar's card flew back, or they went with the drop.
    var cardWordsShown: Bool {
        (kind == .card || kind == .toolbar) && noteID != nil && !backAtTop && !wordsFaded && !flownBack && !leftUnsaved
    }
    /// The bars became a tick, and every word is dark: the words are saved.
    var ticked = false
    /// The drop has shrunk away.
    var dropGone = false
    /// The card's text has gone back to the top of its note.
    var backAtTop = false
    /// The hanging paper became a card and slid into its place.
    var slid = false
    /// The words added during the hold have faded (a cancel).
    var wordsFaded = false
    /// The toolbar's unsaved card flew back into the toolbar.
    var flownBack = false
    /// The save failed: the words stay where they are for the keep time, with no tick.
    var kept = false

    init(kind: BoardDictation.Kind, noteID: UUID?, tip: CGPoint) {
        self.kind = kind
        self.noteID = noteID
        self.tip = tip
    }
}

/// What one card alone needs to know: the pointer is on it, or the arrow keys chose it. A card reads only its
/// own mark, so a hover or a key press draws two cards again (the old one and the new one), not the whole
/// board. Read from the model itself, one change drew all 35 cards again: 15 to 25 ms, a visible stall.
@MainActor @Observable
final class CardMark {
    var hovered = false
    var selected = false
}

/// Drives the spread's motion (DESIGN.md 7). Every transition can be cut short by `finishNow()`
/// and reversed from any frame, because SwiftUI springs retarget from where they are.
@MainActor @Observable
final class SpreadModel {
    enum Source: Equatable {
        /// The peek shelf's frame in screen-local points, top-left origin, and how far its minis were scrolled.
        case peek(CGRect, scroll: CGFloat)
        case shortcut
    }

    struct ShoeShape: Equatable {
        var center: CGPoint
        var size: CGSize
        var radius: CGFloat
        var opacity: Double

        var frame: CGRect {
            CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                   width: size.width, height: size.height)
        }
    }

    /// `switching`: another board's cards are gathered and dealt while the spread stays open (visual pass block 1).
    enum Direction { case none, opening, collecting, switching }

    let screenSize: CGSize
    let topInset: CGFloat
    let anchorY: CGFloat
    /// The bead the collect ends at: 0 when this screen's bead is switched off.
    private let beadOpacity: Double
    let hasNotch: Bool
    let restDepth: CGFloat
    /// The water-drop path (DESIGN.md 5, Path B). The two older paths move a plain bulb.
    private let usesLiquid: Bool
    private(set) var layout: SpreadLayout
    private(set) var cards: [SpreadCard]
    var freePlacementBoard: UUID?
    var tearOffModifier = false

    func inDrawingOrder(_ indices: [Int]) -> [Int] {
        guard cards.contains(where: { $0.boardPosition != nil }) else { return indices }
        return indices.sorted {
            let left = cards[$0].boardPosition?.layer ?? 0, right = cards[$1].boardPosition?.layer ?? 0
            return left == right ? $0 < $1 : left < right
        }
    }
    var notesOut: Set<String> = [] {
        // A sticky put away or deleted: its picture on the board goes with it, at once.
        didSet {
            guard keptPapers.contains(where: { !notesOut.contains($0.card.id) }) else { return }
            keptPapers.removeAll { !notesOut.contains($0.card.id) }
        }
    }
    /// Visual pass block 5: the pictures of stickies kept on screen while this board is open (`KeptPaper`).
    var keptPapers: [KeptPaper] = []
    /// Keep on Screen asks for a picture; the floating paper's place, when it is known, makes it (`keptPaperPlaced`).
    @ObservationIgnored var keepRequest: KeepRequest?
    /// The card whose request was met by the last placement: a tear-off then needs no flight home.
    @ObservationIgnored var placedKeep: String?
    @ObservationIgnored var keptPaperRun = 0
    private(set) var leans: [NoteLean]
    /// The stickies as the peek shelf showed them, for the hand-over. A new sticky made by the peek's +
    /// is not among them.
    let shelfCards: [SpreadCard]
    let source: Source
    let reduced: Bool

    var focus: FocusModel?
    /// Ctrl-Tab: the sticky that was open, as a picture that slides away while the next one arrives.
    var leavingFocus: FocusModel?
    /// Undo toasts, while one shows.
    var toast: SpreadToast? {
        didSet { if toast == nil { toastFrame = nil } }
    }
    /// The toast's frame in the board's top-left coordinates, as SwiftUI measured it; nil while no toast shows
    /// (plan R4). Geometry, not hover, so AppKit may read it for a dictation's hit test. No view reads it.
    @ObservationIgnored var toastFrame: CGRect?
    /// The dictation on the board, while one runs; nil otherwise (plan R24).
    var dictation: BoardDictationModel?
    /// The New Board name bar, while it shows (visual pass block 1: making and editing boards).
    var boardName: BoardNameDraft?
    /// Where the name bar sits, in the board's top-left coordinates: under the shoe, inside the screen.
    var boardNameFrame: CGRect {
        BoardNameBarLayout.frame(under: shoeFinal.frame,
                                 size: CGSize(width: Theme.boardNameBarWidth, height: Theme.boardNameBarHeight),
                                 gap: Theme.boardNameBarGap, screen: screenSize)
    }
    /// The Remind Me bar, while it shows (visual pass block 2: Reminders).
    var reminder: ReminderForm?
    /// The bar on its way out: into the card's bell after Add, or a plain fade after a cancel.
    var reminderLeaving: ReminderLeaving?
    /// How often each card's bell has taken in a reminder: it pulses when this goes up.
    var reminderPulses: [String: Int] = [:]
    @ObservationIgnored private var reminderRun = 0
    /// Where the bar may go: the screen less its margins, under the menu bar or notch.
    var reminderBounds: CGRect {
        let margin = Theme.reminderBarMargin
        return CGRect(x: margin, y: topInset + margin, width: max(0, screenSize.width - 2 * margin),
                      height: max(0, screenSize.height - topInset - 2 * margin))
    }
    func reminderPlace(_ form: ReminderForm) -> ReminderBarLayout.Place {
        ReminderBarLayout.place(near: form.sticky, size: CGSize(width: form.width, height: form.height),
                                gap: Theme.reminderBarGap, within: reminderBounds, above: form.above)
    }
    /// The bar's frame in the board's top-left coordinates; empty while no bar shows.
    var reminderFrame: CGRect { reminder.map { reminderPlace($0).frame } ?? .null }

    /// The bar opens: the side it sits on is chosen now, from its size before "Other…" grows it.
    func showReminder(_ form: ReminderForm) {
        finishReminderLeaving()
        form.above = ReminderBarLayout.place(near: form.sticky, size: CGSize(width: form.width, height: form.height),
                                             gap: Theme.reminderBarGap, within: reminderBounds).above
        reminder = form
    }

    /// The bar goes. `bell`: after Add, where the card's bell is; the bar shrinks into it and the bell pulses once.
    /// Nil: a cancel, a plain short fade. `animated` false: the board itself is closing, so the bar simply goes.
    func endReminder(bell: CGPoint?, animated: Bool) {
        guard let form = reminder else { return }
        finishReminderLeaving()
        let place = reminderPlace(form)
        reminderRun += 1
        let run = reminderRun
        withTransaction(Self.instant) {
            reminder = nil
            guard animated else { return }
            reminderLeaving = ReminderLeaving(id: run, form: form, frame: place.frame, above: place.above, target: bell,
                                              bellCardID: bell != nil && !reduced ? form.cardID : nil, reduced: reduced)
        }
        guard let leaving = reminderLeaving else { return }
        let seconds = Motion.seconds(leaving.duration)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.reminderRun == run else { return }
            self.finishReminderLeaving(pulse: true)
        }
    }

    /// The bar's picture is gone and the bell shows. `pulse` false: a click or key ended it early, with no pulse.
    func finishReminderLeaving(pulse: Bool = false) {
        guard let leaving = reminderLeaving else { return }
        reminderRun += 1
        withTransaction(Self.instant) { reminderLeaving = nil }
        if pulse, let card = leaving.bellCardID { reminderPulses[card, default: 0] += 1 }
    }
    var dealt = false
    var collecting = false
    var backdropShown = false
    var backdropPreview: BoardBackdropAppearance?
    var backdropAppearance: BoardBackdropAppearance { backdropPreview ?? .saved }
    var shoe: ShoeShape
    /// The water at the edge, drawn here only while a drop leaves it (the shortcut) or returns to it (the collect).
    var liquid: Liquid
    var liquidOpacity: Double = 0
    var shelfOpacity: Double
    var minisSquared = false
    var controlsShown = false
    /// The cards' view identity. Each model starts a new one, because the spread window and its view are
    /// reused: with a shared identity, the new deck would animate out of the last deck's places (a ghost grid).
    var deckID = SpreadModel.newDeckID()
    private(set) var departures: [Double] = []
    private(set) var collectDelays: [Double] = []
    private(set) var direction: Direction = .none
    var scrollOffset: CGFloat = 0
    /// Lets the board scroll under a carried card near an edge (SPATIAL.md 4.1).
    var scrollPosition = ScrollPosition()
    /// The card being carried, and where the gap is, while a drag is on.
    var drag: CardDrag?
    /// Where the pointer is and how far the carried card swings. Kept apart from `drag`, so that
    /// only the carried card is drawn again on every movement.
    var carry = CardCarry()
    /// The card the arrow keys chose (DESIGN.md 7.5): it carries a ring, and Return and
    /// Cmd with an arrow key act on it.
    @ObservationIgnored var selectedID: String? {
        didSet {
            guard selectedID != oldValue else { return }
            if let oldValue { marks[oldValue]?.selected = false }
            if let selectedID { mark(of: selectedID).selected = true }
        }
    }
    var selectedIndex: Int? { selectedID.flatMap { id in cards.firstIndex { $0.id == id } } }
    /// The card under the pointer: it lifts and shows its footer (DESIGN.md 7.5).
    @ObservationIgnored var hoveredID: String? {
        didSet {
            guard hoveredID != oldValue else { return }
            if let oldValue { marks[oldValue]?.hovered = false }
            if let hoveredID { mark(of: hoveredID).hovered = true }
        }
    }
    @ObservationIgnored private var marks: [String: CardMark] = [:]
    func mark(of id: String) -> CardMark {
        if let mark = marks[id] { return mark }
        let mark = CardMark()
        marks[id] = mark
        return mark
    }
    /// The card that is leaving because it was deleted: it drops and fades. Others that leave only fade.
    var deletedID: String?
    /// The card just dropped stays in front until it has settled.
    var landingID: String?
    /// False for the Debug motion deck, which has no stickies to move, and in a date view.
    var boardMenu: BoardMenuState? {
        didSet {
            guard boardMenu != oldValue else { return }
            // Measured here, once per change of the boards or the open board, never per frame.
            let before = shoeFinal
            boardStrip = BoardStripMetrics.measure(boardMenu)
            let after = shoeFinal
            // The shoe at rest (or invisible at its final place, under Reduce Motion) takes the new width; an
            // opening or a collect under way reaches it by itself.
            guard after.size != before.size, shoe.center == before.center, shoe.size == before.size else { return }
            withAnimation(reduced || !controlsShown ? nil : Motion.spring(Motion.boardBubbleMove)) {
                shoe.size = after.size
            }
        }
    }
    /// The shoe's board bubbles, measured in AppKit (visual pass block 1).
    private(set) var boardStrip = BoardStripMetrics()
    /// The old board's cards on their way into the shoe at a board switch, under the shoe (visual pass block 1).
    var gathering: [FlyingCard] = []
    /// A card moved to another board, on its way into that board's bubble, over the shoe.
    var movingToBubble: [FlyingCard] = []
    /// The card that left for another board: its own view goes at once, its picture flies (`movingToBubble`).
    var movedID: String?
    /// How often each bubble has pulsed: a bubble pulses when its count goes up.
    var bubblePulses: [BoardBubbleLayout.Item: Int] = [:]
    @ObservationIgnored private var flightID = 0
    @ObservationIgnored private var moveRun = 0
    /// Command is held while the spread is the key window: the bubbles show the numbers Command picks them with.
    var commandHeld = false
    var showsDone = false {
        // The pile's bar has other controls than the board's: the toolbar hugs whichever it holds.
        didSet { if showsDone != oldValue { fitShoe() } }
    }
    var doneCount = 0 {
        didSet {
            guard doneCount != oldValue else { return }
            doneControlWidth = DoneControl.width(count: doneCount)
            fitShoe()
        }
    }
    /// The toolbar's Done control, measured in AppKit when the count changes (visual pass block 4: Done pile).
    private(set) var doneControlWidth = DoneControl.width(count: 0)
    /// How often the Done control has taken in a card marked Done: it pulses when this goes up.
    var donePulses = 0
    /// The card whose foot's tick was just clicked, and what that foot showed: its flight starts with the tick's pop.
    /// Read and cleared by the window when it marks the sticky Done; a Mark Done from anywhere else has none.
    @ObservationIgnored var footerTick: (id: String, footer: FlyingFooter)?
    /// The Delete now confirmation, while it shows.
    var deleteDone: DeleteDoneQuestion? {
        didSet { if let deleteDone { lastDeleteDone = deleteDone } }
    }
    /// The last question asked: its place is kept while it fades out.
    @ObservationIgnored private var lastDeleteDone: DeleteDoneQuestion?
    /// Where the question sits: under the shoe's far edge, inside the screen.
    var deleteDoneFrame: CGRect {
        guard let question = deleteDone ?? lastDeleteDone else { return .null }
        return BoardNameBarLayout.frame(under: shoeFinal.frame,
                                        size: CGSize(width: question.width, height: Theme.clearDoneBarHeight),
                                        gap: Theme.clearDoneBarGap, screen: screenSize,
                                        atMaxX: NSApp.userInterfaceLayoutDirection != .rightToLeft)
    }
    @ObservationIgnored var canRearrange = false
    /// A drag was tried where rearranging is off. Called once for each press.
    @ObservationIgnored var onRefusedDrag: (() -> Void)?
    @ObservationIgnored var refusedPress: CGPoint?
    /// What the shoe's menus show: the order in use, the tags that exist, and the tag chosen.
    var arrangement = NoteArrangement.myOrder
    var tags: [TagCount] = [] {
        didSet { if tags.isEmpty != oldValue.isEmpty { fitShoe() } }
    }
    var tag: String?
    /// True while a search or a tag hides some stickies: an empty board then says why.
    var filtered = false
    /// True while a word is typed in the search field: its clear button shows (visual pass block 6).
    var searchTyped = false
    /// The search field's words when it is empty: "Search all" when there is more than one place to look.
    var searchPlaceholder: String {
        SearchPrompt.placeholder(boards: boardMenu?.boards.count ?? 1, done: doneCount)
    }
    /// Where the first row of cards would be with one card: the no-match line sits on its centre line.
    var firstRowCentreY: CGFloat {
        SpreadLayout(count: 1, screenSize: screenSize, topInset: topInset, metrics: Theme.spreadMetrics)
            .slots.first?.midY ?? screenSize.height / 2
    }
    /// False while Sticky colours is "One colour" or "Random": no sticky's own colour can then be chosen.
    var colourPicking = true
    /// True while "Straighten all" runs: the cards square up one after another.
    var rippling = false
    /// A drop: the card, what the drop asks for, and the card's new lean.
    @ObservationIgnored var onDrop: ((String, CardDrop, NoteLean) -> Void)?
    @ObservationIgnored var onTearOff: ((String, CGPoint) -> Void)?
    /// The board at pick-up, for deciding between a trade and a slide-in. Fixed while a card is carried.
    @ObservationIgnored var dropBoard: DropBoard?
    /// How fast the carried card moves: the board answers only when it slows (SPATIAL.md 4.5).
    @ObservationIgnored var carrySpeed = CarrySpeed()
    /// The ghost at home while another card is ready to trade.
    var tradeMark: TradeMark?
    /// The mark is going because its card is flying into it: it fades as the card arrives.
    @ObservationIgnored var tradeLanding = false
    /// The card that trades back to the carried card's old place: it stays above the others on its way.
    var travellingID: String?
    /// Reduce Motion: the two cards of the trade just dropped, which cross-fade to their new places.
    @ObservationIgnored var tradePair: [String] = []
    /// Reduce Motion: the traded cards' old pictures, fading out where they were.
    var tradeGhosts: [TradeGhost] = []
    /// Reduce Motion: how often each card was drawn afresh after a trade. Part of its identity on the board,
    /// so a new count makes the old picture fade out while the new one fades in.
    var crossFading: [String: Int] = [:]
    /// Visual pass, design review: after a Mark Done the other cards' move to their new places waits for the marked
    /// card to lift off. Counted, so a later reflow or `finishNow()` makes an older wait's end do nothing.
    @ObservationIgnored var doneReflowRun = 0
    /// A Done reflow is still waiting (or, under Reduce Motion, cross-fading): `finishNow()` draws the deck afresh
    /// at its end.
    @ObservationIgnored var doneReflowPending = false
    /// Visual pass, design review: the "Keep on Screen" badge fading out where it was at a tear-off's release, in
    /// the scrolling board's coordinates, and which release it is.
    var tearBadgeLeaving: CGPoint?
    var tearBadgeRun = 0
    /// Escape ended this gesture: its later movements are ignored. Holds the gesture's press point.
    @ObservationIgnored var cancelledPress: CGPoint?
    @ObservationIgnored var dragTicker: Task<Void, Never>?
    private(set) var flightIndices: [Int] = []

    var renderedIndices: [Int] {
        if collecting { return flightIndices }
        let visible = layout.visibleIndices(scrollOffset: scrollOffset, leans: leans, padding: Theme.snapshotMargin)
        guard let drag, let first = visible.first, let last = visible.last else { return visible }
        // While carrying, cards one place outside the screen may slide into view, and the carried card's
        // own view must stay alive when its slot scrolls away: it holds the gesture.
        var shown = Set(visible)
        shown.insert(drag.from)
        if first > 0 { shown.insert(first - 1) }
        if last + 1 < cards.count { shown.insert(last + 1) }
        return shown.sorted()
    }

    /// Fades the AppKit blur: (shown, seconds, ease-out when true).
    @ObservationIgnored var onBackdrop: ((Bool, Double) -> Void)?
    /// The current opening or collect finished, by itself or through `finishNow()`.
    @ObservationIgnored var onFinished: (() -> Void)?
    @ObservationIgnored private var runID = 0

    init(screenSize: CGSize, topInset: CGFloat, hasNotch: Bool, cards: [SpreadCard], shelfCards: [SpreadCard]? = nil,
         source: Source, reduced: Bool, beadShown: Bool = true) {
        beadOpacity = beadShown ? Theme.beadOpacity : 0
        self.shelfCards = shelfCards ?? cards
        self.screenSize = screenSize
        self.topInset = topInset
        self.hasNotch = hasNotch
        anchorY = hasNotch ? topInset : 0
        layout = Self.cardLayout(cards, screenSize: screenSize, topInset: topInset)
        self.cards = cards
        leans = cards.map(\.lean)
        self.source = source
        self.reduced = reduced
        restDepth = hasNotch ? Theme.beadHeight : Theme.beadHeight / 2
        liquid = .rest(depth: restDepth)
        usesLiquid = MotionTuning.shared.dropPath == .liquid
        switch source {
        case .peek(let shelf, _):
            shoe = Self.shelfShape(shelf)
            shelfOpacity = 1
        case .shortcut:
            shoe = Self.beadShape(screenSize, anchorY, hasNotch, beadOpacity)
            shelfOpacity = 0
        }
        flightIndices = layout.visibleIndices(scrollOffset: 0, leans: leans)
        // Reduce Motion: the shoe waits, invisible, at its final frame. Its width is the one its controls give, so
        // the board menu's change of width finds it there and keeps it in step.
        if reduced { shoe = Self.finalShoe(screenSize, topInset, width: shoeWidth, opacity: 0) }
    }

    #if DEBUG
    /// M3's measuring tools keep a synthetic deck, independent of the owner's notes.
    convenience init(screenSize: CGSize, topInset: CGFloat, hasNotch: Bool, cardCount: Int,
                     source: Source, reduced: Bool) {
        self.init(screenSize: screenSize, topInset: topInset, hasNotch: hasNotch,
                  cards: FakeCard.deck(cardCount).map { SpreadCard(sample: $0) }, source: source, reduced: reduced)
    }
    #endif

    /// Cards added since the current layout was dealt. Closing an empty draft can undo its insertion without a reflow.
    @ObservationIgnored private var insertedCards: Set<String> = []
    var hasInsertedSlots: Bool { !insertedCards.isEmpty }

    func replaceCards(_ cards: [SpreadCard], addingSticky: Bool = false) {
        endCarry()
        let previous = Dictionary(uniqueKeysWithValues: self.cards.enumerated().map { ($0.element.id, $0.offset) })
        let nextIDs = Set(cards.map(\.id))
        let retained = cards.compactMap { previous[$0.id] }
        let removed = Set(previous.keys).subtracting(nextIDs)
        let added = nextIDs.subtracting(previous.keys)
        let stillSameLayout = !insertedCards.isEmpty && added.isEmpty && removed.isSubset(of: insertedCards)
            && zip(retained, retained.dropFirst()).allSatisfy { $0 < $1 }
        let slots: [CGRect?]
        if !retained.isEmpty, (addingSticky && !added.isEmpty) || stillSameLayout {
            slots = cards.map { card in previous[card.id].map { layout.gridSlots[$0] } }
            insertedCards.formUnion(added)
            insertedCards.subtract(removed)
        } else {
            slots = []
            insertedCards.removeAll()
        }
        self.cards = cards
        // A card that a search hides, or that was deleted, cannot stay chosen.
        if let selectedID, !cards.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        leans = cards.map(\.lean)
        layout = Self.cardLayout(cards, screenSize: screenSize, topInset: topInset, retaining: slots)
        departures = []
        collectDelays = []
        flightIndices = layout.visibleIndices(scrollOffset: scrollOffset, leans: leans)
    }

    private static func cardLayout(_ cards: [SpreadCard], screenSize: CGSize, topInset: CGFloat,
                                   retaining slots: [CGRect?] = []) -> SpreadLayout {
        SpreadLayout(count: cards.count, screenSize: screenSize, topInset: topInset, metrics: Theme.spreadMetrics,
                     rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft,
                     positions: cards.map(\.boardPosition), leans: cards.map(\.lean), retaining: slots)
    }

    /// Scrolls the board so the card at `index` is whole, clear of the shoe and of the bottom edge.
    func reveal(_ index: Int) {
        guard layout.scrolls, layout.slots.indices.contains(index) else { return }
        let slot = layout.slots[index]
        let top = shoeFinal.center.y + shoeFinal.size.height / 2 + Theme.selectionRevealMargin
        var target = scrollOffset
        if slot.minY - scrollOffset < top {
            target = slot.minY - top
        } else if slot.maxY - scrollOffset > layout.viewportHeight - Theme.selectionRevealMargin {
            target = slot.maxY - layout.viewportHeight + Theme.selectionRevealMargin
        }
        target = min(max(0, layout.contentHeight - layout.viewportHeight), max(0, target))
        if abs(target - scrollOffset) > 0.5 { scrollPosition.scrollTo(y: target) }
    }

    var shoeFinal: ShoeShape { Self.finalShoe(screenSize, topInset, width: shoeWidth, opacity: 1) }
    /// The shoe hugs the controls it holds, with one end inset to the ink at each end (visual pass, design review):
    /// the board's toolbar and the pile's bar by the same rule.
    var shoeWidth: CGFloat { Theme.shoeLayout.width(controls: showsDone ? pileControls : boardControls) }

    /// The board bubbles' strip as one control: its bubbles, the spacing and the divider. Its room counts the gap
    /// after it too, which the toolbar's rule adds itself.
    private var stripControl: [CGFloat] {
        boardMenu == nil ? [] : [max(0, boardStrip.room - Theme.shoeControlSpacing)]
    }

    /// The board's toolbar, left to right: the strip, the search at its full width, the zero-width spacer after it
    /// (so the gap after the field is the spacing twice, as the gap before it is), then the Done control to the gear.
    private var boardControls: [CGFloat] {
        let search = boardMenu == nil ? Theme.searchWidth : Theme.compactSearchWidth
        return stripControl + [search, 0] + trailingControls
    }

    /// The pile's bar, left to right: the strip, Back, the title and its count, and the gear.
    private var pileControls: [CGFloat] {
        stripControl + [Theme.bubble, DonePileBar.titleWidth(count: doneCount),
                        Theme.shoeMenuTarget]
    }

    /// The controls after the search, from the Done control to the gear: their widths, in order.
    private var trailingControls: [CGFloat] {
        var widths: [CGFloat] = doneCount > 0 ? [doneControlWidth] : []
        widths.append(Theme.shoeMenuTarget) // arrange
        if !tags.isEmpty { widths.append(Theme.shoeMenuTarget) }
        widths += [Theme.plusShoe, Theme.shoeMenuTarget] // + and the gear
        return widths
    }

    /// The Done control's centre in the spread window's coordinates, with the shoe at rest; nil while it is not drawn.
    var doneControlCentre: CGPoint? {
        guard doneCount > 0, !showsDone else { return nil }
        let after = trailingControls.dropFirst()
        let fromEnd = Theme.shoeLayout.trailingPadding + after.reduce(0) { $0 + $1 }
            + CGFloat(after.count) * Theme.shoeControlSpacing
            + doneControlWidth / 2
        let shoe = shoeFinal.frame
        let x = NSApp.userInterfaceLayoutDirection == .rightToLeft ? shoe.minX + fromEnd : shoe.maxX - fromEnd
        return CGPoint(x: x, y: shoe.midY)
    }

    /// The shoe at its place takes a new width when what it holds changes (the Done control comes or goes, a tag
    /// menu shows). An opening or a collect under way reaches its own width by itself.
    private func fitShoe() {
        let after = shoeFinal
        guard shoe.center == after.center, shoe.size.height == after.size.height, shoe.size != after.size else { return }
        withAnimation(reduced || !controlsShown ? nil : Motion.spring(Motion.boardBubbleMove)) {
            shoe.size = after.size
        }
    }
    var shelfFrame: CGRect? { if case .peek(let rect, _) = source { rect } else { nil } }
    var shelfScroll: CGFloat { if case .peek(_, let scroll) = source { scroll } else { 0 } }

    // MARK: Opening

    func open() {
        #if DEBUG
        FrameMeter.shared.begin("Deal \(cards.count) cards\(reduced ? " (reduced)" : "")")
        #endif
        endedInSwallow = false
        // Opened again in the middle of a collect: the shoe goes back from where it is; no new drop falls.
        let resumed = collecting
        if resumed { withTransaction(Self.instant) { liquidOpacity = 0 } }
        runID += 1
        let run = runID
        let v = Motion.values
        let flights = layout.visibleIndices(scrollOffset: scrollOffset, leans: leans)
        if reduced {
            withAnimation(Motion.spread.linear(v.reducedMorph)) { shoe.opacity = 1; shelfOpacity = 0; controlsShown = true }
            withAnimation(Motion.spread.linear(v.reducedBackdrop)) { backdropShown = true }
            onBackdrop?(true, Motion.spread.seconds(v.reducedBackdrop))
            startCards(flights, departures: [])
            finish(after: max(v.reducedDeal, v.reducedBackdrop, v.reducedMorph), run: run)
            return
        }
        var cardOffset = 0.0
        switch source {
        case .peek:
            withAnimation(Motion.spread.spring(v.morph)) { shoe = shoeFinal }
            withAnimation(Motion.spread.easeOut(v.deckSquare)) { minisSquared = true; shelfOpacity = 0 }
        case .shortcut where usesLiquid && !resumed:
            // No peek and no wait: the bead swells straight to the pinch, the thread breaks, and the free
            // drop falls to the shoe's place and opens into the shoe. The stub springs back to the bead.
            let released = Self.bulbShape(at: CGPoint(x: screenSize.width / 2, y: anchorY + Theme.dropPinched.bulbDrop))
            let fall = v.fallDuration * min(1, max(0, shoeFinal.center.y - released.center.y) / Theme.dropFullFall)
            withTransaction(Self.instant) { shoe.opacity = 0; liquid = .rest(depth: restDepth); liquidOpacity = beadOpacity }
            withAnimation(Motion.spread.easeIn(v.quickSwell)) { liquid = Theme.dropPinched; liquidOpacity = 1 }
            after(v.quickSwell, run: run) { [self] in
                withTransaction(Self.instant) { liquid = Theme.dropStub; shoe = released }
                withAnimation(Motion.spread.spring(v.stubRecoil)) { liquid = .rest(depth: restDepth); liquidOpacity = beadOpacity }
                withAnimation(Motion.spread.gravity(fall)) { shoe.center = shoeFinal.center }
                // Under a notch the shoe's place is where the drop lets go: it opens at once. The opening is
                // started from here, after the break, never from a second timer that could fire before it.
                let landing = fall - v.landingOverlap
                if landing <= 0 {
                    withAnimation(Motion.spread.spring(v.bloom)) { shoe = shoeFinal }
                } else {
                    after(v.quickSwell + landing, run: run) { [self] in
                        withAnimation(Motion.spread.spring(v.bloom)) { shoe = shoeFinal }
                    }
                }
            }
            cardOffset = v.quickSwell + fall
        case .shortcut:
            // No peek: the bulb falls from the edge into the shoe's place and blooms into the shoe.
            var bulb = Self.bulbShape(at: shoeFinal.center)
            bulb.opacity = 1
            withAnimation(Motion.spread.gravity(v.gravityDuration)) { shoe = bulb }
            cardOffset = v.gravityDuration
            after(v.gravityDuration - v.bloomOverlap, run: run) { [self] in
                withAnimation(Motion.spread.spring(v.bloom)) { shoe = shoeFinal }
            }
        }
        // Owner, Nov 13: the background is there at once; only the cards have motion. The app's own pace,
        // not the spread's slower one, so it stays under a tenth of a second.
        withAnimation(Motion.easeOut(v.backdropIn)) { backdropShown = true }
        onBackdrop?(true, Motion.seconds(v.backdropIn))
        after(v.shoeControlsDelay + cardOffset, run: run) { [self] in
            withAnimation(Motion.spread.easeOut(v.shoeControlsFade)) { controlsShown = true }
        }
        let departures = dealDepartures(flights, cardOffset: cardOffset, scrollOffset: scrollOffset)
        startCards(flights, departures: departures)
        let lastDeparture = (departures.max() ?? 0) / Motion.spread.scale
        finish(after: max(lastDeparture + v.dealSettle, cardOffset + v.morph.response + v.shoeControlsFade), run: run)
    }

    /// When each card of `flights` leaves the shoe, in spread seconds, `cardOffset` design seconds from now.
    private func dealDepartures(_ flights: [Int], cardOffset: Double, scrollOffset: CGFloat) -> [Double] {
        let timing = Motion.dealTiming
        let visibleDepartures = DealPlan.departures(cardCount: flights.count, timing: timing)
        // The turn each card leaves in: row by row, or the farthest from the shoe first.
        var turns = Array(flights.indices)
        if MotionTuning.shared.dealFarFirst {
            let shoe = shoeFinal.center
            turns = DealPlan.farFirstTurns(distances: flights.map { index in
                let slot = layout.slots[index]
                return hypot(slot.midX - shoe.x, slot.midY - scrollOffset - shoe.y)
            })
        }
        var departures = Array(repeating: 0.0, count: cards.count)
        for (order, index) in flights.enumerated() {
            departures[index] = Motion.spread.seconds(visibleDepartures[turns[order]] + cardOffset)
        }
        return departures
    }

    // MARK: Board switch (visual pass block 1: switching workspaces)

    /// Another board was opened while the spread is at rest. The card list holds the new board's cards at once:
    /// a check, a key or a click reads them straight away. On screen, every card that shows gathers into the shoe
    /// together, then the new board is dealt as an opening deals it, first viewport only. Reduce Motion: the old
    /// cards fade out where they are while the new fade in. A click or key on the way calls `finishNow()`.
    func switchBoard(to newCards: [SpreadCard]) {
        #if DEBUG
        FrameMeter.shared.begin("Board switch \(newCards.count) cards\(reduced ? " (reduced)" : "")")
        #endif
        hoveredID = nil
        selectedID = nil
        let v = Motion.values
        let shoeCentre = shoeFinal.center
        let gathered: [FlyingCard] = renderedIndices.compactMap { index in
            guard cards.indices.contains(index), layout.slots.indices.contains(index) else { return nil }
            let card = cards[index]
            let centre = card.lean.center(in: layout.slots[index])
            let from = CGPoint(x: centre.x, y: centre.y - scrollOffset)
            // As the collect does: each card turns back to the lean it would leave the shoe with.
            let lean = DealPlan.startRotation(dx: from.x - shoeCentre.x, screenWidth: screenSize.width,
                                              timing: Motion.dealTiming)
            return flyingCard(card, from: from, to: shoeCentre, rotation: lean, scale: v.dealStartScale,
                              duration: v.boardGather, fadeTail: v.boardGatherFadeTail, spreadPace: true,
                              reducedFade: v.boardSwitchReducedFade)
        }
        runID += 1
        let run = runID
        direction = .switching
        if reduced {
            // One animated change: the new deck fades in (its container's insertion), the old pictures fade out.
            withAnimation(Motion.spread.linear(v.boardSwitchReducedFade)) {
                replaceCards(newCards)
                dealt = true
                gathering = gathered
                deckID = Self.newDeckID()
            }
            finish(after: v.boardSwitchReducedFade, run: run)
            return
        }
        withTransaction(Self.instant) {
            replaceCards(newCards)
            // The board goes back to its top at the swap (`SpreadWindowController.boardsChanged`).
            flightIndices = layout.visibleIndices(scrollOffset: 0, leans: leans)
            dealt = false
            gathering = gathered
            // Fresh views, at the deal's start state: none animates out of an old card's place.
            deckID = Self.newDeckID()
        }
        after(v.boardGather, run: run) { [self] in
            withTransaction(Self.instant) { gathering = [] }
            let flights = flightIndices
            // An opening waits a beat before its first card. Here the gather was that beat: the first card of
            // the new board leaves as the last of the old one arrives, so the board is never empty for long.
            let opening = dealDepartures(flights, cardOffset: 0, scrollOffset: 0)
            let lead = flights.map { opening[$0] }.min() ?? 0
            let departures = opening.map { max(0, $0 - lead) }
            startCards(flights, departures: departures)
            direction = .switching
            let lastDeparture = (departures.max() ?? 0) / Motion.spread.scale
            finish(after: flights.isEmpty ? 0 : lastDeparture + v.dealSettle, run: run)
        }
    }

    // MARK: Move to another board (visual pass block 1: switching workspaces)

    /// The card left this board for `board`: its picture flies from `from` (window coordinates) into that board's
    /// bubble, or into More, and the bubble pulses as it arrives. Reduce Motion: the picture fades where it is and
    /// no bubble pulses. False when no bubble shows, so the card leaves as any card does.
    @discardableResult
    func flyToBubble(_ card: SpreadCard, from: CGPoint, board: UUID) -> Bool {
        guard let menu = boardMenu, let index = menu.boards.firstIndex(where: { $0.id == board }),
              let item = BoardBubbleLayout.target(forBoard: index, in: boardStrip.items),
              let to = bubbleCentre(item) else { return false }
        let v = Motion.values
        moveRun += 1
        let run = moveRun
        movedID = card.id
        movingToBubble.append(flyingCard(card, from: from, to: to, rotation: card.tilt, scale: Theme.boardMoveScale,
                                         duration: v.boardMoveFlight, fadeTail: v.boardMoveFadeTail,
                                         spreadPace: false, reducedFade: v.boardMoveReducedFade))
        let seconds = Motion.seconds(reduced ? v.boardMoveReducedFade : v.boardMoveFlight)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.moveRun == run else { return }
            self.endMoveFlights()
            if !self.reduced { self.bubblePulses[item, default: 0] += 1 }
        }
        return true
    }

    // MARK: Done pile (visual pass block 4)

    /// The card was marked Done and left the board: its picture flies from `from` (window coordinates) into the
    /// toolbar's Done control, which pulses as it arrives. `footer`: the tick in its foot was clicked, so the picture
    /// starts lifted as the hovered card was, with that foot on it, and waits for the tick's pop before it flies.
    /// Reduce Motion: the picture fades where it is and nothing pulses. False when the control is not drawn.
    @discardableResult
    func flyToDone(_ card: SpreadCard, from: CGPoint, footer: FlyingFooter?) -> Bool {
        guard let to = doneControlCentre else { return false }
        let lifted = footer != nil && !reduced
        fly(card, from: lifted ? CGPoint(x: from.x, y: from.y - Theme.hoverRise) : from, to: to,
            fromScale: lifted ? Theme.hoverScale : 1, hold: doneHold(footer: footer), footer: footer) {
            $0.donePulses += 1
        }
        return true
    }

    /// How long a card marked Done waits where it is before its picture flies: the tick's hold when its foot's tick
    /// was clicked, else none. The flight and the others' reflow both read it, so they start together.
    func doneHold(footer: FlyingFooter?) -> Double { footer == nil ? 0 : Motion.doneTickHold }

    /// A card was marked Done: the list changes now, as it always does; only the other cards' move is drawn later,
    /// when the marked card lifts off (`hold`, design seconds). Reduce Motion: they cross-fade to their new places,
    /// starting `Motion.doneReflowReducedDelay` after the marked card's fade begins. A click or key on the way calls
    /// `finishNow()`, which draws them at their new places at once.
    func replaceCardsAfterDone(_ newCards: [SpreadCard], hold: Double) {
        let v = Motion.values
        doneReflowRun += 1
        let run = doneReflowRun
        doneReflowPending = true
        let wait: Double
        if reduced {
            wait = hold + Motion.doneReflowReducedDelay
            // Each card on screen that changes place: its old picture stays where it was, then fades out, while the
            // card is drawn afresh at its new place and fades in.
            let newPlaces = Dictionary(newCards.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            var moving: [String] = []
            var ghosts: [TradeGhost] = []
            for index in renderedIndices where cards.indices.contains(index) && layout.slots.indices.contains(index) {
                let card = cards[index]
                guard let place = newPlaces[card.id], place != index else { continue }
                moving.append(card.id)
                ghosts.append(TradeGhost(card: card, centre: card.lean.center(in: layout.slots[index]),
                                         delay: wait))
            }
            withTransaction(Self.instant) { tradeGhosts = ghosts }
            withAnimation(Motion.linear(v.reducedTrade).delay(Motion.seconds(wait))) {
                for id in moving { crossFading[id, default: 0] += 1 }
                replaceCards(newCards)
            }
        } else {
            wait = hold
            withAnimation(Motion.spring(v.settle).delay(Motion.seconds(hold))) { replaceCards(newCards) }
        }
        let seconds = Motion.seconds(wait + (reduced ? v.reducedTrade : 0))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.doneReflowRun == run else { return }
            self.doneReflowPending = false
            if !self.tradeGhosts.isEmpty, self.drag == nil { withTransaction(Self.instant) { self.tradeGhosts = [] } }
        }
    }

    /// A click or key while a Done reflow waits or cross-fades: every card is drawn at its new place at once.
    private func finishDoneReflow() {
        guard doneReflowPending else { return }
        doneReflowRun += 1
        doneReflowPending = false
        withTransaction(Self.instant) {
            tradeGhosts = []
            deckID = Self.newDeckID()
        }
    }

    /// The card was restored from the pile: its picture flies into the bubble of the board it goes back to (the open
    /// pill, or All boards), which pulses as it arrives. Reduce Motion: it fades where it is. False with no bubble.
    @discardableResult
    func flyHome(_ card: SpreadCard, from: CGPoint) -> Bool {
        guard let menu = boardMenu else { return false }
        let item: BoardBubbleLayout.Item?
        if let open = menu.selectedIndex {
            item = BoardBubbleLayout.target(forBoard: open, in: boardStrip.items)
        } else {
            item = boardStrip.items.contains(.all) ? .all : nil
        }
        guard let item, let to = bubbleCentre(item) else { return false }
        fly(card, from: from, to: to) { $0.bubblePulses[item, default: 0] += 1 }
        return true
    }

    /// One card's picture on its way into a toolbar control, as a card moved to another board flies into its bubble.
    /// `arrived` runs when it is there, but not under Reduce Motion and not after `finishNow()`.
    private func fly(_ card: SpreadCard, from: CGPoint, to: CGPoint, fromScale: CGFloat = 1, hold: Double = 0,
                     footer: FlyingFooter? = nil, arrived: @escaping @MainActor (SpreadModel) -> Void) {
        let v = Motion.values
        moveRun += 1
        let run = moveRun
        movedID = card.id
        var flight = flyingCard(card, from: from, to: to, rotation: card.tilt, scale: Theme.boardMoveScale,
                                duration: v.boardMoveFlight, fadeTail: v.boardMoveFadeTail, spreadPace: false,
                                reducedFade: v.boardMoveReducedFade)
        flight.fromScale = fromScale
        flight.hold = hold
        flight.footer = footer
        movingToBubble.append(flight)
        let seconds = Motion.seconds(hold + (reduced ? v.boardMoveReducedFade : v.boardMoveFlight))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.moveRun == run else { return }
            self.endMoveFlights()
            if !self.reduced { arrived(self) }
        }
    }

    /// A bubble's centre in the spread window's coordinates, with the shoe at rest.
    func bubbleCentre(_ item: BoardBubbleLayout.Item) -> CGPoint? {
        guard let offset = boardStrip.centre(of: item) else { return nil }
        let shoe = shoeFinal.frame
        // The strip is the first of the shoe's controls, after its inset; right to left, it is on the right.
        let inset = Theme.shoeLayout.leadingPadding
        let x = NSApp.userInterfaceLayoutDirection == .rightToLeft ? shoe.maxX - inset - offset
            : shoe.minX + inset + offset
        return CGPoint(x: x, y: shoe.midY)
    }

    private func endMoveFlights() {
        withTransaction(Self.instant) {
            movingToBubble = []
            movedID = nil
        }
    }

    private func flyingCard(_ card: SpreadCard, from: CGPoint, to: CGPoint, rotation: Double, scale: CGFloat,
                            duration: Double, fadeTail: Double, spreadPace: Bool, reducedFade: Double) -> FlyingCard {
        flightID += 1
        return FlyingCard(id: flightID, card: card, side: layout.side, from: from, to: to, fromRotation: card.tilt,
                          toRotation: rotation, toScale: scale, duration: duration, fadeTail: fadeTail,
                          spreadPace: spreadPace, reduced: reduced, reducedFade: reducedFade)
    }

    /// Everything the cards read at the start of a deal, changed together and last. Each change made apart, with
    /// the shoe's and the backdrop's own animations begun in between, drew every card twice in the first frame.
    private func startCards(_ flights: [Int], departures: [Double]) {
        direction = .opening
        if collecting { collecting = false }
        if flightIndices != flights { flightIndices = flights }
        self.departures = departures
        dealt = true
    }

    /// The open end state with no motion, for the invisible first draw.
    func showSettled() {
        shoe = shoeFinal
        shelfOpacity = 0
        controlsShown = true
        backdropShown = true
        dealt = true
    }

    // MARK: Collect

    func collect() {
        #if DEBUG
        FrameMeter.shared.begin("Collect \(cards.count) cards\(reduced ? " (reduced)" : "")")
        #endif
        hoveredID = nil
        selectedID = nil
        cancelDrag()
        direction = .collecting
        runID += 1
        let run = runID
        let v = Motion.values
        // Only cards actually on screen return to the fixed shoe; offscreen rows never fly through it.
        flightIndices = layout.visibleIndices(scrollOffset: scrollOffset, leans: leans)
        if reduced {
            withAnimation(Motion.spread.linear(v.reducedCollect)) {
                shoe.opacity = 0
                controlsShown = false
                backdropShown = false
            }
            onBackdrop?(false, Motion.spread.seconds(v.reducedCollect))
            collecting = true
            dealt = false
            finish(after: v.reducedCollect, run: run)
            return
        }
        let visibleDelays = DealPlan.collectDepartures(cardCount: flightIndices.count, timing: Motion.dealTiming)
        collectDelays = Array(repeating: 0, count: cards.count)
        for (order, index) in flightIndices.enumerated() { collectDelays[index] = Motion.seconds(visibleDelays[order]) }
        collecting = true
        dealt = false
        withAnimation(Motion.spread.easeIn(v.fadeOut)) { controlsShown = false }
        withAnimation(Motion.spread.easeIn(v.backdropOut)) { backdropShown = false }
        onBackdrop?(false, Motion.spread.seconds(v.backdropOut))
        // The shoe shrinks to the bulb and is drawn back into the edge (DESIGN.md 5, retract), but only once
        // the last card is fading into it: the motion film showed cards vanishing beside a shoe already gone.
        let shrink = (collectDelays.max() ?? 0) / Motion.spread.scale + v.collectDuration - v.collectFadeTail
        after(shrink, run: run) { [self] in
            withAnimation(Motion.spread.spring(v.retract)) { shoe = Self.bulbShape(at: shoeFinal.center) }
            // The bead comes back at the edge while the shoe shrinks, ready to take the drop in.
            if usesLiquid {
                withTransaction(Self.instant) { liquid = .rest(depth: restDepth); liquidOpacity = 0 }
                withAnimation(Motion.spread.easeOut(v.retractShrink)) { liquidOpacity = beadOpacity }
            }
        }
        after(shrink + v.retractShrink, run: run) { [self] in
            guard usesLiquid else {
                withAnimation(Motion.spread.easeIn(v.retractUp)) { shoe = Self.beadShape(screenSize, anchorY, hasNotch, beadOpacity) }
                return
            }
            // The bulb is drawn up while the edge water reaches down for it. The peek window then shows
            // the same water and lets it spring back to the bead (`waterAtEdge`).
            withAnimation(Motion.spread.easeIn(v.retractUp)) {
                shoe.center = CGPoint(x: screenSize.width / 2, y: anchorY + Theme.dropSwallow.bulbDrop)
                shoe.size = CGSize(width: 2 * Theme.dropSwallow.bulbRadius, height: 2 * Theme.dropSwallow.bulbRadius)
                shoe.radius = Theme.dropSwallow.bulbRadius
                liquid = Theme.dropSwallow
                liquidOpacity = 1
            }
        }
        after(shrink + v.retractShrink + v.retractUp, run: run) { [self] in endedInSwallow = usesLiquid }
        finish(after: shrink + v.retractShrink + v.retractUp, run: run)
    }

    // MARK: Interruptions

    var isAnimating: Bool { direction != .none }

    /// True when a collect played to its end: the edge water is then holding the drop it took in.
    @ObservationIgnored private var endedInSwallow = false
    /// The water this window shows at the edge at the end of a collect, for the peek window to carry on from.
    var waterAtEdge: Liquid? { endedInSwallow ? liquid : nil }

    /// A click or key during an animation jumps it to its end, then the input is handled (DESIGN.md 0).
    func finishNow() {
        // The Remind Me bar on its way into the bell is simply gone, and the bell shows with no pulse.
        finishReminderLeaving()
        // A card on its way into a bubble is simply gone, with no pulse.
        if !movingToBubble.isEmpty {
            moveRun += 1
            endMoveFlights()
        }
        // A sticky on its way out to the screen is there at once (visual pass block 5).
        finishKeptPapers()
        // The cards closing a Done card's gap are in their places at once, and the tear-off badge is gone
        // (visual pass, design review).
        finishDoneReflow()
        if tearBadgeLeaving != nil { withTransaction(Self.instant) { tearBadgeLeaving = nil } }
        guard isAnimating else { return }
        runID += 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            liquid = .rest(depth: restDepth)
            liquidOpacity = 0
            gathering = []
            if direction != .collecting {
                shoe = shoeFinal
                minisSquared = true
                shelfOpacity = 0
                controlsShown = true
                backdropShown = true
                dealt = true
            } else {
                shoe = Self.beadShape(screenSize, anchorY, hasNotch, beadOpacity)
                controlsShown = false
                backdropShown = false
                dealt = false
            }
            deckID = Self.newDeckID()
        }
        onBackdrop?(direction != .collecting, 0)
        completeRun()
    }

    private func finish(after seconds: Double, run: Int) {
        after(seconds, run: run) { [self] in completeRun() }
    }

    private func completeRun() {
        #if DEBUG
        FrameMeter.shared.end()
        #endif
        // A board switch is not an opening or a collect: the window's state machine has nothing to hear.
        let switched = direction == .switching
        direction = .none
        if !switched { onFinished?() }
    }

    private func after(_ seconds: Double, run: Int, _ body: @escaping @MainActor () -> Void) {
        let delay = Motion.spread.seconds(max(0, seconds))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.runID == run else { return }
            body()
        }
    }

    private static var instant: Transaction {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        return transaction
    }

    private static var lastDeckID = 0
    private static func newDeckID() -> Int {
        lastDeckID += 1
        return lastDeckID
    }

    // MARK: Shapes, in screen-local points (top-left origin)

    private static func finalShoe(_ size: CGSize, _ inset: CGFloat, width: CGFloat, opacity: Double) -> ShoeShape {
        ShoeShape(center: CGPoint(x: size.width / 2, y: inset + Theme.shoeGap + Theme.shoeHeight / 2),
                  size: CGSize(width: width, height: Theme.shoeHeight),
                  radius: Theme.shoeHeight / 2, opacity: opacity)
    }

    private static func shelfShape(_ shelf: CGRect) -> ShoeShape {
        ShoeShape(center: CGPoint(x: shelf.midX, y: shelf.midY), size: shelf.size, radius: Theme.peekRadius, opacity: 1)
    }

    static func bulbShape(at center: CGPoint) -> ShoeShape {
        ShoeShape(center: center, size: CGSize(width: Theme.bulbDiameter, height: Theme.bulbDiameter),
                  radius: Theme.bulbRadius, opacity: 1)
    }

    /// The resting bead, so the collect ends exactly where the peek window draws it.
    static func beadShape(_ size: CGSize, _ anchorY: CGFloat, _ hasNotch: Bool, _ opacity: Double) -> ShoeShape {
        ShoeShape(center: CGPoint(x: size.width / 2, y: hasNotch ? anchorY + Theme.beadHeight / 2 : 0),
                  size: CGSize(width: Theme.beadWidth, height: Theme.beadHeight),
                  radius: Theme.beadHeight / 2, opacity: opacity)
    }
}
