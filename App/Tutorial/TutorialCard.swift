import AppKit
import SwiftUI
import ZtickiesCore

/// What the tutorial card shows.
@MainActor
@Observable
final class TutorialModel {
    var guide: TutorialGuide
    /// Started from Settings, not by the first launch: the practice sticky does not stay.
    let replay: Bool
    /// The recorded open-Ztickies shortcut as the Mac writes it, or nil when none is set.
    var shortcut: String?
    var newShortcut: String?
    var backdrop = BoardBackdropAppearance() {
        didSet { if backdrop != oldValue { onBackdropChange?(backdrop) } }
    }
    @ObservationIgnored var onBackdropChange: ((BoardBackdropAppearance) -> Void)?
    var showsBackdropControls = false
    /// The double-tap of Control is on. The card's own switch and Settings both change it.
    var doubleTap: Bool
    /// The double-tap was on when the tutorial started: the card then keeps its switch, also after it is turned off.
    let tapOffered: Bool
    let hover: Bool
    /// False while the card comes in and after it is sent away.
    var shown = false
    /// A practice sticky was made in this run.
    var madePractice = false
    /// The last page's switch, "Open Ztickies when you log in" (owner, Nov 17). On a first launch it is an
    /// offer, shown on: the Mac's login items change only when the page is closed with Done.
    var login: LoginOffer
    /// Why the Mac did not take the login item, in its own words. The card then stays.
    var loginNote: String?
    /// How a dictation is started, when the tutorial teaches one; nil when it cannot be started now.
    let dictation: DictationWay?
    /// The Mac's microphone permission for Ztickies, as last read. The controller reads it again at each step and
    /// at each start and end of a dictation, so the hint follows the person's answer to the Mac's prompt. Reading
    /// it never asks.
    var microphone: DictationFlow.Microphone
    /// The chosen voice model is ready, as last read. The controller reads it again with the microphone and when
    /// the model's readiness changes. Reading it never loads the model.
    var voiceReady = true

    enum DictationWay: Equatable {
        case hold(DictateWith.Modifier)
        /// Hold the recorded keys, as the Mac writes them.
        case keys(String)
    }

    static let loginLabel = "Open Ztickies when you log in"
    static let privacyNote = "Ztickies works offline. Your notes and your voice never leave your Mac."
    static let backdropNote = "Try these on the board. Change the backdrop later in Settings → Appearance."
    static let placementNote = "Drag a sticky anywhere on the board and it stays there. This works on a single board in My Order."
    static let listTyping = "At the start of a line, type - and Space for bullets, 1. and Space for numbers, or [] and Space for a checklist. You can also use the format bar under the sticky."
    static let listVoice = "Say “new list” for bullets, “make a numbered list” for numbers, or “make a checklist” for checkboxes. Say “next item” between items."
    static let dictationExample = "New list, milk, next item, eggs"
    static let finderNote = "Show Notes in Finder in the menu bar menu opens the notes folder for backups."
    static let replayNote = "To replay this tutorial, go to Settings."

    init(replay: Bool, hover: Bool, shortcut: String?, doubleTap: Bool, loginItem: Bool, newShortcut: String? = nil,
         dictation: DictationWay? = nil, microphone: DictationFlow.Microphone = .notAsked) {
        self.replay = replay
        self.dictation = dictation
        self.microphone = microphone
        self.hover = hover
        self.shortcut = shortcut
        self.newShortcut = newShortcut
        self.doubleTap = doubleTap
        login = LoginOffer(replay: replay, registered: loginItem)
        // The card's switch moves "Open Ztickies with" to the key shortcut. With no keys recorded there is
        // nothing to move to, so the switch is not offered.
        tapOffered = doubleTap && shortcut != nil
        // A replay shows "More to try" from the start.
        guide = TutorialGuide(hover: hover, shortcut: shortcut != nil || doubleTap, dictation: dictation != nil,
                              extrasFromStart: replay)
    }

    /// How the card names the way to open Ztickies by key: the double-tap while it is on, else the recorded shortcut.
    private var opener: String? { doubleTap ? "Tap Control twice" : shortcut.map { "Press \($0)" } }

