import Observation
import SwiftUI
import ZtickiesCore

/// What the listening drop shows (v2 dictation plan, task 8). `DictationController` sets it; the
/// listening window (`ListeningWindowController`) and the placeholder views below draw it.
@MainActor
@Observable
final class ListeningModel {
    enum Stage: Equatable {
        /// Nothing on screen (a chip may still show on its own).
        case hidden
        /// The drop has come and the microphone is open; the engine is still getting ready.
        case arriving
        /// Words can arrive.
        case listening
        /// Nothing saved: the drop at the top goes. No session sets it since the board's own session replaced the
        /// slip at the top (open-board plan R19); the drop's retract is kept with the drop.
        case cancelling
    }

    /// The board draws the drop itself during its sessions, as do floating stickies under the pointer.
    /// For standalone fields and the floating note editor, the listening window draws it on the editor's screen.
    enum Place: Equatable {
        case top
        case pointer
        case editor
    }

    var stage = Stage.hidden
    var place = Place.top
    var showsDropInWindow: Bool { place != .pointer && (stage == .arriving || stage == .listening) }
    /// The microphone has closed and the engine is finishing the transcript.
    var processing = false {
        didSet {
            #if DEBUG
            if processing != oldValue { checkProcessingChanged?(processing) }
            #endif
        }
    }
    #if DEBUG
    var checkProcessingChanged: ((Bool) -> Void)?
    #endif
    /// Words the engine has settled on.
    var confirmed = ""
    /// Words that may still change, shown after the confirmed ones in lighter ink.
    var provisional = ""
    /// How loud the voice is now, 0 to 1, already smoothed (`Motion.dictationLoudnessRise` and `Fall`).
    var loudness: Double = 0
    /// The seconds left in the last 30 of the five-minute limit, or nil before then.
    var secondsLeft: Int?
    /// A short line under the drop, for `Motion.dictationChip`, or nil.
    var chip: DictationFlow.Chip?
    /// A refused dictation's message by the pointer until the keys go up or the hold is cancelled.
    var heldChip: DictationFlow.Chip?
    var visibleChip: DictationFlow.Chip? { heldChip ?? chip }
    /// The engine of the dictation the chip is about: a missing model is said in its own words.
    var engineKind = SpeechEngineKind.apple
    /// How the dictation the chip is about was started: "Ready" names that way to start the next one.
    var readyWay = ReadyWay.hold(.control)

    enum ReadyWay: Equatable {
        case hold(DictateWith.Modifier)
        /// The recorded keys, as the Mac writes them.
        case keys(String?)
        /// "Dictate New Sticky" in the menu.
        case menu

        var wrapsInstruction: Bool {
            if case .hold = self { return true }
            return false
        }
    }
    /// The voice has reached `Theme.listeningSoundFloor` once this session: the bars replace the glyph.
    var heardSound = false
    /// A session started from the menu: a click on the drop cancels it. During a tap-then-hold session the
    /// window takes no click at all (a click cancels through the other-input count anyway).
    var dropCancels = false
    /// The colour the new sticky will have, as an index into `Theme.papers`: an out sticky and the board's paper
    /// on the glass read it.
    var colorIndex = 0
    /// How far the new sticky hangs askew, in degrees (`Theme.listeningSlipTilt`, by the Loose paper setting).
    var tilt: Double = 0
}

extension DictationFlow.Chip {
    /// The chip's words. Only `microphoneOff` has a button: "Open System Settings"
    /// (`DictationController.openMicrophoneSettings`).
    func text(engine: SpeechEngineKind, way: ListeningModel.ReadyWay) -> String {
        switch self {
        case .ready:
            switch way {
            case .hold(let modifier): modifier.instruction
            case .keys(let keys): "Ready. Hold \(keys ?? "your dictation shortcut") and speak."
            case .menu: "Ready. Choose Dictate New Sticky again."
            }
        case .microphoneNotAsked: "Let go. The Mac asks for the microphone."
        case .microphoneOff: "Microphone is off for Ztickies"
        case .modelUnavailable:
            switch engine {
            case .parakeetV2: "The built-in voice model is not working. Try Apple's engine in Settings."
            case .parakeetUltra: "This voice model is not working. Choose another in Settings."
            case .apple: "The English speech model is not on this Mac."
            }
        case .modelWarming:
            // Parakeet's one long first load (it starts at this chip if it has not yet); Apple's engine was
            // only not ready for a hold this short.
            switch engine {
            case .parakeetV2, .parakeetUltra: "Dictation is getting ready. Try again in a minute."
            case .apple: "Dictation was not ready yet. Try again."
            }
        case .stopped: "Dictation stopped."
        case .fieldChanged: "Text field changed. Try dictating again."
        }
    }
}

