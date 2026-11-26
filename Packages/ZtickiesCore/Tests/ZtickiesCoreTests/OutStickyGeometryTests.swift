import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Where a dictated sticky that stays out sits and how big it is (design 5.1; plan task 2). Expected values come
/// from the design's numbers: 264 wide, padding 12, 18 pt lines up to 13, a 28 pt drop whose top is 18 pt under the
/// pointer's tip, 12 pt above the tip when it grows up, 16 pt edge margin, never above T + 8, a 28 pt foot, the
/// hint 8 pt away, the away zone 110 pt either side and 72 pt under T, 64 pt of room in the window.
@Suite struct OutStickyGeometryTests {
    private let m = OutStickyMetrics(width: 264, padding: 12, line: 18, lines: 13, dropSize: 28, dropGap: 18,
                                     aboveGap: 12, margin: 16, topGap: 8, footHeight: 28, hintGap: 8,
                                     hintHeight: 36, awayHalfWidth: 110, awayDepth: 72, room: 64, radiusShare: 0.25,
                                     radiusLow: 10, radiusHigh: 17, beadWidth: 52, beadHeight: 12)

    // S: a 16-inch laptop screen. S2: a second screen to the left, with negative x. S3: a small screen.
    private let s = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private let v = CGRect(x: 0, y: 70, width: 1728, height: 1015)
    private let t: CGFloat = 32
    private let s2 = CGRect(x: -1440, y: 200, width: 1440, height: 900)
    private let v2 = CGRect(x: -1440, y: 200, width: 1440, height: 876)
    private let t2: CGFloat = 24
    private let s3 = CGRect(x: 0, y: 0, width: 800, height: 400)
    private let v3 = CGRect(x: 0, y: 0, width: 800, height: 370)
    private let t3: CGFloat = 30

    private func birth(_ x: CGFloat, _ y: CGFloat) -> OutStickyGeometry.Placement {
        OutStickyGeometry.birth(tip: CGPoint(x: x, y: y), screen: s, visible: v, topInset: t, metrics: m)
    }

    private func paper(_ p: OutStickyGeometry.Placement, _ height: CGFloat) -> CGRect {
        OutStickyGeometry.paperFrame(p, height: height, metrics: m)
    }

    @Test func keepingACardAlignsThePaperToItsTopEdge() {
        let card = CGRect(x: 300, y: 400, width: 200, height: 200)
        let kept = OutStickyGeometry.keptAtCard(card, visible: v, metrics: m)
        #expect(paper(kept, 42) == CGRect(x: 268, y: 558, width: 264, height: 42))
        let bottomCard = CGRect(x: 0, y: 40, width: 200, height: 80)
        let atBottom = OutStickyGeometry.keptAtCard(bottomCard, visible: v, metrics: m)
        #expect(OutStickyGeometry.paperFrame(atBottom, height: 42, foot: true, metrics: m).minY == v.minY + 16)
        #expect(paper(atBottom, 42).minX == v.minX + 16)
    }

    @Test func aTornOffStickyIsCentredOnTheReleasePoint() {
        let release = CGPoint(x: 864, y: 600)
        let frame = OutStickyGeometry.centredKeptFrame(at: release, height: 60, visible: v, metrics: m)
        #expect(frame == CGRect(x: 732, y: 570, width: 264, height: 60))
    }

    @Test func aTornOffStickyFitsAtEveryVisibleEdgeWithRoomForItsFoot() {
        func dropped(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            OutStickyGeometry.centredKeptFrame(at: CGPoint(x: x, y: y), height: 60, visible: v, metrics: m)
        }
        #expect(dropped(0, 600).minX == 16)
        #expect(dropped(1728, 600).maxX == 1712)
        #expect(dropped(864, 70).minY - m.footHeight == 86)
        #expect(dropped(864, 1085).maxY == 1069)
    }

    @Test(arguments: [OutStickyGeometry.Growth.down, .up])
    func restoringEitherGrowthDirectionKeepsTheSavedFrame(_ growth: OutStickyGeometry.Growth) {
        let saved = CGRect(x: 300, y: 400, width: 264, height: 60)
        let kept = OutStickyGeometry.keptAtFrame(saved, growth: growth, visible: v, metrics: m)
        #expect(paper(kept, 60) == saved)
        let taller = paper(kept, 78)
        #expect(growth == .up ? taller.minY == saved.minY : taller.maxY == saved.maxY)
    }