    /// The step the owner is on teaches the double-tap: its switch belongs right there (owner, Nov 17).
    var showsTapSwitch: Bool {
        guard tapOffered else { return false }
        return guide.current == .shortcut || (guide.current == .reach && guide.reachesByShortcut)
    }

    /// The owner's own words while the double-tap is on.
    var tapNote: String { doubleTap ? "Use Control twice for macOS Dictation? Turn this off" : "Double-tap Control is off" }

    func setDoubleTap(_ on: Bool) {
        doubleTap = on
        Preferences.doubleTapControl = on
    }

    private var newStickyKeys: String { newShortcut ?? "⌘N" }

    var title: String { guide.isComplete ? "That's it" : "Try Ztickies" }

    func text(_ step: TutorialGuide.Step) -> String {
        switch step {
        case .reach:
            if guide.reachesByShortcut, let opener { return "\(opener) to bring out your stickies" }
            return hover ? "Rest the pointer at the top of the screen, in the middle"
                         : "Turn on Open on hover in Settings"
        case .make:
            if guide.current == .make, guide.surface == .peek { return "Click the peek to open the full board" }
            if guide.current == .make, guide.surface == .none { return "Open the board to make a practice sticky" }
            return "Press \(newStickyKeys) to make a sticky on the board"
        case .write: return "Write something, then press Esc"
        case .putAway: return "Press Esc to put the stickies away"
        case .dictate:
            switch dictation {
            case .keys(let keys): return "Press and hold \(keys) while you talk"
            case .hold(let modifier): return modifier.instruction
            case nil: return DictateWith.Modifier.control.instruction
            }
        case .shortcut: return "\(opener ?? "Press the shortcut") to bring them back"
        }
    }

    /// A second, smaller line under the step the owner is on. Nil: nothing more to say.
    var hint: String? {
        switch guide.current {
        case .reach:
            return hover && !guide.reachesByShortcut ? "You’ll see a quick look at your stickies with a + button." : openingShortcuts
        case .make:
            switch guide.surface {
            case .peek: return "Then press \(newStickyKeys) to make a sticky on the board."
            case .none: return closedHint
            case .spread:
                return newShortcut == nil ? "You can also click + on the board." : "⌘N and the board’s + button also work."
            }
        case .write: return Self.listTyping + (replay ? " This practice sticky moves to the Done pile at the end." : "")
        case .putAway: return nil
        case .dictate:
            if microphone != .denied, !voiceReady { return "Dictation is getting ready. Wait a moment, then try." }
            switch microphone {
            case .notAsked: return "Allow the microphone when asked. Then say “\(Self.dictationExample)” and let go to save."
            case .denied: return "The microphone is off for Ztickies. Turn it on in System Settings, or skip this step."
            case .granted: return "Try saying “\(Self.dictationExample)” then let go to save two bullets."
            }
        case .shortcut:
            return dictation == .hold(.control)
                ? "To dictate into another app, click its text field, then tap and hold Option."
                : openingShortcuts
        case nil: return nil
        }
    }

    private var openingShortcuts: String {
        let keys = shortcut ?? "⌃⌥Z"
        return doubleTap ? "Double-tap Control is the default. Choose Key shortcut in Settings to use \(keys)."
            : "Settings lets you choose double-tap Control or set your own opening shortcut."
    }

    /// How to open the stickies again when they are closed. Nil when there is no way to name.
    private var closedHint: String? {
        if guide.reachesByShortcut, let opener { return "Closed? \(opener) again." }
        return hover ? "Closed? Go to the top of the screen again." : nil
    }

    // MARK: More to try (visual pass block 7)

    static let basicsLabel = "The basics"
    static let moreHeader = "More to try if you like, in any order"

    /// An extra's row, at its stage. A ticked row keeps the words it had last.
    func text(_ extra: TutorialGuide.Extra) -> String {
        let second = guide.stage(extra) != .first
        switch extra {
        case .boards: return second ? "Now click the first bubble to go back" : "Click the dashed + to make a board"
        // The tag filter is the # in the toolbar, just before the + for a new sticky. It shows once a tag exists.
        case .hashtags: return second ? "Now click # by the blue +, then #today" : "Write #today on a sticky"
        case .done: return "Click a sticky’s bottom tick to mark Done"
        case .newStickyAtPointer:
            if second { return "Now type into the sticky at your pointer" }
            return newShortcut.map { "With the board closed, press \($0)" }
                ?? "Set a New sticky shortcut in Settings"
        case .pinToScreen:
            return second ? "Now click Put away on the floating sticky" : "On a board sticky, click Keep on screen (the down arrow)"
        }
    }

