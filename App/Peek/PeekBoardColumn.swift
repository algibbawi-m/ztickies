import SwiftUI
import ZtickiesCore

/// The peek's board bubbles (visual pass block 1: workspace bubbles): a column at the shelf's leading edge, no
/// names, no pill. Nothing here takes the keyboard or tracks a hover.
struct PeekBoardColumn: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let menu: BoardMenuState
    let action: (BoardCommand) -> Void
    let tracking: (Bool) -> Void

    var body: some View {
        VStack(spacing: Theme.peekBubbleGap) {
            ForEach(menu.peekItems, id: \.self) { item in
                PeekBubble(item: item, menu: menu, reduced: Motion.isReduced(system: reduceMotion),
                           action: action, tracking: tracking)
            }
        }
    }
}

private struct PeekBubble: View {
    let item: BoardBubbleLayout.Item
    let menu: BoardMenuState
    let reduced: Bool
    let action: (BoardCommand) -> Void
    let tracking: (Bool) -> Void
    @State private var pressed = false

    var body: some View {
        let open = menu.isOpen(item)
        let shape = Circle()
        face(open: open)
            .frame(width: Theme.peekBubble, height: Theme.peekBubble)
            .background(shape.fill(Color.primary.opacity(fill(open: open))))
            .overlay(shape.strokeBorder(Color.primary.opacity(stroke), lineWidth: Theme.bubbleStrokeWidth))
            .overlay {
                BoardBubbleHit(item: item, state: menu, opensMenu: false,
                               speech: menu.speech(for: item, shortcuts: false), action: action,
                               tracking: tracking, pressed: { pressed = $0 })
            }
            .scaleEffect(pressed && !reduced ? Theme.bubblePressScale : 1)
            .opacity(pressed && reduced ? Theme.bubblePressDim : 1)
            .animation(Motion.easeOut(Motion.values.press), value: pressed)
    }

    @ViewBuilder
    private func face(open: Bool) -> some View {
        switch item {
        case .board:
            Text(BoardBubbleLayout.letter(for: menu.name(of: item)))
                .font(.system(size: Theme.peekBubbleLetterFont, weight: open ? .semibold : .medium))
                .foregroundStyle(open ? .primary : .secondary)
                .accessibilityHidden(true)
        case .all:
            Image(systemName: Theme.bubbleAllGlyph)
                .font(.system(size: Theme.peekBubbleGlyphFont))
                .foregroundStyle(open ? .primary : .secondary)
                .accessibilityHidden(true)
        case .more, .add: // The peek never shows New Board.
            Image(systemName: "ellipsis")
                .font(.system(size: Theme.peekBubbleGlyphFont))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private func fill(open: Bool) -> Double {
        if open { return Theme.peekBubbleOpenFill }
        return item == .all ? 0 : Theme.bubbleFill
    }

    private var stroke: Double {
        if Theme.increasedContrast { return Theme.bubbleContrastStroke }
        return item == .all ? Theme.bubbleAllStroke : 0
    }
}
