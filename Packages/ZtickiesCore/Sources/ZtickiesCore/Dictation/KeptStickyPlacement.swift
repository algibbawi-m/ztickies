import CoreGraphics
import Foundation

/// Per-Mac placement of a kept sticky. The note itself still lives entirely in the note store.
public struct KeptStickyPlacement: Codable, Equatable, Sendable {
    public let note: UUID
    public let frame: CGRect
    public let display: UInt32
    public let displayVisibleFrame: CGRect
    public let growth: OutStickyGeometry.Growth

    public init(note: UUID, frame: CGRect, display: UInt32, displayVisibleFrame: CGRect, growth: OutStickyGeometry.Growth) {
        self.note = note
        self.frame = frame
        self.display = display
        self.displayVisibleFrame = displayVisibleFrame
        self.growth = growth
    }

    public static func capture(_ out: OutStickies, placement: (OutStickies.Sticky, UUID) -> Self?) -> [Self] {
        out.stickies.reversed().compactMap { sticky in
            guard sticky.phase == .staying, let note = sticky.note else { return nil }
            return placement(sticky, note)
        }
    }

    public static func available(in saved: [Self], notes: Set<UUID>) -> [Self] {
        var seen: Set<UUID> = []
        return saved.filter { notes.contains($0.note) && seen.insert($0.note).inserted }
    }

    /// A missing display maps the paper's position within its old available travel to the new display.
    public func frame(on destination: UInt32, visible: CGRect) -> CGRect {
        if destination == display { return frame }
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        let x = Self.fraction(frame.minX - displayVisibleFrame.minX, over: displayVisibleFrame.width - frame.width)
        let y = Self.fraction(frame.minY - displayVisibleFrame.minY, over: displayVisibleFrame.height - frame.height)
        return CGRect(x: visible.minX + x * (visible.width - width), y: visible.minY + y * (visible.height - height),
                      width: width, height: height)
    }

    private static func fraction(_ offset: CGFloat, over travel: CGFloat) -> CGFloat {
        travel > 0 ? min(1, max(0, offset / travel)) : 0.5
    }
}