// MARK: - The view (INTEGRATIONS 2.3, "Closed")
//
// The drop is the app's glass, fallen out of the top edge. A chip shows under it. Each part is its own small view
// taking plain values.

/// Where each part sits in the listening window, in window points with a top-left origin
/// (`ListeningGeometry.local`).
struct ListeningLayout: Equatable {
    var window: CGSize
    var drop: CGRect
    var chip: CGRect

    init(_ geometry: ListeningGeometry) {
        window = geometry.windowFrame.size
        drop = geometry.local(geometry.dropFrame)
        chip = geometry.local(geometry.chipFrame)
    }
}

/// The whole listening window: the drop, and a chip under it. It turns the model's stage into simple scale,
/// opacity and offset changes, with Motion's values.
struct ListeningView: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    let model: ListeningModel
    let layout: ListeningLayout
    /// A click on the drop, or VoiceOver's Cancel, during a menu session.
    let cancel: () -> Void
    /// The chip's "Open System Settings".
    let openMicrophoneSettings: () -> Void

    private var reduced: Bool { Motion.isReduced(system: systemReduceMotion) }
    private var stage: ListeningModel.Stage { model.stage }
    private var hasWords: Bool { !model.confirmed.isEmpty || !model.provisional.isEmpty }

    var body: some View {
        ZStack(alignment: .topLeading) {
            drop
            chip
        }
        .frame(width: layout.window.width, height: layout.window.height, alignment: .topLeading)
    }

    // MARK: The drop

    /// In the listening window when a board or floating sticky does not draw the drop itself.
    private var dropShown: Bool { model.showsDropInWindow }

    /// Arriving and listening: full size, breathing with the voice. Cancelling and hidden: back to the arrival
    /// scale (the retract). Reduce Motion: no scale at all, and no breathing.
    private var dropScale: Double {
        if reduced || model.processing { return 1 }
        guard dropShown else { return Motion.dictationArriveScale }
        // Breathing follows the voice; the bars inside carry the information, so this is the only decoration.
        return 1 + (Motion.dictationBreathe - 1) * model.loudness
    }

    /// The stage's own animation. Going back to hidden is not animated: the drop is already gone.
    private var dropAnimation: Animation? {
        switch stage {
        case .hidden: nil
        case .arriving, .listening: reduced ? Motion.easeOut(Motion.dictationReducedFade) : Motion.spring(Motion.values.lift)
        case .cancelling: reduced ? Motion.easeOut(Motion.dictationReducedFade) : Motion.easeIn(Motion.dictationRetract)
        }
    }

    /// Away: up at the edge it fell from, at the arrival scale, from its top, and clear. Reduce Motion: clear only.
    private var dropTransition: AnyTransition {
        let away = reduced ? DropAway(scale: 1, rise: 0, opacity: 0)
            : DropAway(scale: Motion.dictationArriveScale, rise: -Motion.dictationFall, opacity: 0)
        return .modifier(active: away, identity: DropAway(scale: 1, rise: 0, opacity: 1))
    }

    /// In the view only while shown: hidden system glass is not trusted to opacity 0 (docs/DECISIONS.md, "The
    /// ball at rest"), and this window is always ordered in. Its arrival and leave are an insertion and a removal
    /// transition to the away state, driven by the stage's own animation, as the opacity, scale and rise were.
    private var drop: some View {
        ZStack {
            if dropShown {
                ListeningDrop(loudness: model.loudness, heardSound: model.heardSound, secondsLeft: model.secondsLeft,
                              processing: model.processing,
                              reduced: reduced)
                    // From its top: it grows out of the edge above it, and breathes downward, never up over the edge.
                    .scaleEffect(dropScale, anchor: .top)
                    .onTapGesture { if model.dropCancels { cancel() } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.label(stage, words: hasWords, processing: model.processing,
                                                   editing: model.place == .editor))
                    // Under the pointer the out sticky's own drop is the one VoiceOver finds.
                    .accessibilityHidden(stage == .hidden || model.place == .pointer)
                    .accessibilityActions {
                        if model.dropCancels { Button("Cancel", action: cancel) }
                    }
                    .transition(dropTransition)
            }
        }
        .animation(dropAnimation, value: stage)
        .frame(width: layout.drop.width, height: layout.drop.height)
        .position(x: layout.drop.midX, y: layout.drop.midY)
    }

    /// `words`: some were heard. A cancel with words says they were not saved, not that nothing was heard.
    static let processingLabel = "Processing dictation"

    static func label(_ stage: ListeningModel.Stage, words: Bool, processing: Bool = false, editing: Bool = false) -> String {
        switch stage {
        case .hidden: ""
        case .arriving, .listening: processing ? processingLabel : editing ? "Listening" : "Listening, new sticky"
        case .cancelling: stopped(saved: false, words: words)
        }
    }

    /// What VoiceOver hears when a session ends.
    static func stopped(saved: Bool, words: Bool) -> String {
        saved ? "Stopped. Added" : words ? "Stopped. Nothing saved" : "Stopped. Nothing heard"
    }

    // MARK: The chip

    private var chip: some View {
        ZStack {
            if let chip = model.visibleChip {
                ListeningChip(text: chip.text(engine: model.engineKind, way: model.readyWay),
                              button: model.heldChip == nil && chip == .microphoneOff ? "Open System Settings" : nil,
                              wraps: chip == .ready && model.readyWay.wrapsInstruction,
                              action: openMicrophoneSettings)
                    .transition(.opacity)
            }
        }
        .animation(Motion.easeOut(reduced ? Motion.dictationReducedFade : Motion.values.fadeIn), value: model.visibleChip)
        .frame(width: layout.chip.width, height: layout.chip.height)
        .position(x: layout.chip.midX, y: layout.chip.midY)
    }
}

