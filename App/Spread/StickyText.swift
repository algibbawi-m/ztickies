import AppKit
import SwiftUI
import ZtickiesCore

/// A sticky's text as a card and a mini show it (DESIGN.md 8.3): the first line is the title, list lines hang
/// under their marker, a checkbox is a circle, a ticked line is struck through, a tag sits in a capsule.
struct StickyText: View {
    let lines: [CardLine]
    let size: CGFloat
    /// The distance from one baseline to the next.
    let lineHeight: CGFloat
    let scheme: ColorScheme
    /// Room kept clear at the end of the first line, for the pin.
    var titleClearance: CGFloat = 0

    var body: some View {
        let extra = Theme.lineExtra(size: size, lineHeight: lineHeight)
        let lists = numberRuns
        VStack(alignment: .leading, spacing: extra) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                row(line, title: index == 0, extra: extra, numbers: lists[index])
                    .padding(.trailing, index == 0 ? titleClearance : 0)
                    // A line that holds only a tag's smaller letters is still a full line.
                    .frame(maxWidth: .infinity, minHeight: Theme.naturalLineHeight(size), alignment: .leading)
                    .environment(\.layoutDirection, line.rightToLeft ? .rightToLeft : .leftToRight)
            }
        }
    }

    /// For each numbered line, the numbers of its whole list (the numbered lines next to it, as
    /// `ListRules.numberRun` finds them), so every line's words start at the list's column as in the editor.
    private var numberRuns: [Int: [Int]] {
        var result: [Int: [Int]] = [:]
        var start = 0
        while start < lines.count {
            var end = start
            var numbers: [Int] = []
            while end < lines.count, case .number(let value)? = lines[end].marker {
                numbers.append(value)
                end += 1
            }
            for index in start..<end { result[index] = numbers }
            start = max(end, start + 1)
        }
        return result
    }

    @ViewBuilder private func row(_ line: CardLine, title: Bool, extra: CGFloat, numbers: [Int]?) -> some View {
        let ink = Theme.ink(scheme)
        let words = words(line, title: title)
            .font(.system(size: size, weight: title ? .semibold : .regular))
            .foregroundStyle(ink.opacity(line.isTicked ? Theme.tickedInk : 1))
            .lineSpacing(extra)
            .textRenderer(InkMarks(ink: ink))
        if let marker = line.marker {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                mark(marker, ink: ink)
                    .frame(width: Theme.listColumn(marker, numbers: numbers, size: size), alignment: .leading)
                words
            }
        } else {
            words
        }
    }

    @ViewBuilder private func mark(_ marker: ListMarker, ink: Color) -> some View {
        switch marker {
        case .unchecked, .checked:
            Image(systemName: marker == .checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: size * Theme.checkGlyphScale))
                .foregroundStyle(ink.opacity(Theme.checkGlyphInk))
        case .bullet:
            Text(verbatim: "•").font(.system(size: size)).foregroundStyle(ink)
        case .number(let value):
            Text(verbatim: "\(value).").font(.system(size: size)).foregroundStyle(ink)
        }
    }

    private func words(_ line: CardLine, title: Bool) -> Text {
        // An empty line still takes a line's height.
        guard !line.runs.isEmpty else { return Text(verbatim: " ") }
        var result = Text(verbatim: "")
        for run in line.runs {
            var piece = Text(verbatim: run.text)
            if run.tag {
                piece = piece.font(.system(size: size * Theme.tagScale, weight: .medium)).customAttribute(TagMark())
            } else if run.bold {
                piece = piece.fontWeight(title ? .heavy : .bold)
            }
            if run.italic { piece = piece.italic() }
            if run.underline { piece = piece.underline() }
            if run.strike || line.isTicked { piece = piece.strikethrough() }
            if run.highlight { piece = piece.customAttribute(HighlightMark()) }
            // A colour chosen on purpose; faded like the ink on a ticked line.
            if let color = run.color { piece = piece.foregroundStyle(Color(nsColor: color).opacity(line.isTicked ? Theme.tickedInk : 1)) }
            result = Text("\(result)\(piece)")
        }
        return result
    }
}

struct TagMark: TextAttribute {}
struct HighlightMark: TextAttribute {}

/// Draws what text attributes cannot: the capsule behind a tag and the highlighter behind marked words.
struct InkMarks: TextRenderer {
    let ink: Color

