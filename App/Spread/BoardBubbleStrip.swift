import SwiftUI
import ZtickiesCore

/// The shoe's board bubbles (visual pass block 1: workspace bubbles): one bubble per board, the open board as a
/// pill with its name, All boards, More when they do not all fit, and New Board. Then the hairline divider.
struct BoardBubbleStrip: View {
    let menu: BoardMenuState
    let metrics: BoardStripMetrics
    let commandHeld: Bool
    let reduced: Bool
    /// How often each bubble has taken in a card moved to its board (visual pass block 1: switching workspaces).
    var pulses: [BoardBubbleLayout.Item: Int] = [:]
    let action: (BoardCommand) -> Void

    var body: some View {
        HStack(spacing: Theme.shoeControlSpacing) {
            // Reduce Motion: no size animation; the old strip cross-fades into the new one.
            ZStack {
                row
                    .id(reduced ? AnyHashable(menu.selected) : AnyHashable(0))
                    .transition(.opacity)
            }
            .animation(reduced ? Motion.standard.easeInOut(Motion.boardBubbleFade) : nil, value: menu.selected)
            Rectangle()
                .fill(Color.primary.opacity(Theme.bubbleDividerOpacity))
                .frame(width: Theme.bubbleDividerWidth, height: Theme.bubbleDividerHeight)
                .accessibilityHidden(true)
        }
    }

    private var row: some View {
        HStack(spacing: Theme.bubbleGap) {
            ForEach(menu.shoeItems, id: \.self) { item in
                ShoeBubble(item: item, menu: menu, metrics: metrics, commandHeld: commandHeld, reduced: reduced,
                           pulses: pulses[item] ?? 0, action: action)
            }
        }
    }
}

private struct ShoeBubble: View {
    let item: BoardBubbleLayout.Item
    let menu: BoardMenuState
    let metrics: BoardStripMetrics
    let commandHeld: Bool
    let reduced: Bool
    /// How often this bubble has taken in a card moved to its board: it pulses when this goes up.
    let pulses: Int
    let action: (BoardCommand) -> Void
    @State private var hovered = false
    @State private var pressed = false

    var body: some View {
        let open = menu.isOpen(item)
        let shape = Capsule(style: .circular)
        ZStack {
            if open { pill } else { face }
        }
        .frame(width: open ? metrics.pillWidth : Theme.bubble, height: Theme.bubble)
        .background(shape.fill(Color.primary.opacity(fill(open: open))))
        .overlay(shape.strokeBorder(Color.primary.opacity(stroke(open: open)),
                                    style: StrokeStyle(lineWidth: Theme.bubbleStrokeWidth,
                                                       dash: item == .add ? Theme.bubbleAddDash : [])))
        .clipShape(shape)
        .overlay {
            BoardBubbleHit(item: item, state: menu, opensMenu: open,
                           speech: menu.speech(for: item, shortcuts: true), action: action,
                           pressed: { pressed = $0 }, hovered: { hovered = $0 })
        }
        .scaleEffect(pressed && !reduced ? Theme.bubblePressScale : 1)
        .opacity(pressed && reduced ? Theme.bubblePressDim : 1)
        .animation(Motion.easeOut(Motion.values.press), value: pressed)
        // A card moved to this board has arrived: one pulse, up and back on the same spring. Never under Reduce
        // Motion (the model does not count a pulse then).
        .phaseAnimator([1, Theme.bubblePulseScale], trigger: pulses) { content, scale in
            content.scaleEffect(scale)
        } animation: { _ in
            Motion.spring(Motion.values.bubblePulse)
        }
    }

    /// The open board's name, and nothing else: a bubble grown wide, not a pop-up button.
    private var pill: some View {
        Text(menu.name(of: item))
            .font(.system(size: Theme.bubblePillFont, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: metrics.nameWidth, alignment: .leading)
            .padding(.horizontal, Theme.bubblePillPadding)
            .fixedSize()
            .accessibilityHidden(true)
    }

    /// A letter or a glyph; while Command is held, the number that Command picks it with.
    private var face: some View {
        ZStack {
            symbol.opacity(number != nil && commandHeld ? 0 : 1)
            if let number {
                Text(number)
                    .font(.system(size: Theme.bubbleLetterFont, weight: .medium))
                    .foregroundStyle(.secondary)
                    .opacity(commandHeld ? 1 : 0)
            }
        }
        .animation(Motion.standard.easeInOut(Motion.boardBubbleFade), value: commandHeld)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var symbol: some View {
        switch item {
        case .board:
            Text(BoardBubbleLayout.letter(for: menu.name(of: item)))
                .font(.system(size: Theme.bubbleLetterFont, weight: .medium))
                .foregroundStyle(.secondary)
        case .all:
            Image(systemName: Theme.bubbleAllGlyph)
                .font(.system(size: Theme.bubbleGlyphFont))
                .foregroundStyle(.secondary)
        case .more:
            Image(systemName: "ellipsis")
                .font(.system(size: Theme.bubbleGlyphFont))
                .foregroundStyle(.secondary)
        case .add:
            Image(systemName: Theme.bubbleAddGlyph)
                .font(.system(size: Theme.bubbleGlyphFont, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var number: String? {
        switch item {
        case .board(let index): index < 9 ? String(index + 1) : nil
        case .all: "0"
        case .more, .add: nil
        }
    }

    private func fill(open: Bool) -> Double {
        if open { return hovered ? Theme.bubbleStrongestFill : Theme.bubbleStrongFill }
        if item == .all || item == .add { return hovered ? Theme.bubbleStrongFill : 0 }
        return hovered ? Theme.bubbleStrongFill : Theme.bubbleFill
    }

    private func stroke(open: Bool) -> Double {
        if Theme.increasedContrast { return Theme.bubbleContrastStroke }
        return (item == .all && !open) || item == .add ? Theme.bubbleAllStroke : 0
    }
}
