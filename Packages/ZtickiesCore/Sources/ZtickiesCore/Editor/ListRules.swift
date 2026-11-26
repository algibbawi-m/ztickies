import Foundation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public enum ListKind: String, Equatable, Sendable, CaseIterable { case checkbox, bullet, number }

/// What a list line starts with. Stored as real characters, so a list reads the same in any app.
public enum ListMarker: Hashable, Sendable {
    case bullet, number(Int), unchecked, checked

    public var kind: ListKind {
        switch self {
        case .bullet: .bullet
        case .number: .number
        case .unchecked, .checked: .checkbox
        }
    }

    /// The marker and its space, as typed into the note.
    public var text: String {
        switch self {
        case .bullet: "• "
        case .number(let value): "\(value). "
        case .unchecked: "☐ "
        case .checked: "☑ "
        }
    }
}

public struct ListPrefix: Equatable, Sendable {
    public let marker: ListMarker
    /// UTF-16 units, the space included.
    public let length: Int
}

/// The numbered lines that follow one another without a break: one list.
public struct NumberRun: Equatable, Sendable {
    /// From the first numbered line's start to the last one's end, its line break included.
    public let range: NSRange
    /// Each line's number, top to bottom.
    public let numbers: [Int]

    public init(range: NSRange, numbers: [Int]) {
        self.range = range
        self.numbers = numbers
    }
}

/// One replacement in the note's text. The caret belongs after `text`.
public struct ListEdit: Equatable, Sendable {
    public let range: NSRange
    public let text: String

    public init(range: NSRange, text: String) {
        self.range = range
        self.text = text
    }
}

/// The rules of lists (PLAN.md 5.6): a marker at the start of a line, then a space. No custom file format.
public enum ListRules {
    private static let bullet: unichar = 0x2022, unchecked: unichar = 0x2610, checked: unichar = 0x2611
    private static let space: unichar = 0x20, dot: unichar = 0x2E, tab: unichar = 0x09
    private static let digits: ClosedRange<unichar> = 0x30...0x39
    /// A longer number at the start of a line is a year or a figure, not a list.
    public static let largestNumber = 999

    public static func prefix(of line: String) -> ListPrefix? {
        let text = line as NSString
        return prefix(in: text, paragraph: NSRange(location: 0, length: text.length))
    }

    public static func prefix(in text: NSString, paragraph: NSRange) -> ListPrefix? {
        let start = paragraph.location, end = NSMaxRange(paragraph)
        guard paragraph.length >= 2 else { return nil }
        let first = text.character(at: start)
        if first == bullet || first == unchecked || first == checked {
            guard text.character(at: start + 1) == space else { return nil }
            return ListPrefix(marker: first == bullet ? .bullet : first == checked ? .checked : .unchecked, length: 2)
        }
        var index = start, value = 0
        while index < end, index - start < 3, digits.contains(text.character(at: index)) {
            value = value * 10 + Int(text.character(at: index) - digits.lowerBound)
            index += 1
        }
        guard index > start, index + 1 < end, text.character(at: index) == dot, text.character(at: index + 1) == space else { return nil }
        return ListPrefix(marker: .number(value), length: index + 2 - start)
    }

    /// `typed` is the line from its start to the caret, just after a space was typed.
    public static func shortcut(typed: String) -> String? {
        switch typed {
        case "- ": ListMarker.bullet.text
        case "[] ": ListMarker.unchecked.text
        default: nil
        }
    }

    /// Return in a list: the next item, or the end of the list when this item is empty. Nil is a plain Return.
    public static func newline(in string: String, selection: NSRange) -> ListEdit? {
        let text = string as NSString
        guard NSMaxRange(selection) <= text.length else { return nil }
        let paragraph = text.paragraphRange(for: NSRange(location: selection.location, length: 0))
        guard let prefix = prefix(in: text, paragraph: paragraph),
              selection.location >= paragraph.location + prefix.length else { return nil }
        let contentStart = paragraph.location + prefix.length
        let contentEnd = contentsEnd(of: paragraph, in: text)
        let content = text.substring(with: NSRange(location: contentStart, length: contentEnd - contentStart))
        if selection.length == 0, content.trimmingCharacters(in: .whitespaces).isEmpty {
            return ListEdit(range: NSRange(location: paragraph.location, length: contentEnd - paragraph.location), text: "")
        }
        let next: ListMarker = switch prefix.marker {
        case .bullet: .bullet
        case .number(let value): .number(value + 1)
        case .unchecked, .checked: .unchecked
        }
        return ListEdit(range: selection, text: "\n" + next.text)
    }