    var displayPadding: EdgeInsets { EdgeInsets(top: 1, leading: Theme.tagReach + 1, bottom: 1, trailing: Theme.tagReach + 1) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var tag: CGRect?, highlight: CGRect?
            for run in line {
                let rect = run.typographicBounds.rect
                if run[TagMark.self] != nil {
                    // One tag can arrive as several runs; a second tag starts a new capsule after a gap.
                    if let open = tag, rect.minX - open.maxX < 0.5 { tag = open.union(rect) }
                    else { capsule(tag, in: &context); tag = rect }
                } else {
                    capsule(tag, in: &context); tag = nil
                }
                if run[HighlightMark.self] != nil {
                    highlight = highlight?.union(rect) ?? rect
                } else {
                    marker(highlight, in: &context); highlight = nil
                }
            }
            capsule(tag, in: &context)
            marker(highlight, in: &context)
            context.draw(line)
        }
    }

    private func capsule(_ rect: CGRect?, in context: inout GraphicsContext) {
        guard let rect else { return }
        let grown = rect.insetBy(dx: -Theme.tagReach, dy: -0.5)
        context.fill(Path(roundedRect: grown, cornerRadius: grown.height / 2, style: .continuous),
                     with: .color(ink.opacity(Theme.tagFill)))
    }

    private func marker(_ rect: CGRect?, in context: inout GraphicsContext) {
        guard let rect else { return }
        context.fill(Path(roundedRect: rect.insetBy(dx: -1, dy: 0), cornerRadius: Theme.highlightRadius),
                     with: .color(ink.opacity(Theme.editorHighlightOpacity)))
    }
}

/// The paper itself (DESIGN.md 8.1): flat colour, a soft light from the top, a hairline edge, and a shadow
/// that sits low, the way a real sticky hangs.
struct Paper: View {
    let colorIndex: Int
    let scheme: ColorScheme
    let radius: CGFloat
    var lifted = false
    /// It hangs under the pointer and listens: a fine ink line keeps it apart from the same colour under it.
    var hanging = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let edge = Theme.increasedContrast ? Theme.ink(scheme).opacity(Theme.contrastEdge)
            : hanging ? Theme.ink(scheme).opacity(Theme.hangingEdge) : Theme.paperEdge(scheme)
        let edgeWidth = Theme.increasedContrast ? Theme.contrastEdgeWidth
            : hanging ? Theme.hangingEdgeWidth : Theme.paperEdgeWidth
        shape.fill(Theme.paper(colorIndex, scheme))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(Theme.topLight(scheme)), .white.opacity(0)],
                                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: Theme.topLightDepth))))
            .overlay(shape.strokeBorder(edge, lineWidth: edgeWidth))
            .shadow(color: .black.opacity(Theme.contactShadow(scheme)), radius: Theme.contactShadowBlur / 2,
                    y: Theme.contactShadowY)
            .shadow(color: .black.opacity(lifted ? Theme.liftedShadow(scheme) : Theme.ambientShadow(scheme)),
                    radius: (lifted ? Theme.liftedShadowBlur : Theme.ambientShadowBlur) / 2,
                    y: lifted ? Theme.liftedShadowY : Theme.ambientShadowY)
    }
}

/// What is written on a card: its text, the fade at the foot of a long one, and the pin.
/// It has no paper of its own, so Focus can lay it on the paper that grows into the editor.
struct CardContent: View {
    let card: SpreadCard
    let side: CGFloat
    let scheme: ColorScheme

    var body: some View {
        let padding = Theme.cardPadding(side: side)
        let size = Theme.cardPreviewFont
        let text = StickyText(lines: card.lines, size: size, lineHeight: size * Theme.editorLineHeight, scheme: scheme,
                              titleClearance: card.pinned ? Theme.pinClearance : 0)
            .fixedSize(horizontal: false, vertical: true)
        Overflowing(text: text, bottom: padding, fade: Theme.cardOverflowFade, ink: Theme.ink(scheme))
            .padding([.top, .horizontal], padding)
            .frame(width: side, height: side, alignment: .topLeading)
            // Pinned is a glyph, never colour or position alone (DESIGN.md 8.2, 8.4).
            .overlay(alignment: .topTrailing) {
                if card.pinned {
                    Image(systemName: Theme.pinSymbol)
                        .font(.system(size: Theme.pinGlyph))
                        .foregroundStyle(Theme.ink(scheme).opacity(Theme.secondaryInk))
                        .padding(Theme.pinInset)
                }
            }
    }
}

/// Text that fits is shown whole. Text that does not runs to the paper's edge and fades out over the last
/// points (DESIGN.md 8.3: no ellipsis, no scroll bars).
struct Overflowing<Content: View>: View {
    let text: Content
    let bottom: CGFloat
    let fade: CGFloat
    let ink: Color

    var body: some View {
        ViewThatFits(in: .vertical) {
            text.padding(.bottom, bottom)
            if Theme.increasedContrast {
                // Section 13: no fade. The text is cut off cleanly and a glyph says there is more.
                Color.clear
                    .overlay(alignment: .top) { text }
                    .clipped()
                    .padding(.bottom, bottom + Theme.moreGlyph)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: Theme.moreGlyph, weight: .bold))
                            .foregroundStyle(ink.opacity(Theme.secondaryInk))
                            .padding(.bottom, bottom / 2)
                            .accessibilityHidden(true)
                    }
            } else {
                Color.clear
                    .overlay(alignment: .top) { text }
                    .clipped()
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
                        }
                    }
            }
        }
    }
}
