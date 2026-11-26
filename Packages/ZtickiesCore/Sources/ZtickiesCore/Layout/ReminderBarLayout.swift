import CoreGraphics

/// Where the Remind Me bar sits (visual pass block 2: Reminders): centred under its sticky, a gap below it, or
/// above it when there is no room below, and never past the screen's margins. Top-left coordinates.
public enum ReminderBarLayout {
    public struct Place: Equatable, Sendable {
        public let frame: CGRect
        /// The bar is above the sticky: it grows upward.
        public let above: Bool
    }

    /// `bounds`: the screen less its margins. `above`: the side chosen when the bar opened, kept while it grows;
    /// nil chooses below when the bar fits there, above when it fits there, else the side with more room.
    public static func place(near sticky: CGRect, size: CGSize, gap: CGFloat, within bounds: CGRect,
                             above: Bool? = nil) -> Place {
        let x = min(max(bounds.minX, sticky.midX - size.width / 2), max(bounds.minX, bounds.maxX - size.width))
        let below = sticky.maxY + gap
        let overTop = sticky.minY - gap - size.height
        let side: Bool
        if let above {
            side = above
        } else if below + size.height <= bounds.maxY {
            side = false
        } else if overTop >= bounds.minY {
            side = true
        } else {
            side = (sticky.minY - gap) - bounds.minY > bounds.maxY - below
        }
        let wanted = side ? overTop : below
        let y = min(max(bounds.minY, wanted), max(bounds.minY, bounds.maxY - size.height))
        return Place(frame: CGRect(x: x, y: y, width: size.width, height: size.height), above: side)
    }
}