/// The listening drop's away state as a transition: the scale from its top, the rise and the opacity.
private struct DropAway: ViewModifier {
    let scale: Double
    let rise: Double
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(CGFloat(scale), anchor: .top)
            .offset(y: CGFloat(rise))
            .opacity(opacity)
    }
}

/// The listening drop: the app's glass, with three bars that follow the voice, and a microphone glyph before
/// any sound. While the engine finishes the words the bars move by themselves (`ListeningBars`). In the last 30 seconds a ring round the bars empties (INTEGRATIONS 2.4); the bars stay, because
/// they say the Mac can still hear you. Plain chrome under Reduce Transparency (`chromeSurface`). Reads
/// `Theme.listeningDrop`, `listeningInk`, `listeningGlyph`, `listeningGlyphSize`. The sizes are parameters, with
/// the listening drop's as defaults, so an out sticky's smaller drop (`Theme.outDrop`) is the same view.
struct ListeningDrop: View {
    let loudness: Double
    let heardSound: Bool
    let secondsLeft: Int?
    var processing = false
    /// Saved: a tick in place of the bars. It says "saved", and that the microphone is closed.
    var kept = false
    var reduced = false
    /// The pointer is on a fresh out sticky's drop: an up arrow in place of the tick, since a click sends it up.
    var upArrow = false
    var size: CGFloat = Theme.listeningDrop
    var barWidth: CGFloat = Theme.listeningBarWidth
    var barGap: CGFloat = Theme.listeningBarGap
    var restHeights: [CGFloat] = Theme.listeningBarRest
    var topHeight: CGFloat = Theme.listeningBarHigh
    var glyphSize: CGFloat = Theme.listeningGlyphSize
    /// The microphone's and the up arrow's weight; nil is the system's regular. The tick is always semibold.
    var glyphWeight: Font.Weight?
    var ringInset: CGFloat = Theme.listeningRingInset
    var ringWidth: CGFloat = Theme.listeningRingWidth

    var body: some View {
        let secondsLeft = processing ? nil : secondsLeft
        let bars = heardSound || secondsLeft != nil
        ZStack {
            if upArrow {
                Image(systemName: Theme.outGoUpGlyph)
                    .font(.system(size: glyphSize, weight: glyphWeight))
                    .foregroundStyle(Theme.listeningInk)
                    .transition(.opacity)
            } else if kept {
                Image(systemName: Theme.listeningKeptGlyph)
                    .font(.system(size: glyphSize, weight: .semibold))
                    .foregroundStyle(Theme.listeningInk)
                    .transition(.opacity)
            } else if processing || bars {
                // One set of bars for listening and processing (visual pass, design review): at the change each bar
                // moves from its live height into the wave, with no second set fading in over it.
                ListeningBars(loudness: loudness, processing: processing, reduced: reduced, barWidth: barWidth,
                              gap: barGap, restHeights: restHeights, topHeight: topHeight)
                    .transition(.opacity)
            } else {
                Image(systemName: Theme.listeningGlyph)
                    .font(.system(size: glyphSize, weight: glyphWeight))
                    .foregroundStyle(Theme.listeningInk)
                    .transition(.opacity)
            }
            if let secondsLeft {
                ListeningRing(share: Double(secondsLeft) / Motion.dictationLimitWarning, reduced: reduced,
                              inset: ringInset, width: ringWidth)
                    .transition(.opacity)
            }
        }
        .animation(Motion.easeOut(Motion.dictationSlipGrow), value: bars || processing)
        .animation(Motion.easeOut(Motion.dictationSlipGrow), value: kept)
        .animation(Motion.easeOut(Motion.dictationSlipGrow), value: secondsLeft != nil)
        .animation(Motion.easeOut(Motion.dictationSlipGrow), value: upArrow)
        .frame(width: size, height: size)
        .chromeSurface(Circle())
    }
}

