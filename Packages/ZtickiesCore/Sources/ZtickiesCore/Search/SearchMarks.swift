import CoreGraphics
import Foundation

/// Visual pass block 6: the tag on a search match from another board. A small circle with the board's first letter
/// (`BoardBubbleLayout.letter(for:)`), a gap, then the board's name, cut short so the whole tag stays inside its share
/// of the card's side.
public enum BoardTagLayout {
    /// How wide the name may be: the tag's share of the card's side, less the circle and the gap. Never below zero.
    public static func nameWidth(cardSide: CGFloat, share: CGFloat, badge: CGFloat, gap: CGFloat) -> CGFloat {
        max(0, cardSide * share - badge - gap)
    }
}

/// The search field's words when it is empty.
public enum SearchPrompt {
    /// "Search all" when the search looks in more than one place (another board, or the done pile).
    public static func placeholder(boards: Int, done: Int) -> String {
        boards > 1 || done > 0 ? "Search all" : "Search"
    }
}
