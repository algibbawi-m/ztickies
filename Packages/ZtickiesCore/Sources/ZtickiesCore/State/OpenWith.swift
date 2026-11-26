import Foundation

/// "Open Ztickies with" (owner, Nov 17): the one way that opens Ztickies from the keyboard. Settings shows it
/// in one row, and that row is where it is changed. The hover and the menu bar icon open Ztickies as well;
/// they are not a choice here.
public enum OpenWith: String, CaseIterable, Sendable {
    /// Control, tapped twice.
    case doubleTap
    /// The recorded key shortcut, Control-Option-Z until another is recorded.
    case keys

    /// The choice is stored as the older switch "Double-tap Control to open Ztickies": on is `doubleTap`.
    public init(doubleTap: Bool) { self = doubleTap ? .doubleTap : .keys }
    public var storedAsDoubleTap: Bool { self == .doubleTap }

    /// Only the chosen way opens Ztickies. The other is not listened for at all.
    public func opens(by way: OpenWith) -> Bool { self == way }

    /// The choice Settings is left with when it closes. "Key shortcut" with no keys recorded would leave no
    /// way to open Ztickies from the keyboard (the owner found this, Nov 17), so it goes back to the double-tap.
    public func settled(recorded: Bool) -> OpenWith { self == .keys && !recorded ? .doubleTap : self }
}
