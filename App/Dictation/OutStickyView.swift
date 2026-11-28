import Observation
import SwiftUI
import ZtickiesCore

/// One dictated sticky out over the other apps (docs/plans/2026-11-17-dictated-sticky-stays.md 5.1 and 5.2). The
/// out-sticky controller sets it from `OutStickies`; `OutStickyView` draws it. Plain placeholders at the
/// design's sizes: the orchestrator does the look.
@MainActor
@Observable
final class OutStickyModel {
    let id: OutStickies.ID
    var phase: OutStickies.Phase {
        didSet { if phase == .done, oldValue != .done { doneFresh = oldValue == .fresh } }
    }
    /// It was fresh when marked Done: its drop leaves with the paper.
    private(set) var doneFresh = false
    /// The dictation filling the paper, while dictating.
    var session: ListeningModel?
    /// Snapshot of the failed sentence. Other sessions share ListeningModel and can start while this is visible.
    var failedAddition: String?
    var showsAdditionUndo = false
    var isEditing = false
    var unsavedAfterLeaving = false
    var previewHeight = Theme.outMinHeight
    var onFirstPreview: (() -> Void)?
    var dictationEnabled = Preferences.dictation
    var showsFoot: Bool { !listens && (isEditing || pointedAt || showsAdditionUndo) }
    /// The drop's flight down has handed over: this panel draws the drop from now on.
    var dropLanded = false
    /// The saved words, after the save (the note's plain text).
    var text = ""
    /// The paper's colour, as an index into `Theme.papers`.
    var colorIndex: Int
    /// Degrees; the paper turns about the middle of its top edge.
    var tilt: Double
    var placement: OutStickyGeometry.Placement
    /// The paper's height without the foot, as the view measures its words, in whole lines.
    var paperHeight: CGFloat = Theme.outMinHeight {
        // At once, in the same update: a turn's wait lets a new line show past the paper's edge.
        didSet { if paperHeight != oldValue { onPaperHeight?() } }
    }
    /// The window controller lays the panel out again.
    var onPaperHeight: (() -> Void)?
    /// A press on the paper is held: it gives a little (DESIGN.md 7.5).
    var pressed = false
    /// The pointer is on the paper, the drop or the foot: it lifts and the foot shows.
    var pointedAt = false
    /// Reuses the panel's hit test so hover feedback and presses follow the same target.
    var pointedPart: OutStickyWindowController.Part?
    /// The first-run hint shows beside a fresh sticky (`Preferences.dictationHints`).
    var showsHint = false
    /// Degrees of swing while carried.
    var swing: Double = 0
    /// Where it was picked up, as a share of the paper: the swing turns about it.
    var grab = UnitPoint.center
    /// Nothing was saved: the drop and the paper go.
    var cancelling = false
    /// The save failed: the paper keeps the words (`text`) on screen for a while, passive, with no drop.
    var lingering = false
    /// Reduce Motion: it fades out in place of the flight up.
    var leaving = false
    /// VoiceOver is on it: it counts as the pointer, so it does not go up while being read.
    var voiceOverFocused = false
    /// Where each part sits in the panel (`OutStickyLayout`), set by the controller.
    var layout = OutStickyLayout()

    init(id: OutStickies.ID, phase: OutStickies.Phase = .dictating, session: ListeningModel?, colorIndex: Int,
         tilt: Double, placement: OutStickyGeometry.Placement) {
        self.id = id
        self.phase = phase
        self.session = session
        self.colorIndex = colorIndex
        self.tilt = tilt
        self.placement = placement
    }

    /// Words still coming in from the session; false once the session is over (saved, or a failed save).
    var listens: Bool { (phase == .dictating || phase == .staying) && session != nil && !lingering }

    var shownWords: (confirmed: String, provisional: String, following: String) {
        if let failedAddition { return (failedAddition, "", "") }
        guard listens, let session else { return (text, "", "") }
        if phase == .staying {
            return NoteAddition.preview(in: text, confirmed: session.confirmed, provisional: session.provisional)
        }
        let gap = DictationText.separator(between: session.confirmed, and: session.provisional)
        return (session.confirmed + gap, session.provisional, "")
    }

    /// "Butter sticky, on screen. First line." (design 5.4). Colour is spoken by name.
    var accessibilityLabel: String {
        let words = listens ? session?.confirmed ?? "" : failedAddition ?? text
        let firstLine = words.prefix { !$0.isNewline }
        return "\(Theme.paperNames[colorIndex % Theme.paperNames.count]) sticky, on screen. \(firstLine)"
    }

