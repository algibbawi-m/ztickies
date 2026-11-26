import AppKit
import SwiftUI
import ZtickiesCore

// Visual pass block 4: Done pile. The toolbar's Done control, the toolbar inside the pile, the Delete now confirmation,
// and the picture of a card's foot whose tick was clicked. All in the bubbles' language: plain capsules of
// `Color.primary` on the shoe's glass, no stock button chrome.

/// A press shrinks a bubble a little, as the board bubbles do; under Reduce Motion it dims instead.
struct BubblePress: ButtonStyle {
    let reduced: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? Theme.bubblePressScale : 1)
            .opacity(configuration.isPressed && reduced ? Theme.bubblePressDim : 1)
            .animation(Motion.easeOut(Motion.values.press), value: configuration.isPressed)
    }
}

/// The toolbar's Done control: the circled tick and how many stickies are done, in a plain capsule. It pulses once
/// when a card marked Done arrives in it.
struct DoneControl: View {
    let count: Int
    let width: CGFloat
    let reduced: Bool
    let pulses: Int
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = Capsule(style: .circular)
        Button(action: open) {
            HStack(spacing: Theme.doneControlGap) {
                Image(systemName: Theme.doneGlyph)
                    .font(.system(size: Theme.doneControlGlyphFont, weight: .medium))
                Text(verbatim: "\(count)")
                    .font(.system(size: Theme.doneControlFont, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .frame(width: width, height: Theme.bubble)
            .background(shape.fill(Color.primary.opacity(hovered ? Theme.doneControlHoverFill : Theme.doneControlFill)))
            .overlay(shape.strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                        lineWidth: Theme.bubbleStrokeWidth))
            .contentShape(shape)
        }
        .buttonStyle(BubblePress(reduced: reduced))
        .onHover { hovered = $0 }
        // A card marked Done has arrived: one pulse, up and back, as a board's bubble takes a moved card. Never under
        // Reduce Motion (the model does not count a pulse then).
        .phaseAnimator([1, Theme.bubblePulseScale], trigger: pulses) { content, scale in
            content.scaleEffect(scale)
        } animation: { _ in
            Motion.spring(Motion.values.bubblePulse)
        }
        .accessibilityLabel("Done pile")
        .accessibilityValue(count == 1 ? "1 sticky" : "\(count) stickies")
        .help("Done (\(count))")
    }

    /// The first done sticky: the control fades and grows in, so the card has somewhere to go. Reduce Motion: a fade.
    static func transition(reduced: Bool) -> AnyTransition {
        let fade = AnyTransition.opacity.animation(Motion.easeOut(Motion.doneControlAppear))
        return reduced ? fade : AnyTransition.scale(scale: Theme.doneControlAppearScale).combined(with: .opacity)
            .animation(Motion.easeOut(Motion.doneControlAppear))
    }

    /// The capsule's width for this count, measured in AppKit: the tick, the gap and the digits, with the padding.
    static func width(count: Int) -> CGFloat {
        let font = NSFont.systemFont(ofSize: Theme.doneControlFont, weight: .medium)
        let digits = ("\(count)" as NSString).size(withAttributes: [.font: font]).width
        return ceil(2 * Theme.doneControlPadding + glyphWidth + Theme.doneControlGap + digits)
    }

    private static let glyphWidth: CGFloat = {
        NSImage(systemSymbolName: Theme.doneGlyph, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.doneControlGlyphFont, weight: .medium))?
            .size.width ?? Theme.doneControlGlyphFont
    }()
}

/// The toolbar inside the pile, after the board bubbles: Back and the Done count.
struct DonePileBar: View {
    let count: Int
    let reduced: Bool
    let back: () -> Void
    @State private var backHovered = false

    var body: some View {
        HStack(spacing: Theme.shoeControlSpacing) { content }
    }

    @ViewBuilder private var content: some View {
        let circle = Capsule(style: .circular)
        Button(action: back) {
            Image(systemName: Theme.donePileBackGlyph)
                .font(.system(size: Theme.donePileBackGlyphFont, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: Theme.bubble, height: Theme.bubble)
                .background(circle.fill(Color.primary.opacity(backHovered ? Theme.bubbleStrongFill : Theme.bubbleFill)))
                .overlay(circle.strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                             lineWidth: Theme.bubbleStrokeWidth))
                .contentShape(circle)
        }
        .buttonStyle(BubblePress(reduced: reduced))
        .onHover { backHovered = $0 }
        .accessibilityLabel("Back to the board")
        .help("Back")
        HStack(alignment: .firstTextBaseline, spacing: Theme.donePileTitleGap) {
            Text("Done")
                .font(.system(size: Theme.donePileTitleFont, weight: .semibold))
            Text(verbatim: "\(count)")
                .font(.system(size: Theme.donePileTitleFont))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Done, \(count == 1 ? "1 sticky" : "\(count) stickies")")
        .accessibilityAddTraits(.isHeader)
    }

    /// The title and its count, measured in AppKit, so the toolbar can hug the bar (visual pass, design review).
    static func titleWidth(count: Int) -> CGFloat {
        let title = ("Done" as NSString)
            .size(withAttributes: [.font: NSFont.systemFont(ofSize: Theme.donePileTitleFont, weight: .semibold)]).width
        let digits = ("\(count)" as NSString)
            .size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: Theme.donePileTitleFont, weight: .regular)])
            .width
        return ceil(title + Theme.donePileTitleGap + digits)
    }
}

/// The prompt uses the same toolbar position as the board-name question.
struct DeleteDoneQuestion: Equatable {
    static let line = "Permanently delete this sticky?"
    let id: UUID
    let width: CGFloat