    func tip(_ extra: TutorialGuide.Extra) -> String? {
        switch extra {
        case .boards:
            return "Keep separate sets like Work and Home. Switch with ⌘1, ⌘2 or ⌘3. To delete a board, right-click its tab, choose Edit Boards, then click its trash button."
        case .hashtags: return nil
        case .done:
            return "Open Done to restore a sticky or choose Delete now. By default, Done stickies are cleared after 30 days."
        case .newStickyAtPointer: return nil
        case .pinToScreen: return Self.placementNote
        }
    }

    /// What VoiceOver calls an extra when it ticks.
    static func name(_ extra: TutorialGuide.Extra) -> String {
        switch extra {
        case .boards: return "Boards"
        case .hashtags: return "Hashtags"
        case .done: return "Done"
        case .newStickyAtPointer: return "New sticky at the pointer"
        case .pinToScreen: return "Keep on screen"
        }
    }

    /// Under "More to try": how to open the stickies, while they are closed and a row is still to try. Only on the
    /// last page: before it, the step on screen says how.
    var moreHint: String? {
        let needsBoard = guide.stage(.pinToScreen) == .first
            || [.boards, .hashtags, .done].contains { guide.stage($0) != .ticked }
        guard guide.isComplete, guide.surface == .none, needsBoard else { return nil }
        return closedHint
    }

    /// What VoiceOver says when an extra changes: its next words, or that it is done and how many are left.
    func announcement(for extra: TutorialGuide.Extra) -> String {
        // The second stage's words begin with "Now" themselves.
        guard guide.stage(extra) == .ticked else { return text(extra) }
        let left = guide.extrasLeft
        return left == 0 ? "All five ticked." : "\(Self.name(extra)) ticked. \(left) more to try."
    }

    /// What VoiceOver says as the card comes up. A replay shows the extras below the steps from the start.
    var startAnnouncement: String {
        let opening = "\(announcement). \(Self.privacyNote)"
        return replay ? "\(opening) Five more to try are below the steps." : opening
    }

    static func words(_ count: Int) -> String {
        let words = ["None", "One", "Two", "Three", "Four", "Five"]
        return words.indices.contains(count) ? words[count] : String(count)
    }

    var closing: String? {
        guard guide.isComplete, replay else { return nil }
        // Complete means the dictation step, when there was one, is behind: done, with a sticky that is kept on a
        // replay too, or passed over, with none.
        let dictated = guide.steps.contains(.dictate) && !guide.skippedDictation
        if dictated {
            return madePractice ? "The practice sticky moves to the Done pile. The dictated one stays."
                                : "The dictated sticky stays."
        }
        return madePractice ? "The practice sticky moves to the Done pile." : nil
    }

    /// What VoiceOver says when a step is done.
    var announcement: String {
        guard let step = guide.current else {
            let left = guide.extrasLeft
            let more = left > 0 ? " \(Self.words(left)) more to try, if you like." : ""
            return "Tutorial complete. \(Self.loginLabel) is \(login.on ? "on" : "off"). Done keeps it.\(more)"
        }
        return "Step \(guide.done + 1) of \(guide.steps.count): \(text(step))"
    }
}

/// The tutorial is itself a sticky: a checklist in the corner of the screen that ticks each line when the
/// owner does the real thing. It can be sent away at any step. It asks for nothing, with one exception: its
/// dictation step is a real first dictation, so the Mac's microphone prompt may show when the person starts to
/// dictate there (owner, Nov 23).
struct TutorialCard: View {
    @Bindable var model: TutorialModel
    var close: () -> Void = {}
    /// "Skip this step", under the dictation step: the one step a person may not be able to do.
    var skipDictation: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduced

