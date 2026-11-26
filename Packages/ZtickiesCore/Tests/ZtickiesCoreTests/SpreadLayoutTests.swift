import CoreGraphics
import Testing
@testable import ZtickiesCore

// Expected values come from DESIGN.md 7.3 (rule and checked capacities).
private let metrics = SpreadMetrics(sizes: [264, 232, 204, 180, 160], fallbackSize: 204, gap: 24,
                                    sideMargin: 64, bottomMargin: 48, gridTopOffset: 14 + 44 + 28,
                                    opticalCentre: 0.38)

private func layout(_ count: Int, _ width: CGFloat, _ height: CGFloat, inset: CGFloat, rtl: Bool = false) -> SpreadLayout {
    SpreadLayout(count: count, screenSize: CGSize(width: width, height: height), topInset: inset,
                 metrics: metrics, rightToLeft: rtl)
}

@Test func checkedCapacitiesFromTheDesignPickTheRightSize() {
    // 14-inch MacBook Pro, notch inset 32: 28 at the smallest size, 15 at 232.
    #expect(layout(28, 1512, 982, inset: 32).side == 160)
    #expect(layout(28, 1512, 982, inset: 32).scrolls == false)
    #expect(layout(15, 1512, 982, inset: 32).side == 232)
    #expect(layout(16, 1512, 982, inset: 32).side == 204)
    // 1920 × 1080 with a 24 pt menu bar: 45 / 21.
    #expect(layout(45, 1920, 1080, inset: 24).side == 160)
    #expect(layout(21, 1920, 1080, inset: 24).side == 232)
    // 2560 × 1440: 91 at the smallest size.
    #expect(layout(91, 2560, 1440, inset: 24).side == 160)
    #expect(layout(91, 2560, 1440, inset: 24).scrolls == false)
}

@Test func overfullSpreadScrollsAtTheFallbackSize() {
    let full = layout(29, 1512, 982, inset: 32)
    #expect(full.side == 204)
    #expect(full.scrolls)
    #expect(full.slots.count == 29)
    // Only cards that start above the screen's bottom are in the first viewport.
    #expect(full.firstViewportCount < 29)
    #expect(full.slots[full.firstViewportCount - 1].minY < 982)
    #expect(full.slots[full.firstViewportCount].minY >= 982)
}

@Test func emptyAndSingleCardLayouts() {
    let empty = layout(0, 1512, 982, inset: 32)
    #expect(empty.slots.isEmpty)
    #expect(empty.firstViewportCount == 0)
    let one = layout(1, 1512, 982, inset: 32)
    #expect(one.side == 264)
    // Centred across; 38 % of the free height below the grid top (118 = 32 + 86; 816 available).
    #expect(one.slots[0].minX == 624) // (1512 − 264) / 2
    #expect(abs(one.slots[0].minY - (118 + 0.38 * (816 - 264))) < 0.001)
    let two = layout(2, 1512, 982, inset: 32)
    #expect(two.slots[0].minX == 480) // (1512 − 552) / 2
    #expect(two.slots[1].minX == two.slots[0].maxX + 24)
    #expect(two.slots[0].minY == two.slots[1].minY)
}

@Test func exactPositionsKeepTheirCentresAndRemainReachableAfterTheGridShrinks() {
    let screen = CGSize(width: 1512, height: 982)
    let point = CGPoint(x: 1412.5, y: 1408.25)
    let lean = NoteLean(offsetX: 0.125, offsetY: -0.25, tiltDegrees: 2)
    let position = BoardPosition(center: point, canvasWidth: screen.width, layer: 1)
    let original = SpreadLayout(count: 2, screenSize: screen, topInset: 32, metrics: metrics,
                                positions: [position, nil], leans: [lean, lean])
    #expect(lean.center(in: original.slots[0]) == point)
    #expect(original.slots[1] == original.gridSlots[1])
    #expect(original.visibleIndices(scrollOffset: 0, leans: [lean, lean]) == [1])
    #expect(original.scrolls && original.contentHeight > point.y)

    let smaller = SpreadLayout(count: 1, screenSize: CGSize(width: 800, height: 650), topInset: 24, metrics: metrics,
                               positions: [position], leans: [lean])
    let shown = lean.center(in: smaller.slots[0])
    #expect(shown.y == point.y && shown.x < point.x && shown.x - smaller.side / 2 < 800)
    #expect(smaller.visibleIndices(scrollOffset: smaller.contentHeight - 650, leans: [lean]) == [0])
}

@Test func insertionKeepsTheOldSizeAndSlotsEvenWhenItNeedsAnotherRow() {
    let screen = CGSize(width: 1000, height: 650)
    let original = layout(2, screen.width, screen.height, inset: 24)
    let next = SpreadLayout(count: 3, screenSize: screen, topInset: 24, metrics: metrics,
                            retaining: [nil, original.slots[0], original.slots[1]])
    #expect(next.side == original.side)
    #expect(Array(next.slots.dropFirst()) == original.slots)
    #expect(next.slots[0].minY > original.slots[0].maxY)
    #expect(next.scrolls)
    #expect(GridKeys.select(from: 0, .up, layout: next) == 1)
    #expect(GridKeys.select(from: 1, .right, layout: next) == 2)

    let point = CGPoint(x: 200, y: 300)
    let position = BoardPosition(center: point, canvasWidth: screen.width, layer: 1)
    let lean = NoteLean(offsetX: 0, offsetY: 0, tiltDegrees: 0)
    let moved = SpreadLayout(count: 3, screenSize: screen, topInset: 24, metrics: metrics,
                             positions: [nil, position, nil], leans: [lean, lean, lean],
                             retaining: next.gridSlots.map(Optional.some))
    #expect(moved.gridSlots == next.gridSlots)
    #expect(lean.center(in: moved.slots[1]) == point)
}

