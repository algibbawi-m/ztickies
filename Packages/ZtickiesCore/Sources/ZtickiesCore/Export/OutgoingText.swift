import Foundation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// A sticky's rich text as it leaves Ztickies: copied, dragged out, shared or exported as Rich Text.
/// Inside the app the theme owns the colours; another app's page must not inherit them.
@MainActor
public enum OutgoingText {
    /// The same words and formats (bold, italic, underline, strike, links, lists), without Ztickies' ink.
    /// Only a highlighted word keeps a colour, so that it reads on its yellow.
    public static func forOtherApps(_ text: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        // With no text colour, the receiving app uses its own, so dark-paper ink is not near-white on white.
        out.removeAttribute(.foregroundColor, range: NSRange(location: 0, length: out.length))
        #if canImport(AppKit) || canImport(UIKit)
        // Inside the app a highlight is the ink at low opacity; on a white page that is invisible, and apps
        // that drop the opacity show a solid dark or pale bar. Out of the app it is one opaque highlighter.
        var highlights: [NSRange] = []
        out.enumerateAttributes(in: NSRange(location: 0, length: out.length)) { attributes, range, _ in
            if isHighlight(attributes) { highlights.append(range) }
        }
        // A highlighted word also carries a dark ink: with none, an app with a dark page would draw it
        // white on the yellow. Words that are not highlighted keep no colour and take the other app's own.
        for range in highlights {
            out.addAttributes([.backgroundColor: outgoingHighlight, .foregroundColor: outgoingHighlightInk], range: range)
        }
        #endif
        return out
    }

    #if canImport(AppKit)
    /// The one highlight colour text carries out of Ztickies: a soft yellow that black text reads on.
    /// It lives here and not in the app's Theme.swift because the core cannot see the app's Theme.
    static let outgoingHighlight = NSColor(srgbRed: 1, green: 0xF0 / 255, blue: 0x8A / 255, alpha: 1)
    /// The ink on that yellow: the light paper's ink, #1D1B16.
    static let outgoingHighlightInk = NSColor(srgbRed: 0x1D / 255, green: 0x1B / 255, blue: 0x16 / 255, alpha: 1)
    #elseif canImport(UIKit)
    static let outgoingHighlight = UIColor(red: 1, green: 0xF0 / 255, blue: 0x8A / 255, alpha: 1)
    static let outgoingHighlightInk = UIColor(red: 0x1D / 255, green: 0x1B / 255, blue: 0x16 / 255, alpha: 1)
    #endif

    /// Whether pasted text counts as highlighted: any background colour does. The editor then gives
    /// it the theme's own highlight, so a highlight copied out of Ztickies is one again when pasted back.
    public static func isHighlight(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        attributes[.backgroundColor] != nil
    }

    /// RTF bytes for a pasteboard or a file, made from text as the editor holds it.
    public static func rtf(_ text: NSAttributedString) throws -> Data {
        // As is: the highlighted word's ink is the light paper's default ink, which a note's file leaves out.
        try RTFCodec.encodeAsIs(forOtherApps(text))
    }

    /// RTF bytes for a pasteboard, made from a sticky's saved RTF.
    public static func rtf(fromSaved data: Data) throws -> Data {
        try rtf(RTFCodec.decode(data))
    }
}
