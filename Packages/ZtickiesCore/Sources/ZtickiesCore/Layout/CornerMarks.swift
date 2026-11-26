import CoreGraphics

/// The marks in a card's top-trailing corner, from the corner inward: the pin, the reminder's bell, the out mark
/// (visual pass, design review). Neighbouring marks sit `gap` of ink apart, whatever each glyph's own margins in its
/// frame.
public enum CornerMarks {
    /// One mark's frame width, and how far in from its frame's leading and trailing edges its ink starts.
    public struct Mark: Equatable, Sendable {
        public var frame: CGFloat
        public var inkLeading: CGFloat
        public var inkTrailing: CGFloat
        public init(frame: CGFloat, inkLeading: CGFloat, inkTrailing: CGFloat) {
            self.frame = frame
            self.inkLeading = inkLeading
            self.inkTrailing = inkTrailing
        }
    }

    /// Each mark's frame's trailing edge, measured from the first mark's, in the order given.
    public static func offsets(_ marks: [Mark], gap: CGFloat) -> [CGFloat] {
        var offsets: [CGFloat] = []
        var previous: (offset: CGFloat, mark: Mark)?
        for mark in marks {
            let offset = previous.map { $0.offset + $0.mark.frame - $0.mark.inkLeading + gap - mark.inkTrailing } ?? 0
            offsets.append(offset)
            previous = (offset, mark)
        }
        return offsets
    }
}
