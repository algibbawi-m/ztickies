import AppKit
import Testing
@testable import ZtickiesCore

/// A stored sticky carries no default ink, so its file opens with normal text in TextEdit (owner, Nov 17).
/// A colour chosen on purpose for a word is kept.
@MainActor
struct DefaultInkTests {
    /// The two inks Ztickies has drawn text in since its editor existed: light paper #1D1B16, dark paper #F3EFE6.
    static let lightInk = NSColor(srgbRed: 0x1D / 255, green: 0x1B / 255, blue: 0x16 / 255, alpha: 1)
    static let darkInk = NSColor(srgbRed: 0xF3 / 255, green: 0xEF / 255, blue: 0xE6 / 255, alpha: 1)
    /// How the app's Theme makes them: SwiftUI colours turned into NSColor (extended sRGB).
    static let themeDarkInk = NSColor(colorSpace: .extendedSRGB, components: [0xF3 / 255, 0xEF / 255, 0xE6 / 255, 1], count: 4)
    static let red = NSColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1)

    static func colours(_ text: NSAttributedString) -> [NSColor?] {
        var found: [NSColor?] = []
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            found.append(value as? NSColor)
        }
        return found
    }

    static func written(_ words: String, ink: NSColor) -> NSMutableAttributedString {
        NSMutableAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: ink])
    }

    static func rtfText(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// The bytes an older build wrote: Cocoa's RTF of the text exactly as the editor held it, ink included.
    static func oldRTF(_ text: NSAttributedString) throws -> Data {
        try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// A file that still carries the old ink loses it the next time it is saved; a chosen red stays.
    @Test(arguments: [false, true]) func anOldFileLosesItsInkAtTheNextSave(dark: Bool) throws {
        let text = Self.written("one red word", ink: dark ? Self.darkInk : Self.lightInk)
        text.addAttribute(.foregroundColor, value: Self.red, range: NSRange(location: 4, length: 3))
        let opened = try RTFCodec.decode(Self.oldRTF(text))
        #expect(RTFCodec.hasDefaultInk(opened))
        let data = try RTFCodec.encode(opened)
        let saved = try RTFCodec.decode(data)
        #expect(saved.string == "one red word")
        #expect(!RTFCodec.hasDefaultInk(saved))
        #expect(saved.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
        let red = try #require((saved.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB))
        #expect(abs(red.redComponent - 0.85) < 0.002 && abs(red.greenComponent - 0.1) < 0.002 && abs(red.blueComponent - 0.1) < 0.002)
        #expect(!Self.inkEntries.contains { Self.rtfText(data).contains($0) })
    }

    /// The colour-table entries the two inks become in a Cocoa RTF file.
    static let inkEntries = ["\\c11373\\c10588\\c8627", "\\c95294\\c93725\\c90196"]

    @Test func darkInkIsNotStored() throws {
        let data = try RTFCodec.encode(Self.written("Written at night", ink: Self.themeDarkInk))
        #expect(Self.colours(try RTFCodec.decode(data)).allSatisfy { $0 == nil })
        #expect(!Self.inkEntries.contains { Self.rtfText(data).contains($0) })
    }

    @Test func lightInkIsNotStored() throws {
        let data = try RTFCodec.encode(Self.written("Written by day", ink: Self.lightInk))
        #expect(Self.colours(try RTFCodec.decode(data)).allSatisfy { $0 == nil })
        #expect(!Self.inkEntries.contains { Self.rtfText(data).contains($0) })
    }

    @Test func inkAtAnyOpacityIsStillTheDefault() throws {
        let data = try RTFCodec.encode(Self.written("ticked", ink: Self.darkInk.withAlphaComponent(0.55)))
        #expect(Self.colours(try RTFCodec.decode(data)).allSatisfy { $0 == nil })
    }

    @Test func aChosenColourIsKeptExactly() throws {
        let text = Self.written("one red word", ink: Self.darkInk)
        text.addAttribute(.foregroundColor, value: Self.red, range: NSRange(location: 4, length: 3))
        let back = try RTFCodec.decode(RTFCodec.encode(text))
        #expect(back.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
        let red = try #require((back.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB))
        #expect(abs(red.redComponent - 0.85) < 0.002 && abs(red.greenComponent - 0.1) < 0.002 && abs(red.blueComponent - 0.1) < 0.002)
        #expect(back.attribute(.foregroundColor, at: 8, effectiveRange: nil) == nil)
    }

    @Test func aColourJustOutsideTheToleranceIsKept() throws {
        // Three steps of 255 away from the light ink: a person chose it, it is not the ink.
        let near = NSColor(srgbRed: 0x20 / 255, green: 0x1B / 255, blue: 0x16 / 255, alpha: 1)
        let back = try RTFCodec.decode(RTFCodec.encode(Self.written("near", ink: near)))
        #expect(back.attribute(.foregroundColor, at: 0, effectiveRange: nil) != nil)
        #expect(!RTFCodec.isDefaultInk(near))
        #expect(RTFCodec.isDefaultInk(NSColor(srgbRed: 0x1E / 255, green: 0x1A / 255, blue: 0x16 / 255, alpha: 0.3)))
        #expect(!RTFCodec.isDefaultInk(nil))
        #expect(!RTFCodec.isDefaultInk(NSColor.systemRed))
    }

    @Test func formatsHighlightAndLinksSurvive() throws {
        let text = Self.written("Bold under strike mark link العربية", ink: Self.darkInk)
        text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 15), range: NSRange(location: 0, length: 4))
        text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 5, length: 5))
        text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 11, length: 6))
        text.addAttribute(.backgroundColor, value: Self.darkInk.withAlphaComponent(0.14), range: NSRange(location: 18, length: 4))
        text.addAttribute(.link, value: URL(string: "https://example.invalid/x")!, range: NSRange(location: 23, length: 4))
        let back = try RTFCodec.decode(RTFCodec.encode(text))
        #expect(back.string == text.string)
        #expect((back.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect((back.attribute(.underlineStyle, at: 5, effectiveRange: nil) as? Int) == NSUnderlineStyle.single.rawValue)
        #expect((back.attribute(.strikethroughStyle, at: 11, effectiveRange: nil) as? Int) == NSUnderlineStyle.single.rawValue)
        // The highlight is stored as before (the brief leaves it alone): the ink at low opacity, as a background.
        #expect(back.attribute(.backgroundColor, at: 18, effectiveRange: nil) != nil)
        #expect(back.attribute(.link, at: 23, effectiveRange: nil) != nil)
        #expect(Self.colours(back).allSatisfy { $0 == nil })
    }

    /// An older file names the ink as the underline and strike colour too (`\ulc`, `\strikec`), so a
    /// near-white line would remain in TextEdit. Those go as well; a chosen underline colour stays.
    @Test func underlineAndStrikeInkGoToo() throws {
        let text = Self.written("under strike chosen", ink: Self.darkInk)
        text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 5))
        text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 6, length: 6))
        text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 13, length: 6))
        text.addAttribute(.underlineColor, value: Self.red, range: NSRange(location: 13, length: 6))
        let old = try RTFCodec.decode(Self.oldRTF(text))
        #expect(RTFCodec.hasDefaultInk(old))
        let data = try RTFCodec.encode(old)
        let back = try RTFCodec.decode(data)
        // No colour: the line follows the text, in any app and on any page.
        #expect(back.attribute(.underlineColor, at: 0, effectiveRange: nil) == nil)
        #expect(back.attribute(.strikethroughColor, at: 6, effectiveRange: nil) == nil)
        let chosen = try #require((back.attribute(.underlineColor, at: 13, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB))
        #expect(abs(chosen.redComponent - 0.85) < 0.002 && abs(chosen.greenComponent - 0.1) < 0.002)
        #expect(!RTFCodec.hasDefaultInk(back))
        #expect(!Self.inkEntries.contains { Self.rtfText(data).contains($0) })
    }

    /// How another app reads RTF: Cocoa's own reader, without Ztickies' clean-up on decode.
    static func readElsewhere(_ data: Data) throws -> NSAttributedString {
        try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
    }

    /// Copied or exported, a link or a struck word must not carry a black line: on a dark page under light
    /// text it would show. With no line colour the other app draws the line in the text's colour.
    @Test(arguments: [false, true]) func copiedLinkAndStrikeCarryNoLineColour(dark: Bool) throws {
        let text = Self.written("a link and struck", ink: dark ? Self.darkInk : Self.lightInk)
        text.addAttributes([.link: URL(string: "https://example.invalid/l")!, .underlineStyle: NSUnderlineStyle.single.rawValue],
                           range: NSRange(location: 2, length: 4))
        text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 11, length: 6))
        let stored = try RTFCodec.encode(text)
        for out in [try OutgoingText.rtf(fromSaved: stored), try OutgoingText.rtf(RTFCodec.decode(stored))] {
            for read in [try Self.readElsewhere(out), try RTFCodec.decode(out)] {
                #expect(read.attribute(.underlineColor, at: 3, effectiveRange: nil) == nil)
                #expect(read.attribute(.strikethroughColor, at: 12, effectiveRange: nil) == nil)
                #expect(read.attribute(.link, at: 3, effectiveRange: nil) != nil)
                #expect((read.attribute(.strikethroughStyle, at: 12, effectiveRange: nil) as? Int) == NSUnderlineStyle.single.rawValue)
            }
        }
        // The stored file itself, read by Ztickies and opened in TextEdit, has no line colour either.
        for read in [try RTFCodec.decode(stored), try Self.readElsewhere(stored)] {
            #expect(read.attribute(.strikethroughColor, at: 12, effectiveRange: nil) == nil)
        }
    }

    /// An older file read back by Ztickies: a black or inked line colour means "follow the text".
    @Test func blackOrInkedLineColourIsDroppedOnDecode() throws {
        let text = Self.written("one two three", ink: Self.darkInk)
        text.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.black], range: NSRange(location: 0, length: 3))
        text.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: Self.darkInk], range: NSRange(location: 4, length: 3))
        text.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Self.red], range: NSRange(location: 8, length: 5))
        let back = try RTFCodec.decode(Self.oldRTF(text))
        #expect(back.attribute(.underlineColor, at: 0, effectiveRange: nil) == nil)
        #expect(back.attribute(.strikethroughColor, at: 4, effectiveRange: nil) == nil)
        #expect(back.attribute(.underlineColor, at: 8, effectiveRange: nil) != nil)
    }

    @Test func strippingFindsAndRemovesOnlyTheInk() {
        let text = Self.written("ink red", ink: Self.lightInk)
        text.addAttribute(.foregroundColor, value: Self.red, range: NSRange(location: 4, length: 3))
        #expect(RTFCodec.hasDefaultInk(text))
        let clean = RTFCodec.withoutDefaultInk(text)
        #expect(!RTFCodec.hasDefaultInk(clean))
        #expect(clean.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
        #expect(clean.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor == Self.red)
        #expect(!RTFCodec.hasDefaultInk(NSAttributedString(string: "no colour")))
    }

    /// Copy and export keep their own colours: the highlighted word's dark ink on the yellow must survive,
    /// although that ink is the light paper's default ink.
    @Test func outgoingHighlightKeepsItsInk() throws {
        let text = Self.written("plain marked", ink: Self.darkInk)
        text.addAttribute(.backgroundColor, value: Self.darkInk.withAlphaComponent(0.14), range: NSRange(location: 6, length: 6))
        let out = try RTFCodec.decode(OutgoingText.rtf(text))
        #expect(out.attribute(.foregroundColor, at: 8, effectiveRange: nil) != nil)
        #expect(out.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
    }
}
