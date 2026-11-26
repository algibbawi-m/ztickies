import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Visual pass block 2: the Remind Me bar sits centred under its sticky, above it when there is no room below, and
/// never past the screen's margins.
struct ReminderBarLayoutTests {
    let size = CGSize(width: 340, height: 120)
    /// The screen less its margins: 16 at the sides and bottom, the top inset and 16 at the top.
    let bounds = CGRect(x: 16, y: 40, width: 1408, height: 844)

    @Test func sitsCentredUnderTheSticky() {
        let sticky = CGRect(x: 400, y: 200, width: 232, height: 232)
        let place = ReminderBarLayout.place(near: sticky, size: size, gap: 10, within: bounds)
        #expect(place.frame == CGRect(x: 346, y: 442, width: 340, height: 120))
        #expect(!place.above)
    }

    @Test func sitsAboveWhenThereIsNoRoomBelow() {
        let sticky = CGRect(x: 400, y: 700, width: 232, height: 160)
        let place = ReminderBarLayout.place(near: sticky, size: size, gap: 10, within: bounds)
        #expect(place.frame == CGRect(x: 346, y: 570, width: 340, height: 120))
        #expect(place.above)
    }

    @Test func staysInsideTheLeadingAndTrailingMargins() {
        let leading = CGRect(x: 0, y: 200, width: 160, height: 160)
        #expect(ReminderBarLayout.place(near: leading, size: size, gap: 10, within: bounds).frame.minX == 16)
        let trailing = CGRect(x: 1360, y: 200, width: 160, height: 160)
        #expect(ReminderBarLayout.place(near: trailing, size: size, gap: 10, within: bounds).frame.maxX == 1424)
    }

    @Test func staysInsideTheTopAndBottomMarginsWhenNeitherSideHasRoom() {
        // A sticky as tall as the room: the bar goes to the side with more room and is held inside the margins.
        let tall = CGRect(x: 400, y: 30, width: 232, height: 800)
        let below = ReminderBarLayout.place(near: tall, size: size, gap: 10, within: bounds)
        #expect(!below.above)
        #expect(below.frame.maxY == 884)
        let high = CGRect(x: 400, y: 120, width: 232, height: 800)
        let above = ReminderBarLayout.place(near: high, size: size, gap: 10, within: bounds)
        #expect(above.above)
        #expect(above.frame.minY == 40)
    }

    @Test func keepsTheChosenSideWhenTheBarGrows() {
        // Opened above the sticky, then grown: it still ends 10 above the sticky and grows upward.
        let sticky = CGRect(x: 400, y: 700, width: 232, height: 160)
        let grown = CGSize(width: 340, height: 300)
        let place = ReminderBarLayout.place(near: sticky, size: grown, gap: 10, within: bounds, above: true)
        #expect(place.frame == CGRect(x: 346, y: 390, width: 340, height: 300))
        #expect(place.above)
        // Opened below and grown past the bottom margin: held inside it.
        let low = CGRect(x: 400, y: 400, width: 232, height: 232)
        let held = ReminderBarLayout.place(near: low, size: grown, gap: 10, within: bounds, above: false)
        #expect(held.frame.maxY == 884)
        #expect(!held.above)
    }
}