    @Test func thePaperIsOneToThirteenLinesTallAndTheFootAddsItsLine() {
        #expect(OutStickyGeometry.paperHeight(lines: 0, metrics: m) == 42)
        #expect(OutStickyGeometry.paperHeight(lines: 1, metrics: m) == 42)
        #expect(OutStickyGeometry.paperHeight(lines: 13, metrics: m) == 258)
        #expect(OutStickyGeometry.paperHeight(lines: 14, metrics: m) == 258)
        #expect(OutStickyGeometry.paperHeight(lines: 13, foot: true, metrics: m) == 286)
    }

    @Test func theRadiusIsAQuarterOfTheHeightBetweenTenAndSeventeen() {
        #expect(OutStickyGeometry.radius(height: 40, metrics: m) == 10)
        #expect(OutStickyGeometry.radius(height: 42, metrics: m) == 10.5)
        #expect(OutStickyGeometry.radius(height: 60, metrics: m) == 15)
        #expect(OutStickyGeometry.radius(height: 68, metrics: m) == 17)
        #expect(OutStickyGeometry.radius(height: 258, metrics: m) == 17)
    }

    @Test func atBirthItHangsUnderThePointerWithTheDropEighteenPointsUnderTheTip() {
        let p = birth(864, 600)
        #expect(p.grows == .down)
        #expect(p.edgeY == 568)
        let sheet = paper(p, 42)
        #expect(sheet == CGRect(x: 732, y: 526, width: 264, height: 42))
        let drop = OutStickyGeometry.dropFrame(sheet, metrics: m)
        #expect(drop == CGRect(x: 850, y: 554, width: 28, height: 28))
        let tipY: CGFloat = 600
        #expect(drop.maxY == tipY - 18)
    }

    @Test func with334PointsBelowTheTipItGrowsDownAndWithLessItGrowsUp() {
        #expect(birth(864, 404).grows == .down)
        let p = birth(864, 403.5)
        #expect(p.grows == .up)
        #expect(p.edgeY == 415.5)
        let sheet = paper(p, 42)
        #expect(sheet == CGRect(x: 732, y: 415.5, width: 264, height: 42))
        let drop = OutStickyGeometry.dropFrame(sheet, metrics: m)
        #expect(drop.midX == 864)
        #expect(drop.midY == 457.5)
    }

    @Test func nearASideItSlidesOnlyAsFarAsTheMargin() {
        #expect(paper(birth(148, 600), 42).minX == 16)
        #expect(birth(148, 600).centreX == 148)
        #expect(paper(birth(147, 600), 42).minX == 16)
        #expect(paper(birth(50, 600), 42).minX == 16)
        #expect(paper(birth(1700, 600), 42).maxX == 1712)
    }

    @Test func theDropsTopIsNeverAboveTPlusEight() {
        #expect(birth(864, 1095).edgeY == 1063)
        #expect(OutStickyGeometry.dropFrame(paper(birth(864, 1095), 42), metrics: m).maxY == 1077)
        #expect(birth(864, 1095.5).edgeY == 1063)
        #expect(birth(864, 1117).edgeY == 1063)
        #expect(birth(864, 1091).edgeY == 1059)
    }

    @Test func onASecondScreenToTheLeftTheSameRulesHold() {
        let side = OutStickyGeometry.birth(tip: CGPoint(x: -1430, y: 700), screen: s2, visible: v2, topInset: t2,
                                           metrics: m)
        #expect(paper(side, 42).minX == -1424)
        let low = OutStickyGeometry.birth(tip: CGPoint(x: -700, y: 533), screen: s2, visible: v2, topInset: t2,
                                          metrics: m)
        #expect(low.grows == .up)
    }

    @Test func onAScreenTooSmallForEitherSideTheBiggerRoomWinsAndCutsTheHeight() {
        let p = OutStickyGeometry.birth(tip: CGPoint(x: 400, y: 200), screen: s3, visible: v3, topInset: t3,
                                        metrics: m)
        // Down: the paper's top at 200 − 32 = 168, room to V.minY + 16 = 16 is 152. Up: the paper's bottom at
        // 200 + 12 = 212, its foot below to 184, room to the T + 8 limit (400 − 30 − 8 − 14 = 348) is 164.
        #expect(p.grows == .up)
        #expect(p.maxHeight == 164)
    }

