import CoreGraphics
import Testing
import ZtickiesCore

struct TearOffTests {
    private let slots = [
        CGRect(x: 300, y: 300, width: 100, height: 100),
        CGRect(x: 424, y: 300, width: 100, height: 100),
        CGRect(x: 300, y: 424, width: 100, height: 100),
    ]
    private let board = CGRect(x: 0, y: 0, width: 800, height: 800)
    private let toolbar = CGRect(x: 250, y: 30, width: 300, height: 40)

    private func drop(_ centre: CGPoint, pointer: CGPoint? = nil, canRearrange: Bool = true) -> CGPoint? {
        DropZones(slots: slots, middle: 0.27).tearOff(
            centre: centre, pointer: pointer ?? centre, board: board, toolbar: toolbar,
            margin: 100, canRearrange: canRearrange)
    }

    @Test(arguments: [CGPoint(x: 312, y: 352), CGPoint(x: 500, y: 501),
                      CGPoint(x: 200, y: 350), CGPoint(x: 624, y: 350),
                      CGPoint(x: 350, y: 200), CGPoint(x: 350, y: 624)])
    func theGridAndItsMarginKeepTheUsualDropRules(_ centre: CGPoint) {
        #expect(drop(centre) == nil)
    }

    @Test(arguments: [CGPoint(x: 199, y: 350), CGPoint(x: 625, y: 350),
                      CGPoint(x: 350, y: 199), CGPoint(x: 350, y: 625)])
    func moreThanOneCardWidthBeyondAnyEdgeTearsOff(_ centre: CGPoint) {
        let release = CGPoint(x: centre.x + 11, y: centre.y + 5)
        #expect(drop(centre, pointer: release) == release)
    }

    @Test func aToolbarOrOffBoardDropDoesNotTearOff() {
        let centre = CGPoint(x: 350, y: 130)
        #expect(drop(centre, pointer: CGPoint(x: 350, y: 55)) == nil)
        #expect(drop(centre, pointer: CGPoint(x: 350, y: -1)) == nil)
    }

    @Test func aModeWhereDraggingIsDisabledDoesNotTearOff() {
        #expect(drop(CGPoint(x: 350, y: 650), canRearrange: false) == nil)
    }
}
