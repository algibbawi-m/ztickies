import Foundation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// A sticky's text as Markdown (PLAN.md 5.6: Markdown is an export, never the stored format).
/// Kept: bold, italic, strikethrough, links, and the three kinds of list. Checkboxes read `- [ ]` and `- [x]`.
/// Markdown has no underline or highlight: those words are written plain.
public enum MarkdownExporter {
    public static func markdown(from text: NSAttributedString) -> String {
        let string = text.string as NSString
        var blocks: [(text: String, list: ListKind?)] = []
        var location = 0
        while location < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(paragraph)
            // The line without its line break.
            var line = paragraph
            while line.length > 0, let scalar = UnicodeScalar(string.character(at: NSMaxRange(line) - 1)),
                  CharacterSet.newlines.contains(scalar) { line.length -= 1 }
            let prefix = ListRules.prefix(in: string, paragraph: line)
            let content = NSRange(location: line.location + (prefix?.length ?? 0), length: line.length - (prefix?.length ?? 0))
            let body = inline(text, in: content, startsLine: prefix == nil)
            guard let prefix else {
                if !body.trimmingCharacters(in: .whitespaces).isEmpty { blocks.append((body, nil)) }
                continue
            }
            let mark: String
            switch prefix.marker {
            case .bullet: mark = "- "
            case .number(let number): mark = "\(number). "
            case .unchecked: mark = "- [ ] "
            case .checked: mark = "- [x] "
            }
            blocks.append((mark + body, prefix.marker.kind))
        }
        var result = ""
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                // Items of one list stay together; a checklist and bullets are both "-" lists in Markdown.
                let before = blocks[index - 1].list
                let sameList = before != nil && block.list != nil && (before == .number) == (block.list == .number)
                result += sameList ? "\n" : "\n\n"
            }
            result += block.text
        }
        return result.isEmpty ? "" : result + "\n"
    }

    private struct Style: Equatable {
        var bold = false, italic = false, strike = false
        var link: String?
    }

    /// One line's words with their marks. Stretches that look the same in Markdown are written as one.
    private static func inline(_ text: NSAttributedString, in range: NSRange, startsLine: Bool) -> String {
        var runs: [(style: Style, text: String)] = []
        text.enumerateAttributes(in: range) { attributes, runRange, _ in
            var style = Style()
            #if canImport(AppKit)
            if let font = attributes[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                style.bold = traits.contains(.bold)
                style.italic = traits.contains(.italic)
            }
            #elseif canImport(UIKit)
            if let font = attributes[.font] as? UIFont {
                let traits = font.fontDescriptor.symbolicTraits
                style.bold = traits.contains(.traitBold)
                style.italic = traits.contains(.traitItalic)
            }
            #endif
            if let strike = attributes[.strikethroughStyle] as? NSNumber, strike.intValue != 0 { style.strike = true }
            if let url = attributes[.link] as? URL { style.link = url.absoluteString }
            else if let url = attributes[.link] as? String { style.link = url }
            let piece = (text.string as NSString).substring(with: runRange)
            if let last = runs.last, last.style == style { runs[runs.count - 1].text += piece } else { runs.append((style, piece)) }
        }
        var line = ""
        for (index, run) in runs.enumerated() {
            let escaped = escape(run.text, startsLine: startsLine && index == 0)
            // Marks must touch the words: spaces at either end stay outside them.
            let core = escaped.trimmingCharacters(in: .whitespaces)
            guard run.style != Style(), !core.isEmpty else { line += escaped; continue }
            let leading = String(escaped.prefix { $0 == " " || $0 == "\t" })
            let trailing = String(escaped.reversed().prefix { $0 == " " || $0 == "\t" }.reversed())
            var marked = core
            if run.style.strike { marked = "~~\(marked)~~" }
            if run.style.italic { marked = "*\(marked)*" }
            if run.style.bold { marked = "**\(marked)**" }
            if let link = run.style.link {
                let needsBrackets = link.contains(" ") || link.contains("(") || link.contains(")")
                marked = "[\(marked)](\(needsBrackets ? "<\(link)>" : link))"
            }
            line += leading + marked + trailing
        }
        return line
    }

    /// Puts a backslash before each character that Markdown would read as a mark.
    private static func escape(_ text: String, startsLine: Bool) -> String {
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            switch character {
            case "\\", "*", "`", "[", "]":
                result += "\\"
            case "_":
                // An underscore inside a word is only a letter (snake_case); at a word's edge it would start italics.
                let before = index > 0 && (characters[index - 1].isLetter || characters[index - 1].isNumber)
                let after = index + 1 < characters.count && (characters[index + 1].isLetter || characters[index + 1].isNumber)
                if !(before && after) { result += "\\" }
            case "<":
                if index + 1 < characters.count, characters[index + 1].isLetter || characters[index + 1] == "/" { result += "\\" }
            case "#", ">", "-", "+":
                // Only at the start of a line, and (but for the quote mark) only before a space: `#work` is a tag.
                if startsLine, index == 0,
                   character == ">" || (characters.count > 1 && characters[1] == " ") { result += "\\" }
            default: break
            }
            result.append(character)
        }
        return result
    }
}

/// File names for exported stickies: the first line, made safe for a file system.
public enum ExportNames {
    public static let longest = 60

