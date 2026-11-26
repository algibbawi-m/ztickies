import Foundation
import Testing
@testable import ZtickiesCore

@Suite struct StickyColoursTests {
    private let all = NoteColor.allCases

    @Test func ownShowsTheSavedColour() {
        for saved in all {
            #expect(StickyColours.shown(saved: saved, id: "any", mode: .own, one: .stone) == saved)
        }
    }

    @Test func oneShowsTheChosenColourWhateverIsSaved() {
        for saved in all {
            for one in all {
                #expect(StickyColours.shown(saved: saved, id: "any", mode: .one, one: one) == one)
            }
        }
    }

    @Test func randomIsTheSameOnEveryCall() {
        let id = "8D1F4C2A-0B3E-4F6A-9C7D-2E5B1A0F3C9D"
        let first = StickyColours.shown(saved: .butter, id: id, mode: .random, one: .butter)
        for _ in 0..<20 {
            #expect(StickyColours.shown(saved: .butter, id: id, mode: .random, one: .butter) == first)
        }
    }

    /// FNV-1a 64-bit: start at 0xcbf29ce484222325; for each UTF-8 byte, XOR it in, then multiply by
    /// 0x100000001b3 (mod 2^64). "a" and "foobar" are the published FNV test vectors.
    ///   "a"      → 0xaf63dc4c8601ec8c = 12638187200555641996; mod 7 = 5 → mint
    ///   "b"      → 0xaf63df4c8601f1a5 = 12638190499090526629; mod 7 = 0 → butter
    ///   "foobar" → 0x85944171f73967e8 =  9625390261332436968; mod 7 = 6 → stone
    /// Colour order is NoteColor's: butter 0, peach 1, rose 2, lilac 3, sky 4, mint 5, stone 6.
    @Test func randomFollowsFNV1a() {
        #expect(StickyColours.fnv1a("a") == 0xaf63dc4c8601ec8c)
        #expect(StickyColours.fnv1a("b") == 0xaf63df4c8601f1a5)
        #expect(StickyColours.fnv1a("foobar") == 0x85944171f73967e8)
        #expect(StickyColours.shown(saved: .butter, id: "a", mode: .random, one: .butter) == .mint)
        #expect(StickyColours.shown(saved: .butter, id: "b", mode: .random, one: .butter) == .butter)
        #expect(StickyColours.shown(saved: .butter, id: "foobar", mode: .random, one: .butter) == .stone)
    }

    @Test func randomNeverDependsOnTheSavedColour() {
        for id in ["a", "b", "foobar", "8D1F4C2A-0B3E-4F6A-9C7D-2E5B1A0F3C9D"] {
            let shown = Set(all.map { StickyColours.shown(saved: $0, id: id, mode: .random, one: $0) })
            #expect(shown.count == 1)
        }
    }

    @Test func randomSpreadsOverEveryColour() {
        // Made-up ids, built from a counter so the test is the same on every run.
        var counts: [NoteColor: Int] = [:]
        let total = 700
        for n in 0..<total {
            let id = String(format: "%08lX-0000-4000-8000-%012lX", n &* 2_654_435_761 & 0xFFFF_FFFF, n)
            counts[StickyColours.shown(saved: .butter, id: id, mode: .random, one: .butter), default: 0] += 1
        }
        #expect(counts.count == all.count)
        for color in all { #expect((counts[color] ?? 0) <= total / 4, "\(color): \(counts[color] ?? 0)") }
    }

    @Test func modesKeepTheirStoredNames() {
        #expect(StickyColours.Mode(rawValue: "own") == .own)
        #expect(StickyColours.Mode(rawValue: "one") == .one)
        #expect(StickyColours.Mode(rawValue: "random") == .random)
    }
}