    /// Dictated words onto a card: they go after the last line with text, as the next item of its list or a plain
    /// line. Blank lines after it stay after the words. An item with a marker and nothing after it takes the
    /// words itself. Nil when the words are empty.
    public static func ontoTheEnd(of string: String, words: String, preservingBoundaryBreaks: Bool = false) -> ListEdit? {
        let words = words.trimmingCharacters(in: preservingBoundaryBreaks ? .whitespaces : .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        let text = string as NSString
        var last: NSRange?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            if !isBlank(enclosing, in: text) { last = enclosing }
        }
        guard let last else { return ListEdit(range: NSRange(location: 0, length: 0), text: words) }
        let contentEnd = contentsEnd(of: last, in: text)
        let insertion = NSRange(location: contentEnd, length: 0)
        if words.first?.isNewline == true { return ListEdit(range: insertion, text: words) }
        if words.first == ".", !DictationText.startsWithDecimalFraction(words[...]) {
            let hasPeriod = contentEnd > 0 && text.character(at: contentEnd - 1) == dot
            return ListEdit(range: insertion, text: hasPeriod ? String(words.dropFirst()) : words)
        }
        guard let prefix = prefix(in: text, paragraph: last) else {
            return ListEdit(range: NSRange(location: contentEnd, length: 0), text: "\n" + words)
        }
        let contentStart = last.location + prefix.length
        if Self.prefix(of: words) != nil {
            // The dictation supplies its own list. An empty old marker is replaced rather than stacked.
            if isBlank(NSRange(location: contentStart, length: contentEnd - contentStart), in: text) {
                return ListEdit(range: NSRange(location: last.location, length: contentEnd - last.location), text: words)
            }
            return ListEdit(range: insertion, text: "\n" + words)
        }
        if isBlank(NSRange(location: contentStart, length: contentEnd - contentStart), in: text) {
            return ListEdit(range: NSRange(location: contentStart, length: contentEnd - contentStart), text: words)
        }
        let next: ListMarker? = switch prefix.marker {
        case .bullet: .bullet
        case .number(let value): value + 1 > largestNumber ? nil : .number(value + 1)
        case .unchecked, .checked: .unchecked
        }
        return ListEdit(range: NSRange(location: contentEnd, length: 0), text: "\n" + (next?.text ?? "") + words)
    }

    /// Backspace with the caret right after the marker removes the marker as one piece.
    public static func backspace(in string: String, selection: NSRange) -> ListEdit? {
        let text = string as NSString
        guard selection.length == 0, selection.location <= text.length else { return nil }
        let paragraph = text.paragraphRange(for: selection)
        guard let prefix = prefix(in: text, paragraph: paragraph),
              selection.location == paragraph.location + prefix.length else { return nil }
        return ListEdit(range: NSRange(location: paragraph.location, length: prefix.length), text: "")
    }