    var shownTilt: Double { isEditing ? 0 : tilt }

    func restingScale(reduced: Bool) -> CGFloat {
        !reduced && !isEditing && pointedAt ? Theme.hoverScale : 1
    }

    func rise(reduced: Bool) -> CGFloat {
        if case .carried = phase { return 0 }
        return !reduced && !isEditing && pointedAt ? -Theme.hoverRise : 0
    }

    /// What VoiceOver reads: while dictating, what the top's drop read ("Listening, new sticky"); after, the
    /// sticky with its first line.
    var voiceOverLabel: String {
        guard listens, let session else { return accessibilityLabel }
        let words = !session.confirmed.isEmpty || !session.provisional.isEmpty
        let label = ListeningView.label(session.stage == .hidden ? .listening : session.stage, words: words,
                                        processing: session.processing)
        return label.isEmpty ? accessibilityLabel : label
    }

    enum VoiceOverAction: Equatable { case cancel, putAway, keep, edit, dictateMore, undoAddition, markDone }

    /// The actions VoiceOver offers: only those that act in this phase. Cancel while a menu session's drop
    /// cancels; Keep on screen while fresh; Put away and Done while out.
    var voiceOverActions: [VoiceOverAction] {
        if listens { return session?.dropCancels == true && !cancelling ? [.cancel] : [] }
        let more: [VoiceOverAction] = dictationEnabled ? [.dictateMore] : []
        switch phase {
        case .fresh: return [.putAway, .keep, .edit] + more + [.markDone]
        case .staying: return [.putAway] + (isEditing ? [] : [.edit]) + more + (showsAdditionUndo ? [.undoAddition] : []) + [.markDone]
        case .carried: return [.putAway, .markDone]
        default: return []
        }
    }
}

/// Where each part of an out sticky sits in its panel, in window points with a top-left origin, as SwiftUI lays
/// out. Built from `OutStickyGeometry`'s global frames, turned into the panel's own points.
struct OutStickyLayout: Equatable {
    var window = CGSize.zero
    var paper = CGRect.zero
    var drop = CGRect.zero
    var putAway = CGRect.zero
    var undo = CGRect.zero
    var done = CGRect.zero
    var hint = CGRect.zero
    /// "Done · Undo" takes the paper's place.
    var toast = CGRect.zero

    init() {}

    /// - window: the panel's frame (`OutStickyGeometry.windowFrame`), global points.
    /// - foot: the pointer is on it, so the paper has grown its foot. The foot comes below the paper's bottom edge
    ///   in both directions: the top edge, the words and the drop stay where they are.
    init(placement: OutStickyGeometry.Placement, paperHeight: CGFloat, foot: Bool, showsUndo: Bool = false, window frame: CGRect,
         visible: CGRect, rightToLeft: Bool, metrics m: OutStickyMetrics = Theme.outStickyMetrics) {
        let sheet = OutStickyGeometry.paperFrame(placement, height: paperHeight, foot: foot, metrics: m)
        let foot = OutStickyGeometry.footFrames(sheet, rightToLeft: rightToLeft, showsUndo: showsUndo,
                                                doneWidth: Theme.outFootDoneWidth, metrics: m)
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - frame.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        window = frame.size
        paper = local(sheet)
        drop = local(OutStickyGeometry.dropFrame(sheet, metrics: m))
        putAway = local(foot.putAway)
        undo = local(foot.undo)
        done = local(foot.done)
        hint = local(OutStickyGeometry.hintFrame(placement, paper: sheet, visible: visible, metrics: m))
        toast = paper
    }
}

/// An out sticky's words: the slip's words at `Theme.outLines` lines. Step 3 swaps this one view for the editor.
struct OutStickyText: View {
    let confirmed: String
    let provisional: String
    let scheme: ColorScheme
    var following = ""
    var measured: (CGFloat) -> Void = { _ in }

    var body: some View {
        var slip = ListeningSlipText(confirmed: confirmed, provisional: provisional, lines: Theme.outLines, scheme: scheme,
                                     font: Theme.outFont, weight: Theme.outFontWeight, line: Theme.outLine, measured: measured)
        slip.following = following
        slip.includesSeparator = true
        return slip
    }
}

