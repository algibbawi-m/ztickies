import SwiftUI

/// The same hover cue on paper and on a sticky's glass controls. Passive floating windows supply the
/// pointer state from their hit test, while SwiftUI buttons can track it on their own.
struct StickyButtonHighlight: ViewModifier {
    let ink: Color
    var pointed: Bool? = nil
    var restingInk: Double = Theme.secondaryInk
    @State private var hovered = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if let pointed {
            appearance(content, pointed: pointed)
        } else {
            appearance(content, pointed: hovered)
                .onHover { hovered = $0 }
        }
    }

    private func appearance(_ content: Content, pointed: Bool) -> some View {
        content
            .foregroundStyle(ink.opacity(pointed ? 1 : restingInk))
            .background {
                Capsule()
                    .fill(ink.opacity(pointed ? Theme.doneControlHoverFill : 0))
                    .padding(.vertical, Theme.stickyButtonHighlightInset)
            }
            .contentShape(Rectangle())
    }
}

/// Nudge the ink inside its frame without moving the button's hit area or highlight.
struct StickyControlGlyph: View {
    @Environment(\.layoutDirection) private var direction
    let symbol: String
    let size: CGFloat
    var weight: Font.Weight? = .medium

    var body: some View {
        let offset = Theme.stickyGlyphOffset(symbol)
        Image(systemName: symbol)
            .font(.system(size: size, weight: weight))
            .offset(x: direction == .rightToLeft ? -offset.width : offset.width, y: offset.height)
    }
}
