import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Visual pass, design review: the toolbar hugs its controls, with one end inset from the capsule's edge to the ink
/// of its first and of its last control.
struct ToolbarLayoutTests {
    // A bubble's ink fills its target; the gear's 17 pt of ink sits in a 28 pt target, 5.5 pt in from each side.
    let layout = ToolbarLayout(endInset: 13, gap: 10, leading: .init(target: 22, ink: 22),
                               trailing: .init(target: 28, ink: 17))

    @Test func widthIsTheControlsTheGapsAndOneInsetToTheInkAtEachEnd() {
        // 22 + 132 + 0 + 28 + 32 + 28 = 242; five gaps of 10; 13 before the first ink; 13 − 5.5 after the last target.
        #expect(layout.width(controls: [22, 132, 0, 28, 32, 28]) == 13 + 242 + 50 + 7.5)
    }

    @Test func aTargetWiderThanItsInkOverhangsTheInset() {
        #expect(layout.leadingPadding == 13)
        #expect(layout.trailingPadding == 7.5)
    }

    @Test func aTargetNeverOverhangsTheCapsule() {
        let wide = ToolbarLayout(endInset: 13, gap: 10, leading: .init(target: 22, ink: 22),
                                 trailing: .init(target: 60, ink: 10))
        #expect(wide.trailingPadding == 0)
        #expect(wide.width(controls: [22, 60]) == CGFloat(13 + 22 + 10 + 60))
    }

    @Test func oneControlHasNoGap() {
        #expect(layout.width(controls: [28]) == 13 + 28 + 7.5)
    }

    @Test func noControlsIsTheTwoInsets() {
        #expect(layout.width(controls: []) == 13 + 7.5)
    }
}