    init(id: UUID) {
        self.id = id
        let line = (Self.line as NSString)
            .size(withAttributes: [.font: NSFont.systemFont(ofSize: Theme.clearDoneBarFont)]).width
        let chipFont = NSFont.systemFont(ofSize: Theme.reminderChipFont, weight: .medium)
        let chips = ["Cancel", "Delete now"].reduce(CGFloat(0)) { total, word in
            total + ceil((word as NSString).size(withAttributes: [.font: chipFont]).width) + Theme.reminderChipSlack
                + 2 * Theme.reminderChipPadding
        }
        width = ceil(Theme.clearDoneBarInset + line + Theme.clearDoneBarSpacing + chips + Theme.reminderChipGap
                     + Theme.clearDoneBarEndInset)
    }
}

/// Escape or a click away cancels. Return has no destructive default.
struct DeleteDoneBar: View {
    let question: DeleteDoneQuestion
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        HStack(spacing: Theme.clearDoneBarSpacing) {
            Text(DeleteDoneQuestion.line)
                .font(.system(size: Theme.clearDoneBarFont))
                .lineLimit(1)
                .fixedSize()
            HStack(spacing: Theme.reminderChipGap) {
                QuestionChip(title: "Cancel", filled: false, action: cancel)
                QuestionChip(title: "Delete now", filled: true, action: confirm)
                    .accessibilityHint("Permanently deletes this sticky")
            }
        }
        .padding(.leading, Theme.clearDoneBarInset)
        .padding(.trailing, Theme.clearDoneBarEndInset)
        .frame(width: question.width, height: Theme.clearDoneBarHeight, alignment: .leading)
        // The one true capsule for every layer, as the chips are: `Capsule()` is continuous, and its flattened round
        // ends read as a short straight edge (visual pass, design review).
        .chromeSurface(Capsule(style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Delete sticky")
    }

    /// Grows from its top-trailing corner, under the toolbar, with a fade; goes with a fade. Reduce Motion: the fades.
    static func transition(reduced: Bool, rightToLeft: Bool) -> AnyTransition {
        let fadeIn = AnyTransition.opacity.animation(Motion.easeOut(Motion.clearDoneAppear))
        let grow = AnyTransition.scale(scale: Theme.clearDoneBarAppearScale, anchor: rightToLeft ? .topLeading : .topTrailing)
            .combined(with: .opacity).animation(Motion.easeOut(Motion.clearDoneAppear))
        return .asymmetric(insertion: reduced ? fadeIn : grow,
                           removal: AnyTransition.opacity.animation(Motion.easeOut(Motion.clearDoneDisappear)))
    }
}

/// One answer in the question bar, drawn as the reminder chips: quiet, or filled as the chosen chip is.
private struct QuestionChip: View {
    let title: String
    let filled: Bool
    let action: () -> Void

    var body: some View {
        let shape = Capsule(style: .circular)
        Button(action: action) {
            Text(title)
                .font(.system(size: Theme.reminderChipFont, weight: .medium))
                .foregroundStyle(filled ? Color.primary : Color.primary.opacity(Theme.quietChipLabel))
                .lineLimit(1)
                .padding(.horizontal, Theme.reminderChipPadding)
                .frame(height: Theme.reminderChipHeight)
                .background(shape.fill(Color.primary.opacity(filled ? Theme.reminderChipChosenFill : Theme.reminderChipFill)))
                .overlay(shape.strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                            lineWidth: Theme.bubbleStrokeWidth))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(title)
        .help(title)
    }
}

/// What a card's foot showed when its tick was clicked, for the picture that flies into the Done control: the
/// words at its leading end and the glyphs at its trailing end, the last of them the tick.
struct FlyingFooter: Equatable {
    var leading: String?
    var glyphs: [String]
}

/// The foot of a card whose tick was clicked, drawn on its flying picture: as the hover footer, with no buttons, the
/// tick filled. It pops once to `Theme.doneTickPopScale` and back; under Reduce Motion it only fills.
struct FlyingFooterView: View {
    @Environment(\.colorScheme) private var scheme
    let footer: FlyingFooter
    let card: SpreadCard
    let side: CGFloat
    let reduced: Bool
    @State private var pops = 0

    var body: some View {
        let ink = Theme.ink(scheme)
        let paper = Theme.paper(card.colorIndex, scheme)
        HStack(spacing: 0) {
            if let leading = footer.leading {
                // As the resting foot: on a card with a board tag the leading words give way to the tag (visual
                // pass, design review), here in the air as on the board.
                Text(leading)
                    .font(.system(size: Theme.footerFont))
                    .foregroundStyle(ink.opacity(card.boardName == nil ? Theme.secondaryInk : 0))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 2)
            ForEach(Array(footer.glyphs.enumerated()), id: \.offset) { index, symbol in
                let tick = index == footer.glyphs.count - 1
                Image(systemName: tick ? Theme.doneFilledGlyph : symbol)
                    .font(.system(size: Theme.footerGlyph, weight: .medium))
                    .foregroundStyle(ink.opacity(Theme.secondaryInk))
                    .phaseAnimator([1, tick && !reduced ? Theme.doneTickPopScale : 1], trigger: pops) { glyph, scale in
                        glyph.scaleEffect(scale)
                    } animation: { _ in
                        Motion.spring(Motion.doneTickPop)
                    }
                    .frame(width: Theme.footerTarget, height: Theme.footerTarget)
            }
        }
        .padding(.leading, Theme.cardPadding(side: side))
        .padding(.trailing, Theme.cardPadding(side: side) - Theme.footerTrailingPull)
        .frame(height: Theme.footerHeight)
        .frame(maxWidth: .infinity)
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [paper.opacity(0), paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: Theme.footerFade)
                paper
            }
            .padding(.top, -Theme.footerFade)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius(side: side), style: .continuous))
        .onAppear { pops += 1 }
    }
}