    @Test func withRoomOnASideTheTallestPaperAndItsFootFit() {
        #expect(birth(864, 600).maxHeight == 286)
        #expect(birth(864, 403.5).maxHeight == 286)
    }

    @Test func clampedSlidesThePaperInsideTheVisibleAreaAndUnderTPlusEight() {
        let clamp = { (r: CGRect) in OutStickyGeometry.clamped(r, visible: v, screen: s, topInset: t, metrics: m) }
        #expect(clamp(CGRect(x: 1600, y: 500, width: 264, height: 100)) == CGRect(x: 1448, y: 500, width: 264, height: 100))
        #expect(clamp(CGRect(x: -50, y: 20, width: 264, height: 100)) == CGRect(x: 16, y: 86, width: 264, height: 100))
        let high = clamp(CGRect(x: 500, y: 1000, width: 264, height: 100))
        #expect(high == CGRect(x: 500, y: 963, width: 264, height: 100))
        #expect(OutStickyGeometry.dropFrame(high, metrics: m).maxY == 1077)
        // Already inside: unchanged.
        let inside = CGRect(x: 16, y: 86, width: 264, height: 100)
        #expect(clamp(inside) == inside)
    }

    @Test func theAwayZoneIs110PointsEitherSideOfTheMiddleAnd72UnderT() {
        let away = { (x: CGFloat, y: CGFloat, top: CGFloat) in
            OutStickyGeometry.inAwayZone(pointer: CGPoint(x: x, y: y), screen: self.s, topInset: top, metrics: self.m)
        }
        #expect(away(974, 1013, 32))
        #expect(!away(974.5, 1013, 32))
        #expect(!away(864, 1012.5, 32))
        #expect(away(754, 1117, 32))
        #expect(away(864, 1007, 38))
        #expect(!away(864, 1006.5, 38))
    }

    @Test func theAnchorIsTheTopMiddleOrUnderTheNotch() {
        #expect(OutStickyGeometry.anchor(screen: s, notchInset: 0) == CGPoint(x: 864, y: 1117))
        #expect(OutStickyGeometry.anchor(screen: s, notchInset: 38) == CGPoint(x: 864, y: 1079))
    }

