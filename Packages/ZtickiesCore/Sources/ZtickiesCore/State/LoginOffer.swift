import Foundation

/// The switch on the tutorial's last page, "Open Ztickies when you log in" (owner, Nov 17), as a rule with
/// no window and no login item. A first launch shows it on, as an offer: nothing is registered until the
/// person finishes the page. A replay shows what the Mac holds.
public struct LoginOffer: Equatable, Sendable {
    /// What the switch shows.
    public private(set) var on: Bool
    /// What the Mac held when it was last looked at.
    private var held: Bool

    /// - replay: started from Settings, not by the first launch.
    /// - registered: the Mac holds Ztickies as a login item now.
    public init(replay: Bool, registered: Bool) {
        on = replay ? registered : true
        held = registered
    }

    /// The person flipped the switch on the card.
    public mutating func set(_ on: Bool) { self.on = on }

    /// Settings reports every change of any setting. Only a change of the login item itself moves the
    /// switch: the person then made the choice in Settings, and the card shows it.
    public mutating func follow(registered: Bool) {
        guard registered != held else { return }
        held = registered
        on = registered
    }

    /// What leaving the card asks of the Mac: true to register, false to remove, nil to leave it as it is.
    /// - finished: the last page was closed with Done. Skip asks for nothing.
    public func change(finished: Bool, registered: Bool) -> Bool? {
        finished && on != registered ? on : nil
    }
}
