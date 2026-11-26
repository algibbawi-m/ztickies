import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Visual pass, design review: the marks in a card's top-trailing corner (pin, bell, out mark) sit a fixed gap of
/// ink apart, whatever each glyph's own margins in its frame.
struct CornerMarksTests {
    // pin.fill at 11 pt: a 13 pt frame with its ink 2 pt in from each side; bell.fill and the out mark: 1 pt.
    let pin = CornerMarks.Mark(frame: 13, inkLeading: 2, inkTrailing: 2)
    let bell = CornerMarks.Mark(frame: 13, inkLeading: 1, inkTrailing: 1)
    let out = CornerMarks.Mark(frame: 13, inkLeading: 1, inkTrailing: 1)

    @Test func eachMarkStartsTheGapPastItsNeighboursInk() {
        // Pin ink 2…11 from the corner; bell frame 14…27, ink 15…26; out frame 29…42, ink 30…41: 4 pt of ink apart.
        #expect(CornerMarks.offsets([pin, bell, out], gap: 4) == [0, 14, 29])
    }

    @Test func aMissingMarkLeavesNoRoom() {
        #expect(CornerMarks.offsets([bell, out], gap: 4) == [0, 15])
        #expect(CornerMarks.offsets([out], gap: 4) == [0])
        #expect(CornerMarks.offsets([], gap: 4) == [])
    }
}
