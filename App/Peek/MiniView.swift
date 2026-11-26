import SwiftUI
import ZtickiesCore

/// One small sticky on the peek shelf (DESIGN.md 6): the card's paper and type, smaller, with no shadow of its own.
struct MiniView: View {
    @Environment(\.colorScheme) private var scheme
    let card: SpreadCard

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.miniRadius, style: .continuous)
        let text = StickyText(lines: card.lines, size: Theme.miniFont, lineHeight: Theme.miniLine, scheme: scheme,
                              titleClearance: card.pinned ? Theme.miniPinClearance : 0)
            .fixedSize(horizontal: false, vertical: true)
        Overflowing(text: text, bottom: Theme.miniPadding, fade: Theme.miniFade, ink: Theme.ink(scheme))
            .padding([.top, .horizontal], Theme.miniPadding)
            .frame(width: Theme.miniSide, height: Theme.miniSide, alignment: .topLeading)
        .background(shape.fill(Theme.paper(card.colorIndex, scheme)))
        .overlay(shape.strokeBorder(Theme.increasedContrast ? Theme.ink(scheme).opacity(Theme.contrastEdge) : Theme.paperEdge(scheme),
                                    lineWidth: Theme.increasedContrast ? Theme.contrastEdgeWidth : Theme.paperEdgeWidth))
        .overlay(alignment: .topTrailing) {
            if card.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: Theme.miniPinGlyph))
                    .foregroundStyle(Theme.ink(scheme).opacity(Theme.secondaryInk))
                    .padding(Theme.miniPinInset)
            }
        }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.accessibilityName)
    }
}

/// Where things sit inside a shelf of a given frame, in the same coordinate space as `shelf`.
/// The peek and the spread's hand-over both use it, so nothing moves when one takes over from the other.
enum ShelfLayout {
    /// The strip the minis scroll in: from the shelf's padding to the gap before the +.
    static func strip(in shelf: CGRect, showsBoard: Bool = false) -> CGRect {
        let boardSpace = showsBoard ? Theme.peekBubble + Theme.miniGap : 0
        let left = shelf.minX + Theme.peekPadding + boardSpace
        let right = shelf.maxX - Theme.peekPadding - Theme.plusPeek - Theme.plusShelfGap
        return CGRect(x: left, y: shelf.minY + Theme.peekPadding, width: max(0, right - left), height: Theme.miniSide)
    }

    /// The centre of mini `index` when the strip is scrolled by `scroll` points.
    static func miniCenter(_ index: Int, in shelf: CGRect, scroll: CGFloat, showsBoard: Bool = false) -> CGPoint {
        let strip = strip(in: shelf, showsBoard: showsBoard)
        return CGPoint(x: strip.minX + Theme.miniSide / 2 + CGFloat(index) * (Theme.miniSide + Theme.miniGap) - scroll,
                       y: strip.midY)
    }

    /// The centre of the board bubbles' column: at the leading edge, level with the minis.
    static func boardCenter(in shelf: CGRect) -> CGPoint {
        CGPoint(x: shelf.minX + Theme.peekPadding + Theme.peekBubble / 2, y: strip(in: shelf).midY)
    }

    static func plusCenter(in shelf: CGRect) -> CGPoint {
        CGPoint(x: shelf.maxX - Theme.peekPadding - Theme.plusPeek / 2, y: strip(in: shelf).midY)
    }

    /// The first-run hint sits in the middle of the room under the minis.
    static func hintCenter(in shelf: CGRect) -> CGPoint {
        CGPoint(x: shelf.midX, y: shelf.maxY - (Theme.peekPadding + Theme.peekHintHeight) / 2)
    }
}

/// The + button: an accent circle with a plus glyph (DESIGN.md 9). Flat accent fill, not glass,
/// because it sits on the shelf's glass and glass must never sit on glass (DESIGN.md 2.1).
struct PlusButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let diameter: CGFloat
    let glyph: CGFloat
    /// The New Board name bar's round button is drawn the same way with a check (visual pass block 1).
    var symbol = "plus"
    var label = "New sticky"
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let reduced = Motion.isReduced(system: reduceMotion)
        let lively = hovered && !reduced
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .semibold))
                .foregroundStyle(Self.glyphColor)
                // Under the pointer the plus makes a quarter turn (DESIGN.md 9). A check does not turn.
                .rotationEffect(.degrees(lively && symbol == "plus" ? 90 : 0))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Color.accentColor))
                .contentShape(Circle())
        }
        .buttonStyle(PlusPress(reduced: reduced))
        .scaleEffect(lively ? Theme.plusHoverScale : 1)
        .animation(Motion.spring(Motion.values.plusHover), value: lively)
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(label)
    }

    private static var glyphColor: Color {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        let luminance = 0.2126 * accent.redComponent + 0.7152 * accent.greenComponent + 0.0722 * accent.blueComponent
        return luminance > Theme.plusInkLuminance ? Theme.ink(.light) : .white
    }
}

/// The + gives under a press (DESIGN.md 9: scale 0.94).
private struct PlusPress: ButtonStyle {
    let reduced: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? Theme.plusPressScale : 1)
            .opacity(configuration.isPressed && reduced ? Theme.plusPressDim : 1)
            .animation(Motion.easeOut(Motion.values.press), value: configuration.isPressed)
    }
}

/// A mini on the shelf as a button. Under the pointer it rises, grows a little and comes to the front
/// (DESIGN.md 6). With Reduce Motion it stays put and its edge darkens.
struct MiniButton: View {
    @Environment(\.colorScheme) private var scheme
    let card: SpreadCard
    let reduced: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let lively = hovered && !reduced
        Button(action: action) {
            MiniView(card: card)
                .overlay {
                    if hovered && reduced {
                        RoundedRectangle(cornerRadius: Theme.miniRadius, style: .continuous)
                            .strokeBorder(Theme.ink(scheme).opacity(Theme.reducedHoverEdge), lineWidth: Theme.reducedHoverEdgeWidth)
                    }
                }
                .shadow(color: .black.opacity(lively ? Theme.miniHoverShadow : 0), radius: Theme.miniHoverShadowBlur / 2,
                        y: Theme.miniHoverShadowY)
        }
        .buttonStyle(.plain)
        .scaleEffect(lively ? Theme.miniHoverScale : 1)
        .offset(y: lively ? -Theme.miniHoverRise : 0)
        .animation(Motion.spring(Motion.values.miniHover), value: lively)
        .zIndex(hovered ? 1 : 0)
        .onHover { hovered = $0 }
        .accessibilityLabel(card.accessibilityName)
        .accessibilityHint("Opens this sticky in the spread")
    }
}
