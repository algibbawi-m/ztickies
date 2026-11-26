import CoreGraphics
import Foundation
import Testing
@testable import ZtickiesCore

@Suite struct KeptStickyPlacementTests {
    private let first = UUID()
    private let second = UUID()
    private let source = CGRect(x: -1_000, y: 100, width: 1_000, height: 800)

    private func entry(_ id: UUID, frame: CGRect? = nil) -> KeptStickyPlacement {
        KeptStickyPlacement(note: id, frame: frame ?? CGRect(x: -800, y: 450, width: 200, height: 100),
                            display: 2, displayVisibleFrame: source, growth: .up)
    }

    @Test func thePreferenceRoundTripsInFrontToBackOrder() throws {
        let saved = [entry(first), entry(second)]
        #expect(try JSONDecoder().decode([KeptStickyPlacement].self, from: JSONEncoder().encode(saved)) == saved)
    }

    @Test func captureIncludesOnlyStayingStickiesInFrontToBackOrder() {
        var out = OutStickies(keep: 6, grace: 1, quiet: 2, backToWork: 1)
        _ = out.bringOut(note: first, on: 2)
        _ = out.bringOut(note: second, on: 2)
        let fresh = out.arrive(on: 2).id
        _ = out.saved(fresh, note: UUID(), at: 0)
        _ = out.arrive(on: 2)
        let capture = { KeptStickyPlacement.capture(out) { sticky, note in
            #expect(sticky.screen == 2)
            return entry(note)
        } }
        #expect(capture().map(\.note) == [second, first])
        _ = out.putAway(out.stickies[1].id)
        let afterPutAway = KeptStickyPlacement.capture(out) { _, note in entry(note) }
        #expect(afterPutAway.map(\.note) == [first])
    }

    @Test func onlyAvailableNotesAreOfferedAndTheirOrderIsPreserved() {
        let saved = [entry(second), entry(first), entry(second)]
        #expect(KeptStickyPlacement.available(in: saved, notes: [first, second]).map(\.note) == [second, first])
        #expect(KeptStickyPlacement.available(in: saved, notes: [first]).map(\.note) == [first])
        #expect(KeptStickyPlacement.available(in: saved, notes: []).isEmpty)
    }

    @Test func aPresentDisplayKeepsTheExactFrame() {
        let saved = entry(first)
        #expect(saved.frame(on: 2, visible: source) == saved.frame)
    }

    @Test func aMissingDisplayUsesTheSameRelativePositionOnTheFallbackDisplay() {
        let saved = entry(first)
        let target = CGRect(x: 30, y: -50, width: 600, height: 500)
        #expect(saved.frame(on: 1, visible: target) == CGRect(x: 130, y: 150, width: 200, height: 100))
    }

    @Test func fallbackKeepsAnOffEdgeOrOversizeFrameInsideTheVisibleArea() {
        let saved = entry(first, frame: CGRect(x: -1_100, y: 810, width: 200, height: 100))
        let target = CGRect(x: 30, y: -50, width: 150, height: 60)
        #expect(saved.frame(on: 1, visible: target) == target)
    }
}
