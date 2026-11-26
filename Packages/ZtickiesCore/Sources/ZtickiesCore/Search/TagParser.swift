import Foundation

public struct TagCount: Equatable, Sendable {
    /// The tag as first written, without its hash.
    public let name: String
    /// What two spellings of one tag share.
    public let key: String
    /// How many stickies carry it.
    public let count: Int
}

/// Tags are any `#word` in a sticky's text. They are found each time, never stored (PLAN.md 5.6).
public enum TagParser {
    /// Two spellings of one tag ("Work", "work", "Café", "cafe") share a key.
    public static func key(_ tag: String) -> String { SearchIndex.fold(tag) }

    /// The tags of one text in the order they first appear, each once, as first written.
    public static func tags(in text: String) -> [String] {
        var found: [String] = []
        var keys: Set<String> = []
        for range in ranges(in: text) {
            let word = text[text.index(after: range.lowerBound)..<range.upperBound]
            if keys.insert(key(String(word))).inserted { found.append(String(word)) }
        }
        return found
    }

    /// Where every tag is written in a text, hash included, in order. A tag written twice is listed twice.
    public static func ranges(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let hash = index
            let character = text[index]
            defer { previous = character }
            index = text.index(after: index)
            // A hash that follows a letter, a digit, a slash or another hash is part of something else.
            guard character == "#", previous.map({ !$0.isLetter && !$0.isNumber && !"/#&".contains($0) }) ?? true else { continue }
            var end = index
            while end < text.endIndex, isWord(text[end]) { end = text.index(after: end) }
            var word = text[index..<end]
            while let last = word.last, last == "-" || last == "_" { word = word.dropLast() }
            guard word.contains(where: \.isLetter) else { continue }
            found.append(hash..<word.endIndex)
        }
        return found
    }

    public static func has(_ key: String, in text: String) -> Bool {
        tags(in: text).contains { self.key($0) == key }
    }

    /// Every tag across these texts, by name, with the number of texts that carry it.
    public static func list(in texts: [String]) -> [TagCount] {
        var names: [String: String] = [:]
        var counts: [String: Int] = [:]
        for text in texts {
            for tag in tags(in: text) {
                let key = key(tag)
                if names[key] == nil { names[key] = tag }
                counts[key, default: 0] += 1
            }
        }
        return counts.keys.sorted().map { TagCount(name: names[$0]!, key: $0, count: counts[$0]!) }
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "-"
    }
}
