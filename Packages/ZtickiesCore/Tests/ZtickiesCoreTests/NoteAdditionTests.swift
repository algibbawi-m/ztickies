import AppKit
import Foundation
import Testing
@testable import ZtickiesCore

/// Dictated words added to the end of a stored note, and the bytes that undo them
/// (docs/plans/2026-11-18-open-board-pointer-plan.md, R10 and R11).
@MainActor
struct NoteAdditionTests {
    /// The editor's light ink (#1D1B16), as the app's `Theme.editorAttributes(dark: false)` gives it.
    private let ink = NSColor(srgbRed: 0x1D / 255, green: 0x1B / 255, blue: 0x16 / 255, alpha: 1)
    private let chosen = NSColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)

    private var typing: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .natural
        paragraph.minimumLineHeight = 20
        paragraph.maximumLineHeight = 20
        return [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: ink, .paragraphStyle: paragraph]
    }

    private func plain(_ words: String, _ extra: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
        NSAttributedString(string: words, attributes: typing.merging(extra) { $1 })
    }

    private func isBold(_ value: Any?) -> Bool {
        (value as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true
    }

    private func isChosen(_ value: Any?) -> Bool {
        guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return false }
        return abs(color.redComponent - 0.8) < 0.01 && abs(color.greenComponent - 0.1) < 0.01 && abs(color.blueComponent - 0.1) < 0.01
    }

    /// "Errands #home", then a checklist whose first item has one word in a chosen colour.
    private func checklist() throws -> Data {
        let text = NSMutableAttributedString()
        text.append(plain("Errands #home\n☐ "))
        text.append(plain("red", [.foregroundColor: chosen]))
        text.append(plain(" apples\n☑ eggs"))
        return try RTFCodec.encode(text)
    }

    @Test func aChecklistGetsTheNextItemAndKeepsItsColourAndTag() throws {
        let before = try checklist()
        let result = try #require(try NoteAddition.apply(words: "milk", to: before, typing: typing))
        let old = try RTFCodec.decode(before)
        let new = try RTFCodec.decode(result.after)
        #expect(new.string == "Errands #home\n☐ red apples\n☑ eggs\n☐ milk")
        let red = (new.string as NSString).range(of: "red")
        #expect(isChosen(new.attribute(.foregroundColor, at: red.location, effectiveRange: nil)))
        let tag = (new.string as NSString).range(of: "#home")
        #expect(tag == (old.string as NSString).range(of: "#home"))
        #expect(new.attributedSubstring(from: tag) == old.attributedSubstring(from: tag))
    }

    @Test func undoGivesBackTheBeforeBytesExactly() throws {
        let before = try checklist()
        let result = try #require(try NoteAddition.apply(words: "milk", to: before, typing: typing))
        #expect(result.before == before)
        #expect(NoteAddition.undo(before: result.before, after: result.after, current: result.after) == before)
    }

    @Test func provisionalWordsPreviewTheSameListInsertionAsTheSave() throws {
        let text = "☑ apples\n\n"
        let partial = NoteAddition.preview(in: text, confirmed: "", provisional: " milk ")
        #expect(partial.confirmed == "☑ apples\n☐ ")
        #expect(partial.provisional == "milk")
        #expect(partial.following == "\n\n")
        let next = NoteAddition.preview(in: text, confirmed: "milk", provisional: "and eggs")
        #expect(next.confirmed + next.provisional + next.following == "☑ apples\n☐ milk and eggs\n\n")
        let silent = NoteAddition.preview(in: text, confirmed: "", provisional: "")
        #expect(silent.confirmed == text)
        #expect(silent.provisional.isEmpty && silent.following.isEmpty)
    }

    @Test func undoDoesNothingWhenTheNoteChangedSince() throws {
        let result = try #require(try NoteAddition.apply(words: "milk", to: checklist(), typing: typing))
        let edited = try RTFCodec.encode(plain("Something else"))
        #expect(NoteAddition.undo(before: result.before, after: result.after, current: edited) == nil)
    }

    @Test func theNewWordsTakeNoBoldColourOrLinkFromTheEndOfTheNote() throws {
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        let text = NSMutableAttributedString(attributedString: plain("Call "))
        text.append(plain("now", [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: chosen,
                                  .link: URL(string: "https://example.com")!]))
        text.addAttribute(.paragraphStyle, value: right, range: NSRange(location: 0, length: text.length))
        let result = try #require(try NoteAddition.apply(words: "the plumber", to: RTFCodec.encode(text), typing: typing))
        let new = try RTFCodec.decode(result.after)
        #expect(new.string == "Call now\nthe plumber")
        let words = (new.string as NSString).range(of: "the plumber")
        var index = words.location
        while index < NSMaxRange(words) {
            var run = NSRange()
            let attributes = new.attributes(at: index, effectiveRange: &run)
            #expect(!isBold(attributes[.font]))
            #expect(attributes[.foregroundColor] == nil)
            #expect(attributes[.link] == nil)
            index = NSMaxRange(run)
        }
        // The paragraph style of the last paragraph is kept.
        let style = new.attribute(.paragraphStyle, at: words.location, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.alignment == .right)
        // The end of the note is unchanged.
        #expect(isBold(new.attribute(.font, at: 5, effectiveRange: nil)))
        #expect(isChosen(new.attribute(.foregroundColor, at: 5, effectiveRange: nil)))
    }

    @Test func anEmptyNoteTakesTheWordsAsItsFirstLine() throws {
        let empty = try RTFCodec.encode(NSAttributedString(string: ""))
        let result = try #require(try NoteAddition.apply(words: "  Buy milk ", to: empty, typing: typing))
        #expect(try RTFCodec.decode(result.after).string == "Buy milk")
        #expect(result.before == empty)
    }
}
