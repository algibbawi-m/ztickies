import AppKit
import ZtickiesCore

/// A stretch of a sticky's text that is set one way.
struct CardRun: Hashable {
    var text: String
    var bold = false, italic = false, underline = false, strike = false, highlight = false, tag = false
    /// A colour chosen on purpose for these words; nil: the paper's ink.
    var color: NSColor?
}

/// One line of a sticky as a card shows it: its list marker, if it has one, and its text.
struct CardLine: Hashable {
    var marker: ListMarker?
    var runs: [CardRun]
    var rightToLeft = false

    var isTicked: Bool { marker == .checked }
}

/// Turns a sticky's stored text into the lines a card and a mini draw (DESIGN.md 8.3).
/// Only the drawing changes: the stored characters, the ☐ and ☑ among them, stay as they are.
@MainActor
enum CardText {
    /// A card shows no more than this; the rest is under the fade at its foot.
    static let lineLimit = 24
    static let lineLength = 400

    private static var cache: [UUID: (data: Data, lines: [CardLine])] = [:]

    /// The lines of a note. Reading rich text costs time, so each note is read once per change.
    static func lines(of note: Note) -> [CardLine] {
        if let known = cache[note.id], known.data == note.rtfData { return known.lines }
        let lines = (try? RTFCodec.decode(note.rtfData)).map(lines(from:)) ?? plain(note.plainText)
        cache[note.id] = (note.rtfData, lines)
        return lines
    }

    static func forget(except live: Set<UUID>) { cache = cache.filter { live.contains($0.key) } }

    static func plain(_ text: String) -> [CardLine] { lines(from: NSAttributedString(string: text)) }

    static func lines(from text: NSAttributedString) -> [CardLine] {
        let string = text.string as NSString
        var lines: [CardLine] = []
        var location = 0
        while location < string.length, lines.count < lineLimit {
            var end = 0, contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let paragraph = NSRange(location: location, length: contentsEnd - location)
            let prefix = ListRules.prefix(in: string, paragraph: paragraph)
            let start = location + (prefix?.length ?? 0)
            let content = NSRange(location: start, length: min(lineLength, max(0, contentsEnd - start)))
            let words = string.substring(with: content)
            lines.append(CardLine(marker: prefix?.marker, runs: runs(of: text, in: content, words: words),
                                  rightToLeft: TextDirection.isRightToLeft(words)))
            location = end
        }
        // Trailing empty lines would only push the fade up.
        while let last = lines.last, last.marker == nil, last.runs.isEmpty { lines.removeLast() }
        return lines
    }

    private static func runs(of text: NSAttributedString, in content: NSRange, words: String) -> [CardRun] {
        guard content.length > 0 else { return [] }
        let tags = TagParser.ranges(in: words).map { range -> NSRange in
            let local = NSRange(range, in: words)
            return NSRange(location: content.location + local.location, length: local.length)
        }
        // Cut where the setting changes and where a tag starts or ends.
        var cuts: Set<Int> = [content.location, NSMaxRange(content)]
        text.enumerateAttributes(in: content) { _, range, _ in cuts.insert(range.location) }
        for tag in tags { cuts.insert(tag.location); cuts.insert(NSMaxRange(tag)) }
        let ordered = cuts.sorted()
        let string = text.string as NSString
        var runs: [CardRun] = []
        for (from, to) in zip(ordered, ordered.dropFirst()) {
            let attributes = text.attributes(at: from, effectiveRange: nil)
            let traits = (attributes[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            func on(_ key: NSAttributedString.Key) -> Bool { ((attributes[key] as? NSNumber)?.intValue ?? 0) != 0 }
            let run = CardRun(text: string.substring(with: NSRange(location: from, length: to - from)),
                              bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask),
                              // A link is underlined, in ink (DESIGN.md 8.3).
                              underline: on(.underlineStyle) || attributes[.link] != nil, strike: on(.strikethroughStyle),
                              highlight: attributes[.backgroundColor] != nil,
                              tag: tags.contains { $0.location <= from && to <= NSMaxRange($0) },
                              // An older file's ink is the paper's ink, not a choice.
                              color: (attributes[.foregroundColor] as? NSColor).flatMap { RTFCodec.isDefaultInk($0) ? nil : $0 })
            if var last = runs.last, last.text.isEmpty == false, same(last, run) {
                last.text += run.text
                runs[runs.count - 1] = last
            } else {
                runs.append(run)
            }
        }
        return runs
    }

    private static func same(_ a: CardRun, _ b: CardRun) -> Bool {
        var a = a, b = b
        a.text = ""; b.text = ""
        // Two tags side by side stay two capsules.
        return a == b && !a.tag
    }
}