/// The last 30 seconds of the five-minute limit: a ring just inside the drop, full at 30 and empty at 0. It
/// steps once a second and moves evenly between steps; under Reduce Motion it only steps. Reads
/// `Theme.listeningRingInset`, `listeningRingWidth`, `listeningRingTrack`, `listeningInk`; `Motion.dictationRingStep`.
struct ListeningRing: View {
    let share: Double
    var reduced = false
    /// From the drop's edge, and the stroke: the listening drop's by default.
    var inset: CGFloat = Theme.listeningRingInset
    var width: CGFloat = Theme.listeningRingWidth

    var body: some View {
        let ring = Circle().inset(by: inset + width / 2)
        ZStack {
            ring.stroke(Theme.listeningInk.opacity(Theme.listeningRingTrack), lineWidth: width)
            ring.trim(from: 0, to: min(1, max(0, share)))
                .stroke(Theme.listeningInk, style: StrokeStyle(lineWidth: width, lineCap: .round))
                // From twelve o'clock, emptying anticlockwise back to it.
                .rotationEffect(.degrees(-90))
                .animation(reduced ? nil : Motion.linear(Motion.dictationRingStep), value: share)
        }
        .accessibilityHidden(true)
    }
}

/// The dictation mark's three bars (visual pass block 3: one dictation indicator; design review: one set of bars for
/// the mark's whole life). Listening: their heights follow the loudness, already smoothed (0 to 1); they move under
/// Reduce Motion too, since they say the Mac can hear you. Processing: the same three bars move by themselves. A wave
/// runs from the first bar to the last, even and unhurried, where listening follows the voice and is uneven. At the
/// change each bar goes from its last live height into the wave's first height (`Motion.dictationWaveSettle`), and
/// the wave starts from there: no second set of bars, no cross-fade. Reduce Motion: the bars settle to half height
/// with a height change only, then stand still and dim one after the other. Sizes are parameters, with the
/// listening drop's as defaults, so it is the same at 44 pt, at 28 pt and in a text field's drop; `restHeights` has
/// one height per share. Reads `Theme.listeningBarWidth`, `listeningBarGap`, `listeningBarRest`, `listeningBarHigh`,
/// `listeningBarShares`, `listeningInk`, `listeningWaveReach`, `listeningWaveDim`; `Motion.dictationWaveSettle`,
/// `dictationWaveBeat`, `dictationWaveStagger`, `dictationWaveReducedBeat`.
struct ListeningBars: View {
    let loudness: Double
    var processing = false
    var reduced = false
    var barWidth: CGFloat = Theme.listeningBarWidth
    var gap: CGFloat = Theme.listeningBarGap
    var restHeights: [CGFloat] = Theme.listeningBarRest
    var topHeight: CGFloat = Theme.listeningBarHigh
    /// Processing, once the bars are in the wave's heights: the wave's own beat runs.
    @State private var up = false

    var body: some View {
        HStack(spacing: gap) {
            ForEach(Theme.listeningBarShares.indices, id: \.self) { index in
                Capsule()
                    .fill(Theme.listeningInk)
                    .frame(width: barWidth, height: height(index))
                    // Live to wave, and back: the height alone, from where the bar is.
                    .animation(Motion.easeOut(Motion.dictationWaveSettle), value: processing)
                    .opacity(processing && reduced && up ? Theme.listeningWaveDim : 1)
                    .animation(processing ? beat(index) : nil, value: up)
            }
        }
        .frame(height: topHeight)
        // The wave starts once the bars have settled into it; a change back to listening, or the drop going,
        // cancels the wait. Not input-blocking: the listening window takes no part in a board's `finishNow()`.
        .task(id: processing) {
            up = false
            guard processing else { return }
            try? await Task.sleep(for: .seconds(Motion.seconds(Motion.dictationWaveSettle)))
            guard !Task.isCancelled else { return }
            up = true
        }
        .accessibilityHidden(processing)
    }

