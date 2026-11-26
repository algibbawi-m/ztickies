import SwiftUI
import ZtickiesCore

/// Where a search match comes from (visual pass block 6): a small tag in the board bubbles' language, drawn in ink on
/// the paper, never glass. A circle with the board's first letter (the bubbles' own letter rule), then the name, cut
/// short so the whole tag is never wider than its share of the card's side. VoiceOver hears the board in the card's
/// own sentence (", board Work"), so the tag is hidden from it.
struct BoardTag: View {
    let name: String
    let side: CGFloat
    let scheme: ColorScheme

    var body: some View {
        let ink = Theme.ink(scheme)
        HStack(spacing: Theme.boardTagGap) {
            Circle()
                .fill(ink.opacity(scheme == .dark ? Theme.boardTagFillDark : Theme.boardTagFill))
                .overlay {
                    if Theme.increasedContrast {
                        Circle().strokeBorder(ink.opacity(Theme.contrastEdge), lineWidth: Theme.boardTagEdgeWidth)
                    }
                }
                .overlay {
                    Text(BoardBubbleLayout.letter(for: name))
                        .font(.system(size: Theme.boardTagLetterFont, weight: .semibold))
                        .foregroundStyle(ink.opacity(Theme.secondaryInk))
                }
                .frame(width: Theme.boardTagBadge, height: Theme.boardTagBadge)
            Text(name)
                .font(.system(size: Theme.boardTagFont))
                .foregroundStyle(ink.opacity(Theme.boardTagNameInk))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: BoardTagLayout.nameWidth(cardSide: side, share: Theme.boardTagShare,
                                                          badge: Theme.boardTagBadge, gap: Theme.boardTagGap),
                       alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: true, vertical: false)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