    @Test func theWindowHoldsTheTallestPaperItsDropAndItsHintWithRoomAround() {
        let p = birth(864, 600)
        let tallest = OutStickyGeometry.paperFrame(p, height: 258, foot: true, metrics: m)
        #expect(tallest == CGRect(x: 732, y: 282, width: 264, height: 286))
        #expect(OutStickyGeometry.hintFrame(p, paper: tallest, visible: v, metrics: m)
            == CGRect(x: 732, y: 238, width: 264, height: 36))
        #expect(OutStickyGeometry.windowFrame(p, visible: v, metrics: m)
            == CGRect(x: 668, y: 174, width: 392, height: 472))
    }

    @Test func theHintGoesAboveTheDropWhenItDoesNotFitUnderThePaper() {
        // Under the tallest paper the hint's bottom is tip − 32 − 286 − 8 − 36 = tip − 362; it must stay at or
        // above V.minY + 16 = 86, so the last tip with the hint under the paper is 448.
        let fits = birth(864, 448)
        #expect(OutStickyGeometry.hintFrame(fits, paper: OutStickyGeometry.paperFrame(fits, height: 258, foot: true, metrics: m), visible: v, metrics: m)
            == CGRect(x: 732, y: 86, width: 264, height: 36))
        let over = birth(864, 447.5)
        #expect(over.grows == .down)
        // Above the drop: the drop's top is 447.5 − 18 = 429.5, the hint 8 pt over it.
        #expect(OutStickyGeometry.hintFrame(over, paper: OutStickyGeometry.paperFrame(over, height: 258, foot: true, metrics: m), visible: v, metrics: m)
            == CGRect(x: 732, y: 437.5, width: 264, height: 36))
        // Growing up, the hint is always above the drop.
        let up = birth(864, 403.5)
        let upPaper = paper(up, 42)
        #expect(OutStickyGeometry.hintFrame(up, paper: upPaper, visible: v, metrics: m)
            == CGRect(x: 732, y: 457.5 + 14 + 8, width: 264, height: 36))
    }

    // Visual pass block 4: "Done" sits as far in from the trailing edge as "Put away" from the leading one (12 pt),
    // and its target is its word (48 pt here) with 12 pt on each side, 28 pt high.
    @Test func theFootIsTheBottomLineWithDoneInsetAtTheTrailingEnd() {
        let sheet = CGRect(x: 732, y: 282, width: 264, height: 286)
        let ltr = OutStickyGeometry.footFrames(sheet, rightToLeft: false, doneWidth: 48, metrics: m)
        #expect(ltr.done == CGRect(x: 924, y: 282, width: 72, height: 28))
        #expect(ltr.putAway == CGRect(x: 732, y: 282, width: 192, height: 28))
        let rtl = OutStickyGeometry.footFrames(sheet, rightToLeft: true, doneWidth: 48, metrics: m)
        #expect(rtl.done == CGRect(x: 732, y: 282, width: 72, height: 28))
        #expect(rtl.putAway == CGRect(x: 804, y: 282, width: 192, height: 28))
    }

    @Test func aShortDoneWordStillHasATargetAtLeast28PointsWideAndHigh() {
        let sheet = CGRect(x: 0, y: 0, width: 264, height: 100)
        let foot = OutStickyGeometry.footFrames(sheet, rightToLeft: false, doneWidth: 0, metrics: m)
        #expect(foot.done.width == 28 && foot.done.height == 28 && foot.done.maxX == 264)
    }

    @Test func theFlightHoldsTheStickyAndTheBeadWithRoomCutToTheScreen() {
        let frame = OutStickyGeometry.flightFrame(from: CGRect(x: 732, y: 526, width: 264, height: 42),
                                                  to: CGPoint(x: 864, y: 1117), screen: s, metrics: m)
        #expect(frame == CGRect(x: 668, y: 462, width: 392, height: 655))
    }

    @Test func undoHasItsOwnFootTargetBetweenPutAwayAndTrashInBothDirections() {
        let sheet = CGRect(x: 42, y: 100, width: m.width, height: 70)
        for rtl in [false, true] {
            let foot = OutStickyGeometry.footFrames(sheet, rightToLeft: rtl, showsUndo: true, doneWidth: 48, metrics: m)
            #expect(foot.undo.width > 0)
            #expect(foot.undo.minY == sheet.minY)
            #expect(foot.undo.height == m.footHeight)
            #expect(rtl ? foot.done.maxX == foot.undo.minX : foot.putAway.maxX == foot.undo.minX)
            #expect(rtl ? foot.undo.maxX == foot.putAway.minX : foot.undo.maxX == foot.done.minX)
        }
    }

    @Test func thePaperIsNeverWithin31PointsOfTheTip() {
        let screens: [(CGRect, CGRect, CGFloat)] = [(s, v, t), (s2, v2, t2), (s3, v3, t3)]
        for (screen, visible, top) in screens {
            var x = screen.minX
            while x <= screen.maxX {
                var y = screen.minY
                while y <= screen.maxY {
                    let p = OutStickyGeometry.birth(tip: CGPoint(x: x, y: y), screen: screen, visible: visible,
                                                    topInset: top, metrics: m)
                    for height in [42, p.maxHeight] {
                        let sheet = paper(p, height)
                        switch p.grows {
                        case .down: #expect(sheet.maxY <= y - 32, "tip (\(x), \(y))")
                        case .up: #expect(sheet.minY >= y + 12, "tip (\(x), \(y))")
                        }
                        // With its foot, the paper keeps the 16 pt margin above the visible area's bottom.
                        let footed = OutStickyGeometry.paperFrame(p, height: height, foot: true, metrics: m)
                        #expect(footed.minY >= visible.minY + 16, "bottom margin, tip (\(x), \(y)), height \(height)")
                    }
                    y += 50
                }
                x += 50
            }
        }
    }

    // The foot comes below the paper's bottom edge in both directions: the top edge, the words and the drop stay.
    private func footStaysBelow(_ p: OutStickyGeometry.Placement, _ height: CGFloat,
                                visible: CGRect) {
        let bare = OutStickyGeometry.paperFrame(p, height: height, foot: false, metrics: m)
        let footed = OutStickyGeometry.paperFrame(p, height: height, foot: true, metrics: m)
        #expect(footed.maxY == bare.maxY, "the top edge stays, \(p.grows)")
        #expect(OutStickyGeometry.dropFrame(footed, metrics: m) == OutStickyGeometry.dropFrame(bare, metrics: m))
        #expect(footed.minY == bare.minY - 28, "the foot's line is below the paper's bottom")
        let foot = OutStickyGeometry.footFrames(footed, rightToLeft: false, doneWidth: 48, metrics: m)
        #expect(foot.putAway.maxY <= bare.minY)
        #expect(foot.done.maxY <= bare.minY)
        #expect(footed.minY >= visible.minY + 16)
    }

    @Test func whenTheFootShowsAPaperThatGrowsUpKeepsItsTopAndDrop() {
        let p = birth(864, 403.5)
        #expect(p.grows == .up)
        for height: CGFloat in [42, 60, 258] { footStaysBelow(p, height, visible: v) }
    }

    @Test func whenTheFootShowsAPaperThatGrowsDownKeepsItsTopAndDrop() {
        let p = birth(864, 600)
        #expect(p.grows == .down)
        for height: CGFloat in [42, 60, 258] { footStaysBelow(p, height, visible: v) }
    }

    @Test func aStickyBornOverTheDockKeepsItsFootAboveTheMargin() {
        // The tip on the Dock: V.minY is 70, so the paper's bottom is at least 70 + 16 + 28 = 114.
        for tipY: CGFloat in [0, 50, 70] {
            let p = birth(864, tipY)
            #expect(p.grows == .up)
            #expect(p.edgeY == 114, "tip y \(tipY)")
            footStaysBelow(p, 42, visible: v)
            footStaysBelow(p, 258, visible: v)
        }
        // A tip 102 or higher: 12 over the tip is already high enough.
        #expect(birth(864, 102).edgeY == 114)
        #expect(birth(864, 110).edgeY == 122)
    }

    @Test func thePaperAloneIsNeverTallerThanItsRoomLessTheFoot() {
        let p = birth(864, 600)
        #expect(paper(p, 400).height == 258)
        #expect(OutStickyGeometry.paperFrame(p, height: 400, foot: true, metrics: m).height == 286)
    }

    @Test func theWindowHoldsTheFootOfAPaperThatGrowsUp() {
        let p = birth(864, 403.5)
        let tallest = OutStickyGeometry.paperFrame(p, height: 258, foot: true, metrics: m)
        #expect(tallest == CGRect(x: 732, y: 387.5, width: 264, height: 286))
        #expect(OutStickyGeometry.windowFrame(p, visible: v, metrics: m).minY == 387.5 - 64)
    }

    // The top leans toward a carried sticky (round 4): lean = max × r / √(1 + r²), r = (dx / dy) / max, with
    // dx = paper.midX − anchor.x and dy = max(anchor.y − paper.midY, minDrop), in global points (y up).
    private let a = CGPoint(x: 864, y: 1085)

    private func lean(_ x: CGFloat, _ y: CGFloat, max: CGFloat = 0.4, minDrop: CGFloat = 60) -> CGFloat {
        OutStickyGeometry.topLean(anchor: a, paperCentre: CGPoint(x: x, y: y), max: max, minDrop: minDrop)
    }

    @Test func straightBelowTheTopDoesNotLean() {
        #expect(lean(864, 600) == 0)
        #expect(lean(864, 1080) == 0)
    }

    @Test func theTopLeansTowardTheStickyMirrorEqual() {
        let left = lean(664, 785), right = lean(1064, 785)
        #expect(left < 0)
        #expect(right > 0)
        #expect(abs(left + right) < 1e-9)
    }

    @Test func theLeanNeverReachesItsMax() {
        for x: CGFloat in [-3000, -500, 0, 1700, 5000] {
            for y: CGFloat in [1200, 1085, 1080, 900, 0] {
                #expect(abs(lean(x, y)) < 0.4, "paper at (\(x), \(y))")
            }
        }
    }

    @Test func aStickyAt45DegreesLeansByTheFormula() {
        // max 1: r = 1, so the lean is 1 / √2 = 0.70711.
        #expect(abs(lean(1164, 785, max: 1) - 0.70711) < 0.001)
        // max 0.4: r = 1 / 0.4 = 2.5, so the lean is 0.4 × 2.5 / √7.25 = 0.37139.
        #expect(abs(lean(1164, 785) - 0.37139) < 0.001)
    }

    @Test func aStickyAtOrAboveTheEdgeUsesTheLeastDrop() {
        // dy is held at minDrop 60: dx 60 gives r = 2.5, the lean 0.37139, as at 45 degrees.
        #expect(abs(lean(924, 1085) - 0.37139) < 0.001)
        #expect(abs(lean(924, 1300) - 0.37139) < 0.001)
        #expect(lean(924, 1300).isFinite)
    }
}
