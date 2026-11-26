import AppKit
import Testing
@testable import ZtickiesCore

@MainActor
struct OutgoingTextTests {
    /// Ztickies' dark-paper ink (#F3EFE6): near-white, unreadable on another app's white page.
    private let paleInk = NSColor(srgbRed: 0xF3 / 255, green: 0xEF / 255, blue: 0xE6 / 255, alpha: 1)

    private func stored() -> NSAttributedString {
        let text = NSMutableAttributedString()
        func add(_ words: String, _ extra: [NSAttributedString.Key: Any] = [:]) {
            var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: paleInk]
            attributes.merge(extra) { $1 }
            text.append(NSAttributedString(string: words, attributes: attributes))
        }
        add("Bold", [.font: NSFont.boldSystemFont(ofSize: 15)])
        add(" under", [.underlineStyle: NSUnderlineStyle.single.rawValue])
        add(" strike", [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        add(" link", [.link: URL(string: "https://example.com")!, .underlineStyle: NSUnderlineStyle.single.rawValue])
        add("\n☑ done\n• item")
        return text
    }

    private func hasForeground(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value != nil { found = true }
        }
        return found
    }

    @Test func copiedTextLeavesWithoutTheAppsInkButKeepsItsFormats() throws {
        let out = OutgoingText.forOtherApps(stored())
        #expect(!hasForeground(out))
        #expect(out.string == "Bold under strike link\n☑ done\n• item")
        let bold = out.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect((out.attribute(.underlineStyle, at: 5, effectiveRange: nil) as? Int) == NSUnderlineStyle.single.rawValue)
        #expect((out.attribute(.strikethroughStyle, at: 11, effectiveRange: nil) as? Int) == NSUnderlineStyle.single.rawValue)
        #expect((out.attribute(.link, at: 19, effectiveRange: nil) as? URL)?.absoluteString == "https://example.com")
    }

    @Test func copiedRTFHasNoInkOfOurs() throws {
        let fromEditor = try RTFCodec.decode(OutgoingText.rtf(stored()))
        #expect(!hasForeground(fromEditor))
        #expect(fromEditor.string == stored().string)
        let fromSaved = try RTFCodec.decode(OutgoingText.rtf(fromSaved: RTFCodec.encode(stored())))
        #expect(!hasForeground(fromSaved))
        #expect(fromSaved.string == stored().string)
    }
}

@MainActor
struct OutgoingHighlightTests {
    /// How the editor stores a highlight: its ink at 14 % opacity, faint on another app's page.
    private func highlighted() -> NSAttributedString {
        let ink = NSColor(srgbRed: 0x1D / 255, green: 0x1B / 255, blue: 0x16 / 255, alpha: 1)
        let text = NSMutableAttributedString(string: "plain marked", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: ink])
        text.addAttribute(.backgroundColor, value: ink.withAlphaComponent(0.14), range: NSRange(location: 6, length: 6))
        return text
    }

    private func isOutgoingYellow(_ value: Any?) -> Bool {
        guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return false }
        // Opaque, light and yellow: black text reads on it in any app, with or without opacity support.
        return color.alphaComponent == 1 && color.redComponent > 0.9 && color.greenComponent > 0.85 && color.blueComponent < 0.75
    }

    @Test func aHighlightLeavesAsAnOpaqueReadableYellow() throws {
        let out = OutgoingText.forOtherApps(highlighted())
        #expect(isOutgoingYellow(out.attribute(.backgroundColor, at: 6, effectiveRange: nil)))
        #expect(out.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
        let viaRTF = try RTFCodec.decode(OutgoingText.rtf(highlighted()))
        #expect(isOutgoingYellow(viaRTF.attribute(.backgroundColor, at: 6, effectiveRange: nil)))
        #expect(viaRTF.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
    }

    @Test func aHighlightedWordCarriesDarkInkSoItReadsOnADarkPage() throws {
        // With no colour of its own, the word would be white on yellow in an app with a dark page.
        func isDark(_ value: Any?) -> Bool {
            guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return false }
            return color.alphaComponent == 1 && max(color.redComponent, color.greenComponent, color.blueComponent) < 0.2
        }
        let out = OutgoingText.forOtherApps(highlighted())
        #expect(isDark(out.attribute(.foregroundColor, at: 6, effectiveRange: nil)))
        // Words that are not highlighted still take the other app's own colour.
        #expect(out.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
        let viaRTF = try RTFCodec.decode(OutgoingText.rtf(highlighted()))
        #expect(isDark(viaRTF.attribute(.foregroundColor, at: 6, effectiveRange: nil)))
    }

    @Test func richTextExportAndShareUseTheSameYellow() throws {
        let id = UUID()
        let note = try Note(id: id, rtfData: RTFCodec.encode(highlighted()),
                            details: NoteDetails(id: id, created: Date(), rank: try FractionalRank.between(nil, nil)))
        #expect(isOutgoingYellow(try NoteExporter.text(of: note).attribute(.backgroundColor, at: 6, effectiveRange: nil)))
        let exported = try RTFCodec.decode(NoteExporter.data(for: note, as: .rtf))
        #expect(isOutgoingYellow(exported.attribute(.backgroundColor, at: 6, effectiveRange: nil)))
    }

    @Test func aCopiedHighlightIsStillAHighlightWhenPastedBack() throws {
        // Paste reads the clipboard's RTF and asks isHighlight; the yellow must still count.
        let pastedBack = try RTFCodec.decode(OutgoingText.rtf(highlighted()))
        #expect(OutgoingText.isHighlight(pastedBack.attributes(at: 6, effectiveRange: nil)))
        #expect(!OutgoingText.isHighlight(pastedBack.attributes(at: 0, effectiveRange: nil)))
    }
}