    private func height(_ index: Int) -> CGFloat {
        let rest = restHeights[index]
        guard processing else {
            let level = CGFloat(min(1, max(0, loudness))) * Theme.listeningBarShares[index]
            return rest + (topHeight - rest) * level
        }
        let reach = rest + (topHeight - rest) * Theme.listeningWaveReach
        if reduced { return (rest + reach) / 2 }
        return up ? reach : rest
    }

    /// Up and back for ever, each bar a little after the one before it. Reduce Motion: the dim at the slower beat.
    private func beat(_ index: Int) -> Animation {
        Motion.standard.easeInOut(reduced ? Motion.dictationWaveReducedBeat : Motion.dictationWaveBeat)
            .repeatForever(autoreverses: true)
            .delay(Motion.seconds(Motion.dictationWaveStagger) * Double(index))
    }
}

/// The slip's words, without the paper: confirmed words in full ink, provisional ones lighter, up to `lines`
/// lines; past that the oldest lines go out under a one-line fade at the top (a clean cut with Increase
/// Contrast). An out sticky shows its words with it too (`OutStickyText`). `measured` is told the words' full
/// height, before the line limit. Font and line height default to the slip's.
struct ListeningSlipText: View {
    let confirmed: String
    let provisional: String
    let lines: Int
    let scheme: ColorScheme
    var font: CGFloat = Theme.listeningSlipFont
    var weight: Font.Weight = .semibold
    var line: CGFloat = Theme.listeningSlipLine
    var measured: (CGFloat) -> Void = { _ in }
    var following = ""
    var includesSeparator = false
    @State private var wordsHeight: CGFloat = 0

    init(confirmed: String, provisional: String, lines: Int, scheme: ColorScheme, font: CGFloat = Theme.listeningSlipFont,
         weight: Font.Weight = .semibold, line: CGFloat = Theme.listeningSlipLine,
         measured: @escaping (CGFloat) -> Void = { _ in }) {
        self.confirmed = confirmed
        self.provisional = provisional
        self.lines = lines
        self.scheme = scheme
        self.font = font
        self.weight = weight
        self.line = line
        self.measured = measured
    }

    var body: some View {
        let ink = Theme.ink(scheme)
        let limit = CGFloat(lines) * line
        let over = wordsHeight > limit + 0.5
        let gap = includesSeparator ? "" : DictationText.separator(between: confirmed, and: provisional)
        let settled = Text(confirmed).foregroundStyle(ink)
        let guess = Text(gap + provisional).foregroundStyle(ink.opacity(Theme.listeningProvisionalInk))
        let remainder = Text(following).foregroundStyle(ink)
        Text("\(settled)\(guess)\(remainder)")
            .font(.system(size: font, weight: weight))
            .lineSpacing(max(0, line - Theme.naturalLineHeight(font)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                wordsHeight = $0
                measured($0)
            }
            // `lines` lines, then the newest words stay at the bottom and the oldest go out of the top.
            .frame(maxHeight: limit, alignment: .bottom)
            .clipped()
            // DESIGN 8.3: text that runs past the paper fades, one line deep. Increase Contrast: a clean cut.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [over && !Theme.increasedContrast ? .clear : .black, .black],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: line)
                    Color.black
                }
            }
    }
}

/// A short line in the slip's place, on the same glass as the drop, with an optional button at its trailing
/// end, in the place `ListeningGeometry.chipButtonFrame` lets clicks through to. Reads
/// `Theme.listeningChipHeight`, `listeningChipRadius`, `listeningChipFont`, `listeningChipPadding`,
/// `listeningChipButtonWidth`, `listeningInk`.
struct ListeningChip: View {
    let text: String
    let button: String?
    let wraps: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(text)
                .font(.system(size: Theme.listeningChipFont))
                .foregroundStyle(Theme.listeningInk)
                .lineLimit(wraps ? 2 : 1)
                .minimumScaleFactor(Theme.listeningChipMinimumScale)
                .padding(.leading, Theme.listeningChipPadding)
                .padding(.trailing, wraps ? Theme.listeningChipPadding : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let button {
                Button(button, action: action)
                    // A small capsule, so its corners sit true inside the pill.
                    .controlSize(.small)
                    .buttonBorderShape(.capsule)
                    .frame(width: Theme.listeningChipButtonWidth)
                    .accessibilityLabel(button)
                    .accessibilityHint("Opens the Microphone pane of Privacy & Security")
            }
        }
        .frame(height: Theme.listeningChipHeight)
        .chromeSurface(RoundedRectangle(cornerRadius: Theme.listeningChipRadius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}
