import Foundation
import Testing
@testable import ZtickiesCore

struct NoteModelTests {
    @Test func fractionalRanksHandleEndsAndNarrowInsertions() throws {
        let middle = try FractionalRank.between(nil, nil)
        let first = try FractionalRank.between(nil, middle)
        let last = try FractionalRank.between(middle, nil)
        #expect(first < middle && middle < last)
        var lower = first
        for _ in 0..<1_000 {
            let inserted = try FractionalRank.between(lower, middle)
            #expect(lower < inserted && inserted < middle)
            lower = inserted
        }
        var head = first
        var tail = last
        for _ in 0..<1_000 {
            let earlier = try FractionalRank.between(nil, head)
            let later = try FractionalRank.between(tail, nil)
            #expect(earlier < head && tail < later)
            head = earlier
            tail = later
        }
    }

    @Test func rankMovesChangeOnlyMovedKey() throws {
        var ranks: [String] = []
        for _ in 0..<20 { ranks.append(try FractionalRank.between(ranks.last, nil)) }
        for i in 0..<500 {
            let old = ranks
            let destination = i % (ranks.count - 1)
            ranks.removeLast()
            let moved = try FractionalRank.between(destination == 0 ? nil : ranks[destination - 1], ranks[destination])
            ranks.insert(moved, at: destination)
            #expect(ranks == ranks.sorted())
            #expect(Set(old.dropLast()).isSubset(of: Set(ranks)))
        }
    }

    @Test(arguments: ["", "0", "a0", "bad key", "é", "../x"]) func invalidRanksAreRejected(_ rank: String) {
        #expect(!FractionalRank.isValid(rank))
        #expect(throws: (any Error).self) { _ = try FractionalRank.between(rank, nil) }
    }

    /// The details reader takes a string with no backslash as it stands, and hands one with a backslash
    /// to Foundation. Both must give the same text, and neither may accept bytes that are not UTF-8.
    @Test func detailStringsReadTheSameWithAndWithoutEscapes() throws {
        let plain = try JSONValue.parse(Data(#"{"a":"قائمة ☑ café"}"#.utf8))
        #expect(plain == .object(["a": .string("قائمة ☑ café")]))
        let escaped = try JSONValue.parse(Data(#"{"a":"caf\u00e9 \"x\" \\ \n"}"#.utf8))
        #expect(escaped == .object(["a": .string("café \"x\" \\ \n")]))
        #expect(try JSONValue.parse(Data(#"{"a":""}"#.utf8)) == .object(["a": .string("")]))
        for bad in [[UInt8(0xff)], [0xc3], [0x5c, 0x71]] {
            let bytes = Array(#"{"a":""#.utf8) + bad + Array(#""}"#.utf8)
            #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data(bytes)) }
        }
    }

    @Test func reversedRanksAreRejected() {
        #expect(throws: (any Error).self) { _ = try FractionalRank.between("z", "A") }
        #expect(throws: (any Error).self) { _ = try FractionalRank.between("A", "A") }
    }

    @Test func initialLeanUsesStableUUIDSeedAndPaperTilt() {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let lean = NoteLean.initial(for: id)
        #expect(lean == NoteLean.initial(for: id))
        #expect(lean.tiltDegrees == PaperTilt.degrees(seed: 0x88201eb960ff62b2))
        #expect(lean.offsetX == 0 && lean.offsetY == 0)
        var tilts: [Double] = []
        for index in 0..<1_000 {
            let value = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", index))!
            let tilt = NoteLean.initial(for: value).tiltDegrees
            #expect(abs(tilt) >= 0.4 && abs(tilt) <= 2.5)
            tilts.append(tilt)
        }
        #expect(tilts.contains(where: { $0 < 0 }))
        #expect(tilts.contains(where: { $0 > 0 }))
        #expect(Set(tilts).count > 900)
    }

    @Test @MainActor func rtfRoundTripPreservesUnicodeAndBasicAttributes() throws {
        let source = NSMutableAttributedString(string: "Title\n☐ café العربية")
        let underline = NSAttributedString.Key("NSUnderline")
        source.addAttribute(underline, value: 1, range: NSRange(location: 0, length: 5))
        let result = try RTFCodec.decode(RTFCodec.encode(source))
        #expect(result.string == source.string)
        #expect((result.attribute(underline, at: 0, effectiveRange: nil) as? NSNumber)?.intValue == 1)
    }
}
