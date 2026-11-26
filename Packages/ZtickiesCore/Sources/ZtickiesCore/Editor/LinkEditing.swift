import Foundation

/// What the link sheet works on, decided from the selection before the sheet opens.
public struct LinkPlan: Equatable, Sendable {
    /// What Apply changes. Empty: Apply inserts the address at the caret as new linked text.
    public var applyRange: NSRange
    /// The address already there, shown in the sheet so it can be changed.
    public var existing: String?
    /// What Remove Link clears. Nil when the caret or selection is in no link, so no Remove button shows.
    public var removeRange: NSRange?

    public init(applyRange: NSRange, existing: String?, removeRange: NSRange?) {
        self.applyRange = applyRange
        self.existing = existing
        self.removeRange = removeRange
    }
}

/// The link sheet's decisions: which text a link change touches, and which typed addresses become links.
public enum LinkEditing {
    /// The only kinds of link a sticky makes, the same as pasted web text may keep.
    public static let allowedSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    public static func plan(selection: NSRange, in text: NSAttributedString) -> LinkPlan {
        let whole = NSRange(location: 0, length: text.length)
        guard selection.length == 0 else {
            // A selection is changed as selected; removing takes every link it touches whole,
            // so no half of a link is left behind.
            var existing: String?
            var remove: NSRange?
            text.enumerateAttribute(.link, in: NSIntersectionRange(selection, whole)) { value, range, _ in
                guard let value, let run = linkRun(at: range.location, in: text) else { return }
                if existing == nil { existing = address(of: value) }
                remove = NSUnionRange(remove ?? selection, run)
            }
            return LinkPlan(applyRange: selection, existing: existing, removeRange: remove)
        }
        // A caret counts as in a link when the character after it or, at a link's end, before it is linked.
        for location in [selection.location, selection.location - 1] where location >= 0 && location < text.length {
            if let run = linkRun(at: location, in: text) {
                let value = text.attribute(.link, at: location, effectiveRange: nil)
                return LinkPlan(applyRange: run, existing: value.flatMap(address(of:)), removeRange: run)
            }
        }
        return LinkPlan(applyRange: selection, existing: nil, removeRange: nil)
    }

    /// The link a typed address makes, or nil when it is not an allowed link.
    /// An address with no scheme that looks like a web host, such as "example.com", gets https;
    /// one that looks like an email address gets mailto.
    public static func address(from typed: String) -> URL? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        let schemed = hasScheme(typed)
        // "a@example.com" typed alone is an email address, not a web host: it becomes a mailto link.
        let candidate: String
        if schemed {
            candidate = typed
        } else if typed.contains("@") {
            let parts = typed.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, looksLikeHost(String(parts[1])) else { return nil }
            candidate = "mailto:" + typed
        } else {
            candidate = "https://" + typed
        }
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              allowedSchemes.contains(scheme) else { return nil }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, looksLikeHost(host) else { return nil }
        } else {
            // "mailto:" or "tel:" alone has nowhere to go.
            guard candidate.count > scheme.count + 1 else { return nil }
        }
        return url
    }

    private static func linkRun(at location: Int, in text: NSAttributedString) -> NSRange? {
        var run = NSRange()
        let value = text.attribute(.link, at: location, longestEffectiveRange: &run, in: NSRange(location: 0, length: text.length))
        return value == nil ? nil : run
    }

    private static func address(of value: Any) -> String? {
        (value as? URL)?.absoluteString ?? value as? String
    }

    /// Whether the text starts with its own scheme. "example.com:8080" and "localhost:3000" are a host
    /// and a port, not a scheme; any other "word:" is a scheme, allowed or not.
    private static func hasScheme(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":") else { return false }
        let prefix = text[..<colon]
        guard let first = prefix.first, first.isASCII, first.isLetter,
              prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else { return false }
        if allowedSchemes.contains(prefix.lowercased()) { return true }
        let rest = text[text.index(after: colon)...]
        let port = rest.prefix { $0.isASCII && $0.isNumber }
        let isPort = !port.isEmpty && (port.count == rest.count || rest.dropFirst(port.count).first == "/")
        return !prefix.contains(".") && !isPort
    }

    /// A name like "example.com" or "localhost": labels of letters, digits and hyphens, at least one dot.
    private static func looksLikeHost(_ host: String) -> Bool {
        if host.lowercased() == "localhost" { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }
}