    /// The format bar: every selected line takes the marker, or loses it when all of them have it already.
    public static func toggle(_ kind: ListKind, in string: String, selection: NSRange) -> [ListEdit] {
        let text = string as NSString
        guard NSMaxRange(selection) <= text.length else { return [] }
        var lines = paragraphs(in: text, covering: selection)
        if lines.count > 1 { lines.removeAll { isBlank($0, in: text) } }
        guard !lines.isEmpty else { return [] }
        let prefixes = lines.map { prefix(in: text, paragraph: $0) }
        if prefixes.allSatisfy({ $0?.marker.kind == kind }) {
            return zip(lines, prefixes).map { ListEdit(range: NSRange(location: $0.location, length: $1!.length), text: "") }
        }
        var number = 1
        if kind == .number, let first = lines.first, first.location > 0,
           case .number(let above)? = prefix(in: text, paragraph: text.paragraphRange(for: NSRange(location: first.location - 1, length: 0)))?.marker {
            number = above + 1
        }
        var edits: [ListEdit] = []
        for (line, old) in zip(lines, prefixes) {
            let marker: ListMarker = switch kind {
            case .bullet: .bullet
            case .number: .number(number)
            case .checkbox: old?.marker == .checked ? .checked : .unchecked
            }
            number += 1
            guard old?.marker != marker else { continue }
            edits.append(ListEdit(range: NSRange(location: line.location, length: old?.length ?? 0), text: marker.text))
        }
        return edits
    }

    /// The box of the line that holds `line`, if that line is a checkbox line.
    public static func box(in string: String, line location: Int) -> Int? {
        let text = string as NSString
        guard location <= text.length else { return nil }
        let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
        return prefix(in: text, paragraph: paragraph)?.marker.kind == .checkbox ? paragraph.location : nil
    }

    /// Ticks or unticks the box at `index`. Nil when `index` is not a box at the start of a line.
    public static func tick(in string: String, at index: Int) -> ListEdit? {
        let text = string as NSString
        guard index < text.length, box(in: string, line: index) == index else { return nil }
        let other: ListMarker = text.character(at: index) == checked ? .unchecked : .checked
        return ListEdit(range: NSRange(location: index, length: 1), text: String(other.text.prefix(1)))
    }

    /// Keeps the numbered lines around `location` counting up by one. The first number of a run is kept.
    public static func renumber(in string: String, around location: Int) -> [ListEdit] {
        let text = string as NSString
        func number(_ paragraph: NSRange) -> (value: Int, digits: Int)? {
            guard let prefix = prefix(in: text, paragraph: paragraph), case .number(let value) = prefix.marker else { return nil }
            return (value, prefix.length - 2)
        }
        var current = text.paragraphRange(for: NSRange(location: min(location, text.length), length: 0))
        guard number(current) != nil else { return [] }
        while current.location > 0 {
            let above = text.paragraphRange(for: NSRange(location: current.location - 1, length: 0))
            guard number(above) != nil else { break }
            current = above
        }
        var edits: [ListEdit] = []
        var expected: Int?
        while let found = number(current) {
            if let expected, expected != found.value {
                guard expected <= largestNumber else { break }
                edits.append(ListEdit(range: NSRange(location: current.location, length: found.digits), text: String(expected)))
            }
            expected = (expected ?? found.value) + 1
            guard NSMaxRange(current) < text.length else { break }
            current = text.paragraphRange(for: NSRange(location: NSMaxRange(current), length: 0))
        }
        return edits
    }

    /// The list that the numbered line `paragraph` belongs to: every numbered line directly above and below it.
    /// Nil when `paragraph` is not a numbered line. A blank line or a line of another kind ends the list,
    /// as it does for `renumber`.
    public static func numberRun(in text: NSString, paragraph: NSRange) -> NumberRun? {
        func number(_ paragraph: NSRange) -> Int? {
            guard case .number(let value)? = prefix(in: text, paragraph: paragraph)?.marker else { return nil }
            return value
        }
        guard let own = number(paragraph) else { return nil }
        var numbers = [own]
        var first = paragraph, last = paragraph
        while first.location > 0 {
            let above = text.paragraphRange(for: NSRange(location: first.location - 1, length: 0))
            guard let value = number(above) else { break }
            numbers.insert(value, at: 0)
            first = above
        }
        while NSMaxRange(last) < text.length {
            let below = text.paragraphRange(for: NSRange(location: NSMaxRange(last), length: 0))
            guard let value = number(below) else { break }
            numbers.append(value)
            last = below
        }
        return NumberRun(range: NSRange(location: first.location, length: NSMaxRange(last) - first.location), numbers: numbers)
    }