    var body: some View {
        let reduced = Motion.isReduced(system: systemReduced)
        let ink = Theme.ink(scheme)
        let guide = model.guide
        VStack(alignment: .leading, spacing: 0) {
            Text(model.title)
                .font(.system(size: Theme.tutorialTitle, weight: .semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if guide.current == .reach {
                note(TutorialModel.privacyNote, ink: ink).padding(.top, Theme.tutorialHintGap)
            }
            VStack(alignment: .leading, spacing: Theme.tutorialRowGap) {
                // Complete, the six ticked rows fold into one, so "More to try" sits high on the card.
                if guide.isComplete {
                    basicsRow(ink: ink).transition(fold(reduced))
                } else {
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                        row(step, index: index, ink: ink)
                    }
                    .transition(fold(reduced))
                }
            }
            .padding(.top, Theme.tutorialTitleGap)
            if guide.extrasLive { more(ink: ink).transition(fold(reduced)) }
            // With the fold: it comes in after the six rows have gone, not over them.
            if guide.isComplete {
                // The two closing notes read as one quiet block, a row apart, above the page's one choice. The
                // button stays the last thing on the card, as on every other page.
                VStack(alignment: .leading, spacing: Theme.tutorialRowGap) {
                    note(TutorialModel.finderNote, ink: ink)
                    note(TutorialModel.replayNote, ink: ink)
                }
                .padding(.top, Theme.tutorialMoreGap)
                .transition(fold(reduced))
                loginSwitch(ink: ink).transition(fold(reduced))
            }
            HStack(alignment: .firstTextBaseline, spacing: Theme.tutorialGlyphGap) {
                if let closing = model.closing { note(closing, ink: ink) }
                Spacer(minLength: 0)
                Button(action: close) {
                    Text(guide.isComplete ? "Done" : "Skip")
                        .font(.system(size: Theme.tutorialButton, weight: .medium))
                        .foregroundStyle(ink.opacity(guide.isComplete ? 1 : Theme.secondaryInk))
                        .padding(.horizontal, Theme.tutorialButtonInset)
                        .frame(minHeight: Theme.footerTarget)
                        .background(Capsule().fill(ink.opacity(guide.isComplete ? Theme.tagFill : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(guide.isComplete ? "Close tutorial" : "Skip tutorial")
            }
            .padding(.top, Theme.tutorialFooterGap)
            // "Skip" is a bare word: its own margin lines it up with the paper's inner edge. "Done" has a
            // capsule, and the capsule keeps to that edge.
            .padding(.trailing, guide.isComplete ? 0 : -Theme.tutorialButtonInset)
        }
        .padding([.top, .horizontal], Theme.tutorialPadding)
        .padding(.bottom, Theme.tutorialPadding - (Theme.footerTarget - Theme.tutorialButton) / 2)
        .frame(width: Theme.tutorialWidth, alignment: .leading)
        .background(Paper(colorIndex: 0, scheme: scheme, radius: Theme.cardRadius(side: Theme.tutorialWidth)))
        .animation(reduced ? nil : Motion.spring(Motion.values.tutorialTick), value: guide)
        .opacity(model.shown ? 1 : 0)
        .offset(y: model.shown || reduced ? 0 : Theme.tutorialRise)
        .animation(reduced ? Motion.easeOut(Motion.values.tutorialLeave) : Motion.spring(Motion.values.tutorialAppear),
                   value: model.shown)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ztickies tutorial")
    }

    private func note(_ words: String, ink: Color) -> some View {
        Text(words)
            .font(.system(size: Theme.tutorialHint))
            .foregroundStyle(ink.opacity(Theme.secondaryInk))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ step: TutorialGuide.Step, index: Int, ink: Color) -> some View {
        let guide = model.guide
        let behind = index < guide.done, now = index == guide.done
        // A step that was passed over is behind the owner, but it gets no tick: it was not done.
        let skipped = behind && step == .dictate && guide.skippedDictation
        let done = behind && !skipped
        return HStack(alignment: .firstTextBaseline, spacing: Theme.tutorialGlyphGap) {
            // The same circle a checklist line has on any sticky (DESIGN.md 8.3).
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: Theme.tutorialText * Theme.checkGlyphScale))
                .foregroundStyle(ink.opacity(now || done ? Theme.checkGlyphInk : Theme.tutorialLaterInk))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.tutorialSwitchGap) {
                VStack(alignment: .leading, spacing: Theme.tutorialHintGap) {
                    Text(model.text(step))
                        .font(.system(size: Theme.tutorialText, weight: now ? .medium : .regular))
                        .strikethrough(done)
                        .foregroundStyle(ink.opacity(done || skipped ? Theme.tickedInk : now ? 1 : Theme.secondaryInk))
                        .fixedSize(horizontal: false, vertical: true)
                    if now, let hint = model.hint {
                        Text(hint)
                            .font(.system(size: Theme.tutorialHint))
                            .foregroundStyle(ink.opacity(Theme.secondaryInk))
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                }
                .accessibilityElement(children: .combine)
                // Done, now or next is said in words, never by the glyph or the ink alone.
                .accessibilityLabel("\(done ? "Done" : skipped ? "Skipped" : now ? "Now" : "Next"): \(model.text(step))\(now ? model.hint.map { ". \($0)" } ?? "" : "")")
                // Its own element, outside the step's words, so VoiceOver can reach and flip it.
                if now, model.showsTapSwitch { tapSwitch(ink: ink).transition(.opacity) }
                if now, step == .dictate {
                    note(TutorialModel.listVoice, ink: ink)
                    skipStep(ink: ink).transition(.opacity)
                }
                if now, step == .make, model.showsBackdropControls {
                    BoardBackdropControls(place: .card(ink: ink), tint: $model.backdrop.tint,
                                          frosting: $model.backdrop.frosting)
                    note(TutorialModel.backdropNote, ink: ink)
                }
            }
        }
    }

    /// The fold (visual pass block 7): what leaves fades out first, what comes fades in after it. Reduce Motion: none.
    private func fold(_ reduced: Bool) -> AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(
            insertion: .opacity.animation(Motion.spring(Motion.values.tutorialTick).delay(Motion.seconds(Motion.tutorialFoldOut))),
            removal: .opacity.animation(Motion.easeOut(Motion.tutorialFoldOut)))
    }

    /// The six steps, done: one ticked row in the look a done step has.
    private func basicsRow(ink: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.tutorialGlyphGap) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: Theme.tutorialText * Theme.checkGlyphScale))
                .foregroundStyle(ink.opacity(Theme.checkGlyphInk))
                .accessibilityHidden(true)
            Text(TutorialModel.basicsLabel)
                .font(.system(size: Theme.tutorialText))
                .strikethrough()
                .foregroundStyle(ink.opacity(Theme.tickedInk))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Done: \(TutorialModel.basicsLabel)")
    }

    /// "More to try": optional rows, all open at once. A small line in the hint's style heads them; it is
    /// not a heading for VoiceOver (the title is the only one).
    private func more(ink: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.tutorialRowGap) {
            VStack(alignment: .leading, spacing: Theme.tutorialHintGap) {
                Text(TutorialModel.moreHeader)
                    .font(.system(size: Theme.tutorialHint))
                    .foregroundStyle(ink.opacity(Theme.secondaryInk))
                    .fixedSize(horizontal: false, vertical: true)
                if let hint = model.moreHint {
                    Text(hint)
                        .font(.system(size: Theme.tutorialHint))
                        .foregroundStyle(ink.opacity(Theme.secondaryInk))
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            ForEach(TutorialGuide.Extra.allCases, id: \.self) { extraRow($0, ink: ink) }
        }
        .padding(.top, Theme.tutorialMoreGap)
    }

    /// An extra: the checklist's row, in the ink a "now" row has, regular weight until
    /// its second stage, then medium, as the "now" row is. Ticked: the tick and the strike a done step has.
    private func extraRow(_ extra: TutorialGuide.Extra, ink: Color) -> some View {
        let stage = model.guide.stage(extra)
        let done = stage == .ticked, second = stage == .second
        // On a replay the rows show under the six steps from the start. Until the steps are done, a row not yet
        // begun is set as the steps' "next" rows are, so the step on now stays the loudest line on the card.
        let quiet = !model.guide.isComplete && stage == .first
        return HStack(alignment: .firstTextBaseline, spacing: Theme.tutorialGlyphGap) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: Theme.tutorialText * Theme.checkGlyphScale))
                .foregroundStyle(ink.opacity(quiet ? Theme.tutorialLaterInk : Theme.checkGlyphInk))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.tutorialHintGap) {
                Text(model.text(extra))
                    .font(.system(size: Theme.tutorialText, weight: second ? .medium : .regular))
                    .strikethrough(done)
                    .foregroundStyle(ink.opacity(done ? Theme.tickedInk : quiet ? Theme.secondaryInk : 1))
                    .fixedSize(horizontal: false, vertical: true)
                    // The second stage's words begin with "Now", so it is not said twice.
                    .accessibilityLabel(second ? model.text(extra) : "\(done ? "Done" : "To try"): \(model.text(extra))")
                if model.guide.isComplete, let tip = model.tip(extra) { note(tip, ink: ink) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The last page's one choice. The steps above it are ticked and struck, so it is set in full ink and
    /// apart from them: it is the only line on the page that still asks something.
    private func loginSwitch(ink: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.tutorialHintGap) {
            HStack(alignment: .center, spacing: Theme.tutorialGlyphGap) {
                Text(TutorialModel.loginLabel)
                    .font(.system(size: Theme.tutorialText, weight: .medium))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Toggle(TutorialModel.loginLabel, isOn: Binding(get: { model.login.on }, set: {
                    model.login.set($0)
                    model.loginNote = nil
                }))
                .toggleStyle(PaperSwitch(label: TutorialModel.loginLabel, ink: ink, knob: Theme.paper(0, scheme)))
                .accessibilityHint(model.loginNote ?? "Done keeps this choice.")
            }
            if let note = model.loginNote {
                Text(note)
                    .font(.system(size: Theme.tutorialHint))
                    .foregroundStyle(ink.opacity(Theme.secondaryInk))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(.top, Theme.tutorialLoginGap)
    }

    /// The way past the dictation step: the microphone may be off, or the room may be no place to speak. A bare
    /// word like the card's "Skip", set under the step it belongs to. Without it a person who refuses the
    /// microphone could not reach the last page.
    private func skipStep(ink: Color) -> some View {
        Button(action: skipDictation) {
            Text("Skip this step")
                .font(.system(size: Theme.tutorialHint, weight: .medium))
                .foregroundStyle(ink.opacity(Theme.secondaryInk))
                .underline()
                .frame(minHeight: Theme.footerTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Skip the dictation step")
    }

    /// The way out for someone whose Mac starts Dictation on a double-tap of Control: the switch, where the
    /// double-tap is taught (owner, Nov 17). The same setting as in Settings.
    private func tapSwitch(ink: Color) -> some View {
        HStack(alignment: .center, spacing: Theme.tutorialGlyphGap) {
            Text(model.tapNote)
                .font(.system(size: Theme.tutorialHint))
                .foregroundStyle(ink.opacity(Theme.secondaryInk))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle("Double-tap Control to open Ztickies", isOn: Binding(get: { model.doubleTap }, set: { model.setDoubleTap($0) }))
                .toggleStyle(PaperSwitch(label: "Double-tap Control to open Ztickies", ink: ink, knob: Theme.paper(0, scheme)))
                .accessibilityHint(model.tapNote)
        }
    }
}

/// A switch drawn in the sticky's own ink and paper: the card is a sticky, and the system's blue switch
/// would be the one thing on it that is not paper.
private struct PaperSwitch: ToggleStyle {
    /// What VoiceOver calls the switch.
    let label: String
    let ink: Color
    let knob: Color
    @Environment(\.accessibilityReduceMotion) private var systemReduced

    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        return Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(ink.opacity(on ? Theme.tutorialSwitchInk : Theme.tutorialSwitchOffInk))
                .frame(width: Theme.tutorialSwitchWidth, height: Theme.tutorialSwitchHeight)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(knob).padding(Theme.tutorialSwitchInset)
                }
                .animation(Motion.isReduced(system: systemReduced) ? nil : Motion.spring(Motion.values.tutorialTick), value: on)
                // Section 13: the target is 28 pt high, though the switch is drawn smaller.
                .frame(minHeight: Theme.footerTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { configuration.isOn.toggle() }
    }
}
