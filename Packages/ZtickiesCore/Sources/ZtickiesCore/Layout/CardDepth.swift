/// How far forward a card is drawn on the board, for the moment. A card's saved layer orders the cards at rest;
/// this lifts one in front of them while something happens to it, and changes nothing that is saved.
public enum CardDepth: Int, Comparable, Sendable {
    /// Nothing is going on: the saved layer decides.
    case resting
    /// The pointer is on it. With free placement stickies can overlap, and the one pointed at comes in front, so
    /// a partly covered sticky can be read, opened and picked up by the part of it that shows.
    case pointed
    /// Ready to trade places with the carried card, or on its way home after the drop.
    case trading
    /// In the hand, or landing.
    case carried

    public static func of(carried: Bool, trading: Bool, pointed: Bool) -> CardDepth {
        carried ? .carried : trading ? .trading : pointed ? .pointed : .resting
    }

    public static func < (left: CardDepth, right: CardDepth) -> Bool { left.rawValue < right.rawValue }
}