    /// Other apps write a list item as TAB, marker, TAB; the web importer writes a number without its dot.
    /// Returns how much to replace, and our marker for it.
    public static func foreignMarker(_ line: String) -> (length: Int, text: String)? {
        let text = line as NSString
        var index = 0
        while index < text.length, text.character(at: index) == tab { index += 1 }
        guard index > 0, index < text.length else { return nil }
        let close = text.range(of: "\t", range: NSRange(location: index, length: text.length - index))
        guard close.location != NSNotFound, close.location > index, close.location - index <= 5 else { return nil }
        let marker = text.substring(with: NSRange(location: index, length: close.location - index))
        let number = marker.prefix { $0.isASCII && $0.isNumber }
        let ours: String
        if let value = Int(number), value <= largestNumber, ["", ".", ")"].contains(String(marker.dropFirst(number.count))) {
            ours = ListMarker.number(value).text
        } else if marker == "☐" || marker == "☑" {
            ours = marker + " "
        } else if marker.contains(where: \.isLetter) {
            // "a." or "iv.": kept as the text it is. Lettered lists are not a kind of list here.
            ours = marker + " "
        } else {
            ours = ListMarker.bullet.text
        }
        return (close.location + 1, ours)
    }

    #if canImport(AppKit) || canImport(UIKit)
    /// Pasted or older text that carries the system's list structure: its markers become ours, in place.
    /// The structure arrives in two forms. The web importer leaves TAB, marker, TAB in the text. The RTF
    /// reader removes the marker from the text and keeps only the structure, so the marker is written back.
    /// Nested levels are flattened: every item becomes a line of one flat list.
    @MainActor
    public static func adoptingForeignLists(_ source: NSAttributedString) -> NSAttributedString {
        let text = source.string as NSString
        var edits: [ListEdit] = []
        var seen: [ObjectIdentifier: Int] = [:]
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            guard range.length > 0,
                  let style = source.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                  let list = style.textLists.last else { return }
            let item = seen[ObjectIdentifier(list), default: 0]
            seen[ObjectIdentifier(list)] = item + 1
            if let marker = foreignMarker(text.substring(with: range)) {
                edits.append(ListEdit(range: NSRange(location: range.location, length: marker.length), text: marker.text))
                return
            }
            let format = list.markerFormat.rawValue
            let ours: ListMarker
            if ["decimal", "alpha", "roman", "octal", "hexadecimal"].contains(where: format.contains) {
                ours = .number(min(list.startingItemNumber + item, largestNumber))
            } else {
                ours = format.contains("box") ? .unchecked : .bullet
            }
            edits.append(ListEdit(range: NSRange(location: range.location, length: 0), text: ours.text))
        }
        guard !edits.isEmpty else { return source }
        let result = NSMutableAttributedString(attributedString: source)
        for edit in edits.reversed() { result.replaceCharacters(in: edit.range, with: edit.text) }
        return result
    }
    #endif

    private static func contentsEnd(of paragraph: NSRange, in text: NSString) -> Int {
        var end = 0
        text.getParagraphStart(nil, end: nil, contentsEnd: &end, for: paragraph)
        return end
    }

    private static func isBlank(_ paragraph: NSRange, in text: NSString) -> Bool {
        let end = contentsEnd(of: paragraph, in: text)
        return text.substring(with: NSRange(location: paragraph.location, length: end - paragraph.location))
            .trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func paragraphs(in text: NSString, covering selection: NSRange) -> [NSRange] {
        let whole = text.paragraphRange(for: selection)
        var result: [NSRange] = []
        var location = whole.location
        repeat {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            result.append(paragraph)
            location = NSMaxRange(paragraph)
            // A selection that ends at the start of a line does not include that line.
        } while location < NSMaxRange(whole) && paragraph(at: location, isInside: selection)
        return result
    }

    private static func paragraph(at location: Int, isInside selection: NSRange) -> Bool {
        selection.length == 0 ? false : location < NSMaxRange(selection)
    }
}