    public static func name(for plainText: String) -> String {
        var line = plainText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        if let prefix = ListRules.prefix(of: line) { line = (line as NSString).substring(from: prefix.length) }
        var name = String(line.map { character -> Character in
            if character == "/" || character == ":" || character == "\\" { return "-" }
            // A control character, or an invisible mark that stands alone, becomes a space. An invisible joiner
            // inside a character stays: it holds a family emoji together and keeps Persian letters apart.
            let scalars = character.unicodeScalars
            let unsafe = scalars.contains { $0.properties.generalCategory == .control }
                || scalars.allSatisfy { CharacterSet.controlCharacters.contains($0) }
            return unsafe ? " " : character
        })
        name = name.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        // A leading dot would hide the file.
        while name.hasPrefix(".") { name.removeFirst() }
        name = fitted(String(name.prefix(longest)), bytes: nameBytes)
        return name.isEmpty ? "Untitled" : name
    }

    /// A file name may be 255 UTF-8 bytes, and one emoji or vowelled Arabic letter can take many.
    /// Room is kept for the longest extension, ".rtf".
    static let nameBytes = 255 - 4

    /// The longest start of `text` that fits in `bytes`, cut between characters, never inside one.
    /// Counted in decomposed form, the larger form the file system may store.
    static func fitted(_ text: String, bytes: Int) -> String {
        var result = ""
        var used = 0
        for character in text {
            used += String(character).decomposedStringWithCanonicalMapping.utf8.count
            if used > bytes { break }
            result.append(character)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// The name, or the name with the next free number. Names that differ only by case count as the same:
    /// the Mac's file system treats them so.
    public static func unique(_ name: String, taken: inout Set<String>) -> String {
        var candidate = name
        var number = 1
        while taken.contains(candidate.lowercased()) {
            number += 1
            // The number must not push a long name over the limit, so the name gives way to it.
            let suffix = " \(number)"
            candidate = fitted(name, bytes: nameBytes - suffix.utf8.count) + suffix
        }
        taken.insert(candidate.lowercased())
        return candidate
    }
}

public enum ExportFormat: String, Sendable {
    case rtf, markdown

    public var fileExtension: String { self == .rtf ? "rtf" : "md" }
}

/// Writes exported stickies. It only ever creates new files and folders; nothing is overwritten.
@MainActor
public enum NoteExporter {
    /// A sticky's text for another app: the same words and formats, without the ink colour Ztickies stores.
    /// That colour belongs to Ztickies' light or dark paper; on another app's page it can be unreadable.
    public static func text(of note: Note) throws -> NSAttributedString {
        OutgoingText.forOtherApps(try RTFCodec.decode(note.rtfData))
    }

    /// The bytes of one exported sticky.
    public static func data(for note: Note, as format: ExportFormat) throws -> Data {
        switch format {
        // As is: the outgoing text sets its own colours (the highlighted word's ink), which must not be stripped.
        case .rtf: try RTFCodec.encodeAsIs(text(of: note))
        case .markdown: Data(MarkdownExporter.markdown(from: try RTFCodec.decode(note.rtfData)).utf8)
        }
    }

    /// "Export all": one Markdown file per sticky, named after its first line, in a new folder
    /// "Ztickies Export 2026-11-13" inside `folder`. Returns the new folder.
    @discardableResult
    public static func exportAll(_ notes: [Note], boards: [NoteBoard]? = nil, into folder: URL, now: Date = Date(),
                                 calendar: Calendar = .current) throws -> URL {
        let files = FileManager.default
        let base = "Ztickies Export \(DayStamp.string(for: now, calendar: calendar))"
        var target = folder.appendingPathComponent(base, isDirectory: true)
        var number = 1
        while files.fileExists(atPath: target.path) {
            number += 1
            target = folder.appendingPathComponent("\(base) \(number)", isDirectory: true)
        }
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        if let boards {
            let active = boards.filter { $0.deletedAt == nil }
            let ids = Set(active.map(\.id))
            let grouped = Dictionary(grouping: notes) { note in
                note.details.board.flatMap { ids.contains($0) ? $0 : nil } ?? NoteBoard.mainID
            }
            var names = active.map { ($0.id, $0.name) }
            if !ids.contains(NoteBoard.mainID) { names.insert((NoteBoard.mainID, "Main"), at: 0) }
            var taken = Set<String>()
            for (id, title) in names {
                let name = ExportNames.unique(ExportNames.name(for: title), taken: &taken)
                let directory = target.appendingPathComponent(name, isDirectory: true)
                try files.createDirectory(at: directory, withIntermediateDirectories: false)
                try writeWithDoneFolder(grouped[id, default: []], into: directory)
            }
        } else {
            try writeWithDoneFolder(notes, into: target)
        }
        return target
    }

    private static func writeWithDoneFolder(_ notes: [Note], into target: URL) throws {
        try write(notes.filter { $0.details.doneAt == nil }, into: target)
        let completed = notes.filter { $0.details.doneAt != nil }
        guard !completed.isEmpty else { return }
        let done = target.appendingPathComponent("Done", isDirectory: true)
        try FileManager.default.createDirectory(at: done, withIntermediateDirectories: false)
        try write(completed, into: done)
    }

    private static func write(_ notes: [Note], into target: URL) throws {
        var taken = Set<String>()
        for note in notes {
            let name = ExportNames.unique(ExportNames.name(for: note.plainText), taken: &taken)
            let text = MarkdownExporter.markdown(from: try RTFCodec.decode(note.rtfData))
            // The folder is new, so there is nothing to replace; the option makes that a rule, not a hope.
            try Data(text.utf8).write(to: target.appendingPathComponent(name).appendingPathExtension("md"),
                                      options: .withoutOverwriting)
        }
    }
}
