import CoreGraphics

/// How wide the toolbar (the shoe, and the Done pile's bar) is (visual pass, design review): the controls actually
/// present, one gap between each two, and one end inset at each end, measured from the capsule's edge to the ink of
/// the first and of the last control. No floor: the toolbar hugs its controls.
public struct ToolbarLayout: Equatable, Sendable {
    /// An end control: its click target and the width of its ink inside it, centred.
    public struct End: Equatable, Sendable {
        public var target: CGFloat
        public var ink: CGFloat
        public init(target: CGFloat, ink: CGFloat) {
            self.target = target
            self.ink = ink
        }
        /// How far the target reaches past its ink on each side.
        var overhang: CGFloat { max(0, (target - ink) / 2) }
    }

    public var endInset: CGFloat
    public var gap: CGFloat
    public var leading: End
    public var trailing: End

    public init(endInset: CGFloat, gap: CGFloat, leading: End, trailing: End) {
        self.endInset = endInset
        self.gap = gap
        self.leading = leading
        self.trailing = trailing
    }

    /// From the capsule's edge to the first control's target. A target wider than its ink overhangs the inset,
    /// never the capsule.
    public var leadingPadding: CGFloat { max(0, endInset - leading.overhang) }
    public var trailingPadding: CGFloat { max(0, endInset - trailing.overhang) }

    /// `controls`: each control's width, in order, the first and the last as their targets.
    public func width(controls: [CGFloat]) -> CGFloat {
        leadingPadding + controls.reduce(0, +) + CGFloat(max(0, controls.count - 1)) * gap + trailingPadding
    }
}
