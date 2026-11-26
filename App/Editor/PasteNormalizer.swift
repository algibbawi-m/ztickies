import AppKit
import ZtickiesCore

/// Keeps text semantics while the theme owns fonts, sizes, ink and highlight colour.
@MainActor
enum PasteNormalizer {
    /// What a pasteboard holds, as text: rich text first, then a web page's, then plain. Nil: no text on it.
    static func read(_ pasteboard: NSPasteboard, plain: Bool = false) throws -> NSAttributedString? {
        if !plain, let data = pasteboard.data(forType: .rtf) { return try RTFCodec.decode(data) }
        if !plain, let html = pasteboard.string(forType: .html) { return try RTFCodec.decodePastedHTML(html) }
        return pasteboard.string(forType: .string).map { NSAttributedString(string: $0) }
    }

    /// `keepChosenColours`: for a sticky's own text (opening it, a light/dark switch, a format). A colour that
    /// is not the default ink was chosen on purpose and stays. A paste leaves it false: foreign colours go.
    static func normalize(_ source: NSAttributedString, dark: Bool, plain: Bool = false,
                          keepChosenColours: Bool = false) -> NSAttributedString {
        // A list from another app arrives with the system's list structure; its markers become real characters.
        let source = plain ? source : ListRules.adoptingForeignLists(source)
        let result = NSMutableAttributedString(string: source.string)
        let ink = Theme.editorInk(dark: dark)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attributes, range, _ in
            var clean = Theme.editorAttributes(dark: dark)
            if !plain {
                let traits = (attributes[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
                clean[.font] = font(bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask))
                for key in [NSAttributedString.Key.underlineStyle, .strikethroughStyle] {
                    if let value = attributes[key] as? NSNumber, value.intValue != 0 { clean[key] = NSUnderlineStyle.single.rawValue }
                }
                if OutgoingText.isHighlight(attributes) { clean[.backgroundColor] = ink.withAlphaComponent(Theme.editorHighlightOpacity) }
                if let link = attributes[.link] { clean[.link] = link; clean[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if keepChosenColours, let chosen = attributes[.foregroundColor] as? NSColor, !RTFCodec.isDefaultInk(chosen) {
                    clean[.foregroundColor] = chosen
                }
            }
            result.setAttributes(clean, range: range)
        }
        // Text-only v1: a pasted object must not leave an invisible attachment character behind.
        let object = "\u{FFFC}"
        while let range = result.string.range(of: object) { result.deleteCharacters(in: NSRange(range, in: result.string)) }
        ListStyle.restyle(result, in: NSRange(location: 0, length: result.length), dark: dark)
        return result
    }

    static func font(bold: Bool, italic: Bool) -> NSFont {
        let base = NSFont.systemFont(ofSize: Theme.editorFont, weight: bold ? .bold : .regular)
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }
}
