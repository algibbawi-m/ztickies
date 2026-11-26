import Foundation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// The only platform bridge in the core. RTF bytes stay intact in NoteStore;
/// conversion happens only when making text or reading a preview/editor value.
///
/// What a stored colour means (owner, Nov 17): a run with no text colour is written in the default ink,
/// whatever the appearance; any other colour was chosen on purpose and is kept exactly.
@MainActor
public enum RTFCodec {
    /// RTF for a sticky's file. The default ink is left out, so the file opens with normal text in TextEdit
    /// and any app. Every writer of note text comes through here.
    public static func encode(_ text: NSAttributedString) throws -> Data {
        try encodeAsIs(withoutDefaultInk(text))
    }

    /// RTF with every colour as given. For text leaving the app (copy, export), which sets its own colours.
    static func encodeAsIs(_ text: NSAttributedString) throws -> Data {
        #if canImport(AppKit) || canImport(UIKit)
        let data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return withoutAutomaticLineColour(data)
        #else
        throw NoteStoreError.invalidRTF
        #endif
    }

    /// Cocoa writes an underline or strike with no colour as `\ulc0` / `\strikec0`, and its own reader (TextEdit,
    /// Mail, Notes) takes that as an explicit black line: under light text on a dark page it shows. Without the
    /// word, the line follows the text's colour. Only when no line in the text has a colour of its own: there a
    /// `\ulc0` ends the previous run's colour, and taking it out would carry that colour on.
    static func withoutAutomaticLineColour(_ data: Data) -> Data {
        guard var rtf = String(data: data, encoding: .utf8),
              rtf.range(of: #"\\(ulc|strikec)[1-9]"#, options: .regularExpression) == nil else { return data }
        // `(?<!\\)`: a `\\` is a backslash typed in the text, never a control word.
        rtf = rtf.replacingOccurrences(of: #"(?<!\\)\\(ulc|strikec)0(?![0-9]) ?"#, with: "", options: .regularExpression)
        return Data(rtf.utf8)
    }

    /// HTML is reduced to a resource-free fragment before Apple's importer can see it.
    public static func decodePastedHTML(_ html: String) throws -> NSAttributedString {
        #if canImport(AppKit) || canImport(UIKit)
        let fragment = HTMLPasteSanitizer.sanitize(html)
        return try NSAttributedString(data: Data(fragment.utf8), options: [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue
        ], documentAttributes: nil)
        #else
        throw NoteStoreError.invalidRTF
        #endif
    }

    public static func decode(_ data: Data) throws -> NSAttributedString {
        // Do not let the system's permissive importer turn arbitrary damaged bytes into a blank note.
        guard data.starts(with: Data("{\\rtf".utf8)) else { throw NoteStoreError.invalidRTF }
        #if canImport(AppKit) || canImport(UIKit)
        let text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        return withoutPlainLineColour(text)
        #else
        throw NoteStoreError.invalidRTF
        #endif
    }

    /// An underline or strike colour that is black (how Cocoa reads `\ulc0`) or a default ink means "follow the
    /// text": it is dropped, so it never reaches the editor, a card, a copy or an export. A chosen one stays.
    static func withoutPlainLineColour(_ text: NSAttributedString) -> NSAttributedString {
        var plain: [(NSAttributedString.Key, NSRange)] = []
        for key in [NSAttributedString.Key.underlineColor, .strikethroughColor] {
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                if value != nil, isBlack(value) || isDefaultInk(value) { plain.append((key, range)) }
            }
        }
        guard !plain.isEmpty else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        for (key, range) in plain { out.removeAttribute(key, range: range) }
        return out
    }

    // MARK: The default ink

    /// The two inks the editor has written text in since it first existed (light paper #1D1B16, dark paper
    /// #F3EFE6), as sRGB 0-255. They live here and not in the app's Theme.swift because the core cannot see
    /// the app's Theme, as OutgoingText keeps its two colours; they must match `Theme.ink`.
    static let defaultInks: [(red: Double, green: Double, blue: Double)] = [(0x1D, 0x1B, 0x16), (0xF3, 0xEF, 0xE6)]
    /// About one step of 255 per channel: an RTF round trip moves a colour by far less than this.
    static let inkTolerance = 1.0

    /// Whether a text colour is one of the two default inks, at any opacity (a ticked line's ink is faded).
    /// Anything that is not a colour, or cannot be read as sRGB, is not the default ink and is kept.
    public static func isDefaultInk(_ value: Any?) -> Bool {
        guard let (r, g, b) = sRGB255(value) else { return false }
        return defaultInks.contains {
            abs($0.red - r) <= inkTolerance && abs($0.green - g) <= inkTolerance && abs($0.blue - b) <= inkTolerance
        }
    }

    /// Black within the same tolerance, at any opacity.
    static func isBlack(_ value: Any?) -> Bool {
        guard let (r, g, b) = sRGB255(value) else { return false }
        return r <= inkTolerance && g <= inkTolerance && b <= inkTolerance
    }

    /// A colour's sRGB channels on the 0-255 scale; nil for anything that is not a colour or has no sRGB form.
    private static func sRGB255(_ value: Any?) -> (Double, Double, Double)? {
        #if canImport(AppKit)
        guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return nil }
        return (Double(color.redComponent) * 255, Double(color.greenComponent) * 255, Double(color.blueComponent) * 255)
        #elseif canImport(UIKit)
        var (cr, cg, cb, ca): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        guard let color = value as? UIColor, color.getRed(&cr, green: &cg, blue: &cb, alpha: &ca) else { return nil }
        return (Double(cr) * 255, Double(cg) * 255, Double(cb) * 255)
        #else
        return nil
        #endif
    }

    /// Where the ink is named: the text colour, and the underline and strike colours that older files carry
    /// as the same ink (`\ulc`, `\strikec`). The highlight (background) is stored as it always was.
    static let inkKeys: [NSAttributedString.Key] = [.foregroundColor, .underlineColor, .strikethroughColor]

    /// Whether any run of the text is coloured in a default ink.
    public static func hasDefaultInk(_ text: NSAttributedString) -> Bool {
        var found = false
        for key in inkKeys where !found {
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, _, stop in
                if isDefaultInk(value) { found = true; stop.pointee = true }
            }
        }
        return found
    }

    /// The same text with the default ink taken off. Chosen colours, highlights and formats stay.
    public static func withoutDefaultInk(_ text: NSAttributedString) -> NSAttributedString {
        guard hasDefaultInk(text) else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        for key in inkKeys {
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                if isDefaultInk(value) { out.removeAttribute(key, range: range) }
            }
        }
        return out
    }
}