@Test func lastRowIsLeftAlignedAndMirroredRightToLeft() {
    // Five cards at 264 make a four-column block 1128 wide, starting at 192.
    let ltr = layout(5, 1512, 982, inset: 32)
    #expect(ltr.columns == 4)
    #expect(ltr.slots[4].minX == 192)
    #expect(ltr.slots[4].minY == ltr.slots[0].maxY + 24)
    let rtl = layout(5, 1512, 982, inset: 32, rtl: true)
    #expect(rtl.slots[0].minX == 1056) // 192 + 3 × 288
    #expect(rtl.slots[4].minX == 1056)
}

@Test func singletonRunsKeepTheExistingGrid() {
    let runs = SpreadLayout(runs: Array(repeating: SpreadRun(count: 1), count: 12),
                            screenSize: CGSize(width: 1512, height: 982), topInset: 32, metrics: metrics)
    #expect(runs.slots == layout(12, 1512, 982, inset: 32).slots)
}

@Test func runsCanLeaveAnEmptySlotWithoutSplittingAcrossRows() {
    let fixed = SpreadMetrics(sizes: [204], fallbackSize: 204, gap: 24, sideMargin: 64,
                              bottomMargin: 48, gridTopOffset: 86, opticalCentre: 0.38)
    // 1016 wide gives four columns. The second pair starts on the next row,
    // leaving column four of the first row empty.
    let runs = [SpreadRun(count: 3), SpreadRun(count: 2)]
    let ltr = SpreadLayout(runs: runs, screenSize: CGSize(width: 1016, height: 800), topInset: 0, metrics: fixed)
    #expect(ltr.columns == 4)
    #expect(ltr.slots.count == 5)
    #expect(ltr.slots[3].minX == ltr.slots[0].minX)
    #expect(ltr.slots[3].minY == ltr.slots[0].maxY + 24)
    let rtl = SpreadLayout(runs: runs, screenSize: CGSize(width: 1016, height: 800), topInset: 0,
                           metrics: fixed, rightToLeft: true)
    #expect(rtl.slots[3].minX == rtl.slots[0].minX)
    #expect(rtl.slots[4].maxX + 24 == rtl.slots[3].minX)
}

@Test func longAndEmptyRunsDoNotLoseCards() {
    let result = SpreadLayout(runs: [SpreadRun(count: 0), SpreadRun(count: -1), SpreadRun(count: 90)],
                              screenSize: CGSize(width: 1512, height: 982), topInset: 32, metrics: metrics)
    #expect(result.slots == layout(90, 1512, 982, inset: 32).slots)
    #expect(result.scrolls)
}

@Test func scrollingReachesTheLastCardAndFindsOnlyTheCurrentViewport() {
    let result = layout(90, 1512, 982, inset: 32)
    #expect(result.contentHeight == result.slots.last!.maxY + 48)
    #expect(result.visibleIndices(scrollOffset: 0) == Array(0..<result.firstViewportCount))
    let end = result.visibleIndices(scrollOffset: result.contentHeight - 982)
    #expect(end.last == 89)
    #expect(end.first! > 0)
    // A card touching the top/bottom edge without intersecting is off screen.
    let bottomAtFirstRow = result.visibleIndices(scrollOffset: result.slots[0].maxY)
    #expect(!bottomAtFirstRow.contains(0))
    let firstBelow = result.slots[result.firstViewportCount]
    #expect(!result.visibleIndices(scrollOffset: firstBelow.minY - 982).contains(result.firstViewportCount))
    #expect(layout(0, 1512, 982, inset: 32).contentHeight == 982)
}

@Test func storedLeanOffsetsAreFractionsOfTheCardSide() {
    let lean = NoteLean(offsetX: 0.03, offsetY: -0.02, tiltDegrees: -1.75)
    let center = lean.center(in: CGRect(x: 100, y: 200, width: 204, height: 204))
    #expect(abs(center.x - 208.12) < 0.001)
    #expect(abs(center.y - 297.92) < 0.001)
    #expect(lean.tiltDegrees == -1.75)
}

@Test func viewportCullingIncludesStoredOffsetsAndShadowPadding() {
    let result = layout(90, 1512, 982, inset: 32)
    let movedOffscreen = NoteLean(offsetX: 0, offsetY: -10, tiltDegrees: 1)
    #expect(!result.visibleIndices(scrollOffset: 0, leans: [movedOffscreen]).contains(0))
    let boundary = result.slots[result.firstViewportCount].minY - 982
    #expect(result.visibleIndices(scrollOffset: boundary, padding: 36).contains(result.firstViewportCount))
    let end = result.contentHeight - 982
    #expect(!result.visibleIndices(scrollOffset: end).contains(0))
}