/// The out sticky: the paper with its words, the drop on its top edge, the foot while the pointer is on it, the
/// first-run hint, and "Done · Undo" in its place after marking Done. It takes no click: the panel hit-tests every
/// press from `OutStickyLayout` and calls `actions` (plan task 10), because a SwiftUI button in a window that is
/// never key would need a first click of its own.
struct OutStickyView: View {
    /// What the panel and VoiceOver can ask of it.
    struct Actions {
        /// A menu session's Cancel, as a press on its drop.
        var cancel: () -> Void = {}
        var putAway: () -> Void = {}
        var keep: () -> Void = {}
        var markDone: () -> Void = {}
        var edit: () -> Void = {}
        var undo: () -> Void = {}
        var dictateMore: () -> Void = {}
        var undoAddition: () -> Void = {}
    }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutDirection) private var direction
    @AccessibilityFocusState private var focused: Bool
    let model: OutStickyModel
    let actions: Actions

    private var reduced: Bool { Motion.isReduced(system: systemReduceMotion) }
    private var layout: OutStickyLayout { model.layout }
    private var phase: OutStickies.Phase { model.phase }
    private var fresh: Bool { phase == .fresh }
    private var dictating: Bool { phase == .dictating || model.listens }
    private var deleted: Bool { phase == .done }
    private var carried: Bool { if case .carried = phase { true } else { false } }
    private var ready: Bool { phase == .carried(ready: true) }
    private var confirmed: String { model.shownWords.confirmed }
    private var provisional: String { model.shownWords.provisional }
    private var hasWords: Bool { !confirmed.isEmpty || !provisional.isEmpty }

    var body: some View {
        ZStack(alignment: .topLeading) {
            sticky
            hint
            toast
        }
        .frame(width: layout.window.width, height: layout.window.height, alignment: .topLeading)
        // Reduce Motion: it fades out in place of the flight up.
        .opacity(model.leaving ? 0 : 1)
        .animation(Motion.easeOut(Motion.dictationReducedFade), value: model.leaving)
        // The panel decides every click (plan task 10).
        .allowsHitTesting(false)
    }

    // MARK: The paper and its drop

    /// The paper and the drop move together: the drop sits on the paper's top edge.
    private var group: CGRect { layout.paper.union(layout.drop) }

    /// Lifted while dictating, fresh, pointed at or carried; resting while staying (design 5.1).
    private var lifted: Bool { dictating || fresh || carried || model.pointedAt }

    private var scale: CGFloat {
        if reduced || model.isEditing { return 1 }
        if ready { return Theme.outReadyScale }
        if carried { return Theme.carriedScale }
        return model.restingScale(reduced: reduced)
    }

    private var rise: CGFloat { model.rise(reduced: reduced) }

    /// Shown with the first word; gone at a cancel. Mark Done takes the paper and its drop together.
    private var paperShown: Bool { (hasWords || phase == .staying || carried) && !model.cancelling }

    private var paperFade: Animation? {
        if reduced { return Motion.easeOut(Motion.dictationReducedFade) }
        // A cancel goes in 0.12 s.
        return paperShown ? Motion.easeOut(Motion.values.fadeIn) : Motion.easeIn(Motion.dictationRetract)
    }

    /// The paper gives a little while a press on it is held; a carry's scale takes over.
    private var pressDip: CGFloat { !reduced && model.pressed && !carried ? Theme.pressScale : 1 }

    /// The paper fades when it is marked Done.
    /// At Undo it comes back in place: no travel, scale 1. Reduce Motion: a fade only.
    private var deleteFade: Animation {
        if reduced { return Motion.easeOut(Motion.dictationReducedFade) }
        return deleted ? Motion.easeIn(Motion.values.deleteDuration) : Motion.easeOut(Motion.values.fadeIn)
    }

    private var sticky: some View {
        let top = layout.paper.minY - group.minY
        return ZStack(alignment: .top) {
            paper
                .padding(.top, top)
                .opacity(paperShown ? 1 : 0)
                .animation(paperFade, value: paperShown)
            drop
        }
        .frame(width: group.width, height: group.height, alignment: .top)
        // It hangs from the middle of its top edge, at its own tilt; the save turns it to the note's.
        .rotationEffect(.degrees(model.shownTilt), anchor: UnitPoint(x: 0.5, y: group.height > 0 ? top / group.height : 0))
        // The tilt turns from the slip's to the note's at the save on `settle`, as a put-down card settles.
        .animation(reduced ? nil : Motion.spring(Motion.values.settle), value: model.tilt)
        .rotationEffect(.degrees(reduced || !carried ? 0 : model.swing), anchor: model.grab)
        .animation(reduced ? nil : Motion.spring(Motion.values.carrySwing), value: model.swing)
        .scaleEffect(scale)
        .offset(y: rise)
        .animation(reduced ? nil : Motion.spring(Motion.values.lift), value: scale)
        .animation(reduced ? nil : Motion.spring(Motion.values.lift), value: rise)
        // Press: down on the card's own `press`, back on `settle` at the release.
        .scaleEffect(pressDip)
        .animation(reduced ? nil : model.pressed ? Motion.easeOut(Motion.values.press) : Motion.spring(Motion.values.settle),
                   value: pressDip)
        .opacity(deleted ? 0 : 1)
        .animation(deleteFade, value: deleted)
        .position(x: group.midX, y: group.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.voiceOverLabel)
        // While dictating it is there from the start: after "Dictate New Sticky" it says "Listening" and offers
        // Cancel. A paper whose save failed keeps reading its words while it lingers.
        .accessibilityHidden(deleted || model.cancelling || (!dictating && !hasWords && phase != .staying))
        .accessibilityActions {
            let offered = model.voiceOverActions
            if offered.contains(.cancel) { Button("Cancel") { actions.cancel() } }
            if offered.contains(.putAway) { Button("Put away") { actions.putAway() } }
            if offered.contains(.keep) { Button("Keep on screen") { actions.keep() } }
            if offered.contains(.edit) { Button("Edit text") { actions.edit() } }
            if offered.contains(.dictateMore) { Button("Dictate more") { actions.dictateMore() } }
            if offered.contains(.undoAddition) { Button("Undo") { actions.undoAddition() } }
            if offered.contains(.markDone) { Button("Mark Done") { actions.markDone() } }
        }
        .accessibilityFocused($focused)
        .onChange(of: focused) { _, now in model.voiceOverFocused = now }
    }

    private var paper: some View {
        let shape = RoundedRectangle(cornerRadius: OutStickyGeometry.radius(height: layout.paper.height,
                                                                            metrics: Theme.outStickyMetrics),
                                     style: .continuous)
        // The words' part of the paper: the paper above the foot, or the paper itself while it catches up.
        let words = min(layout.paper.height, model.paperHeight)
        return ZStack(alignment: .top) {
            OutStickyText(confirmed: confirmed, provisional: provisional, scheme: scheme, following: model.shownWords.following) { height in
                // Whole lines (the design's 42, 60, 78 ...), one to `outLines`.
                let lines = min(CGFloat(Theme.outLines), max(1, (height / Theme.outLine).rounded(.up)))
                model.previewHeight = lines * Theme.outLine + 2 * Theme.outPadding
                if !model.isEditing { model.paperHeight = model.previewHeight }
                if let measured = model.onFirstPreview {
                    model.onFirstPreview = nil
                    measured()
                }
            }
            .opacity(model.isEditing ? 0 : 1)
            .padding(Theme.outPadding)
            .frame(width: layout.paper.width, height: words, alignment: .top)
            // The words fade out over `footerFade` above the paper's bottom edge, or the foot's top, as a card's
            // writing does above its foot. At rest they end that far above it; a new line comes out of the fade
            // while the paper catches up.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Theme.footerFade)
                }
            }
            if model.showsFoot {
                foot.frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
            }
        }
        .frame(width: layout.paper.width, height: layout.paper.height, alignment: .top)
        // The paper clips what it holds, so the growing paper reveals the foot and a new line; the shadow, drawn
        // by the background after the clip, is not clipped.
        .clipShape(shape)
        .background(Paper(colorIndex: model.colorIndex, scheme: scheme, radius: shape.cornerSize.width,
                          lifted: lifted, hanging: dictating))
        // A fresh sticky that becomes staying: the shadow goes to resting on `settle`.
        .animation(reduced ? nil : Motion.spring(Motion.values.settle), value: lifted)
        // Reduce Motion: pointed at darkens the edge in place of the lift (DESIGN.md 13).
        // Reduce Motion: pointed at, or ready to go up, darkens the edge in place of the lift or the 0.92 (DESIGN.md 13).
        .overlay {
            if edged {
                shape.strokeBorder(Theme.ink(scheme).opacity(Theme.reducedHoverEdge), lineWidth: Theme.reducedHoverEdgeWidth)
                    .transition(.opacity)
            }
        }
        .animation(Motion.easeOut(Motion.dictationReducedFade), value: edged)
        .animation(reduced ? nil : Motion.spring(Motion.values.lift), value: model.pointedAt)
    }

    private var edged: Bool { reduced && (model.pointedAt || ready) }

    // MARK: The drop

    /// While dictating once the flight down has handed over, and while fresh; a fresh sticky's drop leaves with
    /// the paper when marked Done.
    private var dropShown: Bool {
        ((dictating && model.dropLanded) || fresh || (deleted && model.doneFresh)) && !model.cancelling
            && !model.lingering
    }

    /// Fresh to staying, and a cancel: the drop shrinks away (`dictationRetract`, ease-in). Its hand-over from the
    /// flight is not animated: the flight's drop is already there.
    private var dropLeave: Animation? {
        if dropShown { return nil }
        return reduced ? Motion.easeOut(Motion.dictationReducedFade) : Motion.easeIn(Motion.dictationRetract)
    }

    /// The drop's leave: it shrinks to the arrival scale and fades (Reduce Motion: it fades). Its arrival is no
    /// transition at all: the flight's drop hands over in place.
    private var dropTransition: AnyTransition {
        let leave: AnyTransition = reduced ? .opacity
            : .scale(scale: CGFloat(Motion.dictationArriveScale)).combined(with: .opacity)
        return .asymmetric(insertion: .identity, removal: leave)
    }

    /// In the view only while shown: hidden system glass is not trusted to opacity 0 (docs/DECISIONS.md, "The
    /// ball at rest"). The leave is a removal transition driven by `dropLeave`.
    private var drop: some View {
        let session = dictating ? model.session : nil
        return ZStack {
            if dropShown {
                ListeningDrop(loudness: session?.loudness ?? 0, heardSound: session?.heardSound ?? false,
                              secondsLeft: session?.secondsLeft, processing: session?.processing == true,
                              // The drop shows only while dictating or fresh: after the save it is the tick, also while
                              // it shrinks away.
                              kept: !dictating, reduced: reduced,
                              upArrow: fresh && model.pointedPart == .drop, size: Theme.outDrop, barWidth: Theme.outBarWidth,
                              barGap: Theme.outBarGap, restHeights: Theme.outBarRest,
                              topHeight: Theme.outBarHigh, glyphSize: Theme.outGlyphSize, glyphWeight: Theme.outGlyphWeight,
                              ringInset: Theme.outRingInset, ringWidth: Theme.outRingWidth)
                    .overlay {
                        if model.pointedPart == .drop {
                            Circle().fill(Theme.listeningInk.opacity(Theme.doneControlHoverFill))
                                .padding(Theme.stickyButtonHighlightInset)
                                .allowsHitTesting(false)
                        }
                    }
                    .transition(dropTransition)
            }
        }
        .animation(dropLeave, value: dropShown)
        .frame(width: layout.drop.width, height: layout.drop.height)
    }

    // MARK: The foot

    /// "Put away" leading and Done trailing, ink on paper.
    private var foot: some View {
        let inset = Theme.outPadding - Theme.stickyButtonTextInset
        return HStack(spacing: 0) {
            footControl(.putAway) { StickyScreenFootLabel(title: "Put away", symbol: Theme.outFootPutAwayGlyph) }
                .padding(.leading, inset)
                .frame(width: layout.putAway.width, alignment: .leading)
            if model.showsAdditionUndo {
                footControl(.undoAddition) { Text("Undo").padding(.horizontal, Theme.stickyButtonTextInset) }
                    .frame(width: layout.undo.width)
            }
            footControl(.done) { StickyScreenFootLabel(title: "Done", symbol: Theme.doneGlyph) }
                .padding(.trailing, inset)
                .frame(width: layout.done.width, alignment: .trailing)
                .help("Mark as done and move to the Done pile")
        }
        .font(.system(size: Theme.outFootFont, weight: Theme.outFootFontWeight))
        .frame(height: Theme.outFootHeight)
        .transition(.opacity)
        .accessibilityHidden(true)
    }

    private func footControl<Label: View>(_ part: OutStickyWindowController.Part,
                                         @ViewBuilder label: () -> Label) -> some View {
        label()
            .frame(height: Theme.outFootHeight)
            .modifier(StickyButtonHighlight(ink: Theme.ink(scheme), pointed: model.pointedPart == part))
    }

    // MARK: The hint and the toast

    private var hintShown: Bool { model.unsavedAfterLeaving || (model.showsHint && fresh) }

    private var hint: some View {
        ZStack {
            if hintShown {
                // Two short sentences, one per line, starting under the paper's words.
                Text(model.unsavedAfterLeaving ? "Changes couldn’t be saved.\nClick the text to try again." : Theme.outHintText)
                    .font(.system(size: Theme.outHintFont))
                    .lineSpacing(Theme.lineExtra(size: Theme.outHintFont, lineHeight: Theme.outHintLine))
                    .foregroundStyle(Theme.listeningInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize()
                    .padding(.horizontal, Theme.outPadding)
                    .padding(.vertical, Theme.outHintPadding)
                    .frame(height: layout.hint.height)
                    // A small sheet of glass that hugs its two lines, with the paper's corner rule: not a second
                    // note, not a pill. Its leading edge on the paper's.
                    .chromeSurface(RoundedRectangle(cornerRadius: OutStickyGeometry.radius(height: layout.hint.height,
                                                                                         metrics: Theme.outStickyMetrics),
                                                    style: .continuous))
                    .frame(width: layout.hint.width, height: layout.hint.height, alignment: .leading)
                    .transition(.opacity)
            }
        }
        // The hint comes on `fadeIn` and goes on `fadeOut`; Reduce Motion `dictationReducedFade`.
        .animation(Motion.easeOut(reduced ? Motion.dictationReducedFade
                                      : hintShown ? Motion.values.fadeIn : Motion.values.fadeOut), value: hintShown)
        .frame(width: layout.hint.width, height: layout.hint.height)
        .position(x: layout.hint.midX, y: layout.hint.midY)
    }

    private var toastFade: Animation {
        if reduced {
            let fade = Motion.easeOut(Motion.dictationReducedFade)
            return deleted ? fade.delay(Motion.seconds(Motion.dictationReducedFade)) : fade
        }
        let after = Motion.values.deleteDuration * Motion.outDeleteToastAfter
        return deleted ? Motion.easeOut(Motion.values.fadeIn).delay(Motion.seconds(after)) : Motion.easeOut(Motion.values.fadeOut)
    }

    private var toast: some View {
        ZStack {
            if deleted {
                UndoToast(kind: .markedDone, pointed: model.pointedPart == .toast, undo: actions.undo)
                    .transition(.opacity)
            }
        }
        // "Done · Undo" comes in the paper's place on `fadeIn` once the paper has gone, so its words never
        // lie over the paper's, and goes at Undo on `fadeOut`. Reduce Motion: after the paper's fade.
        .animation(toastFade, value: deleted)
        .frame(width: layout.toast.width, height: layout.toast.height)
        .position(x: layout.toast.midX, y: layout.toast.midY)
    }
}

/// The matching controls at the leading end of a board card and a floating sticky.
struct StickyScreenFootLabel: View {
    @Environment(\.layoutDirection) private var direction
    let title: String?
    let symbol: String
    var titleScale: CGFloat = 1
    var minimumTitleScale: CGFloat = 1

    var body: some View {
        // The arrow-plus-text ink carries a little more space at its leading edge than its trailing edge.
        let shift = title != nil && [Theme.boardFootPinGlyph, Theme.outFootPutAwayGlyph].contains(symbol)
            ? Theme.stickyArrowLabelShift : 0
        return HStack(spacing: Theme.outFootGlyphGap) {
            StickyControlGlyph(symbol: symbol, size: Theme.outFootGlyphSize, weight: Theme.outFootFontWeight)
                .fixedSize()
            if let title {
                Text(title)
                    .font(.system(size: Theme.outFootFont * titleScale, weight: Theme.outFootFontWeight))
                    .lineLimit(1)
                    .minimumScaleFactor(minimumTitleScale)
            }
        }
        .fixedSize(horizontal: minimumTitleScale == 1, vertical: true)
        .offset(x: direction == .rightToLeft ? shift : -shift)
        .padding(.horizontal, Theme.stickyButtonTextInset)
    }
}
