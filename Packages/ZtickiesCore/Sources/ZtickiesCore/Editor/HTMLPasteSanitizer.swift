import Foundation

/// Builds a resource-free HTML fragment before the system text importer sees it.
/// Unknown tags lose their attributes; active/resource containers lose their contents.
public enum HTMLPasteSanitizer {
    public static func sanitize(_ html: String) -> String {
        let allowed: Set<String> = ["b", "strong", "i", "em", "u", "s", "strike", "del", "mark", "p", "div", "br", "ul", "ol", "li", "blockquote", "pre", "span", "a"]
        let discarded: Set<String> = ["head", "style", "script", "iframe", "object", "svg", "math", "template"]
        // Block tags that are not let through still end a line; without that a heading runs into the next one.
        // Each is written as a bare div, so none of its own attributes reach the importer.
        let blocks: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "header", "footer", "nav",
                                   "aside", "main", "address", "figure", "figcaption", "caption", "dl", "dt", "dd",
                                   "details", "summary", "fieldset", "tr"]
        let tableParts: Set<String> = ["table", "thead", "tbody", "tfoot", "tr", "td", "th"]
        // A plain tab is collapsed to a space by the importer; this fixed span keeps it.
        let cellGap = "<span style=\"white-space:pre\">\t</span>"
        var output = ""
        var stack: [(name: String, close: String)] = []
        var skipping: [String] = []
        var cellsInRow = 0
        // Between table tags, spaces and line breaks are the page's indenting, not words.
        var inTableGap = false
        var cursor = html.startIndex
        while cursor < html.endIndex {
            guard html[cursor] == "<" else {
                let end = html[cursor...].firstIndex(of: "<") ?? html.endIndex
                let text = html[cursor..<end]
                if skipping.isEmpty, !(inTableGap && text.allSatisfy(\.isWhitespace)) { output += text }
                cursor = end
                continue
            }
            if html[cursor...].hasPrefix("<!--") {
                cursor = html[cursor...].range(of: "-->")?.upperBound ?? html.endIndex
                continue
            }
            var end = html.index(after: cursor)
            var quote: Character?
            while end < html.endIndex {
                let character = html[end]
                if let active = quote { if character == active { quote = nil } }
                else if character == "\"" || character == "'" { quote = character }
                else if character == ">" { break }
                end = html.index(after: end)
            }
            guard end < html.endIndex else { break }
            let raw = String(html[html.index(after: cursor)..<end])
            cursor = html.index(after: end)
            let closing = raw.hasPrefix("/")
            let source = closing ? String(raw.dropFirst()) : raw
            let name = String(source.prefix { $0.isLetter || $0.isNumber }).lowercased()
            guard !name.isEmpty else { continue }
            if !skipping.isEmpty {
                if closing, skipping.last == name { skipping.removeLast() }
                else if !closing, discarded.contains(name) { skipping.append(name) }
                continue
            }
            if discarded.contains(name) { if !closing { skipping.append(name) }; continue }
            inTableGap = tableParts.contains(name)
            if name == "hr" {
                // A rule ends a line, unless a block already ended it: no empty line in its place.
                if !closing, !endsLine(output) { output += "<br>" }
                continue
            }
            if name == "td" || name == "th" {
                if !closing { if cellsInRow > 0 { output += cellGap }; cellsInRow += 1 }
                continue
            }
            if name == "tr", !closing { cellsInRow = 0 }
            guard allowed.contains(name) || blocks.contains(name) else { continue }
            if closing {
                if let index = stack.lastIndex(where: { $0.name == name }) {
                    for element in stack[index...].reversed() { output += element.close }
                    stack.removeSubrange(index...)
                }
                continue
            }
            let attributes = parseAttributes(String(source.dropFirst(name.count)))
            var open = "<\(name)>"
            var close = "</\(name)>"
            if name == "a" {
                if let href = attributes["href"], let url = URL(string: decodeBasicEntities(href)),
                   let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
                    open = "<a href=\"\(escape(decodeBasicEntities(href)))\">"
                } else { open = "<span>"; close = "</span>" }
            } else if name == "ol", let start = attributes["start"].flatMap(Int.init) {
                open = "<ol start=\"\(start)\">"
            } else if blocks.contains(name) {
                open = "<div>"; close = "</div>"
            }
            let style = attributes["style"]?.lowercased() ?? ""
            let declarations = Dictionary(style.split(separator: ";").compactMap { declaration -> (String, String)? in
                let pair = declaration.split(separator: ":", maxSplits: 1)
                guard pair.count == 2 else { return nil }
                return (pair[0].trimmingCharacters(in: .whitespacesAndNewlines), pair[1].trimmingCharacters(in: .whitespacesAndNewlines))
            }, uniquingKeysWith: { _, last in last })
            var wrappers: [String] = []
            if let weight = declarations["font-weight"], weight == "bold" || weight == "bolder" || (Int(weight) ?? 0) >= 600 { wrappers.append("b") }
            if declarations["font-style"] == "italic" || declarations["font-style"] == "oblique" { wrappers.append("i") }
            let decoration = declarations["text-decoration"] ?? declarations["text-decoration-line"] ?? ""
            if decoration.contains("underline") { wrappers.append("u") }
            if decoration.contains("line-through") { wrappers.append("s") }
            if let background = declarations["background-color"], background != "transparent", !background.contains("url"), !background.contains("var(") {
                wrappers.append("mark")
            }
            if name == "mark" { open = "<span style=\"background-color:#eeeeee\">"; close = "</span>" }
            output += open
            for wrapper in wrappers { output += wrapper == "mark" ? "<span style=\"background-color:#eeeeee\">" : "<\(wrapper)>" }
            let wrapperClose = wrappers.reversed().map { $0 == "mark" ? "</span>" : "</\($0)>" }.joined()
            if name != "br" { stack.append((name, wrapperClose + close)) }
        }
        for element in stack.reversed() { output += element.close }
        return output
    }

    /// True when nothing is written yet, or the last thing written already starts a new line.
    private static func endsLine(_ output: String) -> Bool {
        output.isEmpty || ["<br>", "</p>", "</div>", "</li>", "</ul>", "</ol>", "</blockquote>", "</pre>"].contains { output.hasSuffix($0) }
    }

    private static func parseAttributes(_ source: String) -> [String: String] {
        var result: [String: String] = [:]
        var cursor = source.startIndex
        while cursor < source.endIndex {
            while cursor < source.endIndex, source[cursor].isWhitespace || source[cursor] == "/" { cursor = source.index(after: cursor) }
            let start = cursor
            while cursor < source.endIndex, source[cursor].isLetter || source[cursor].isNumber || "-_:".contains(source[cursor]) { cursor = source.index(after: cursor) }
            guard cursor > start else { if cursor < source.endIndex { cursor = source.index(after: cursor) }; continue }
            let name = source[start..<cursor].lowercased()
            while cursor < source.endIndex, source[cursor].isWhitespace { cursor = source.index(after: cursor) }
            guard cursor < source.endIndex, source[cursor] == "=" else { continue }
            cursor = source.index(after: cursor)
            while cursor < source.endIndex, source[cursor].isWhitespace { cursor = source.index(after: cursor) }
            guard cursor < source.endIndex else { break }
            let quote = source[cursor] == "\"" || source[cursor] == "'" ? source[cursor] : nil
            if quote != nil { cursor = source.index(after: cursor) }
            let valueStart = cursor
            while cursor < source.endIndex, quote != nil ? source[cursor] != quote! : !source[cursor].isWhitespace { cursor = source.index(after: cursor) }
            result[name] = String(source[valueStart..<cursor])
            if quote != nil, cursor < source.endIndex { cursor = source.index(after: cursor) }
        }
        return result
    }

    private static func decodeBasicEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
