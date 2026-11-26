import Foundation

/// A voice model's manifest (`App/Resources/<name>.manifest`, for example the built-in
/// `parakeet-tdt-0.6b-v2.manifest`): one line per file, `sha256 size path`, and `#` comment lines. The app
/// compares the files it finds with it by size, which is fast enough to do before each dictation; the full
/// SHA-256 check is the fetch script's, the release script's and the dictation check's.
///
/// The `# Source:` and `# Revision:` lines say where the files come from (`source`). A path must stay inside
/// the model's folder, and a `# Files: <count>,` line must match the entries, as `scripts/fetch-model.sh`
/// demands too.
public struct ModelManifest: Equatable, Sendable {
    /// Where the files come from: a Hugging Face repository (`owner/name`), a folder inside it ("" for its
    /// top), and the pinned revision (a 40-letter commit id).
    public struct Source: Equatable, Sendable {
        public let repo: String
        public let folder: String
        public let revision: String

        public init(repo: String, folder: String, revision: String) {
            self.repo = repo
            self.folder = folder
            self.revision = revision
        }
    }

    public struct Entry: Equatable, Sendable {
        public let sha256: String
        public let size: Int64
        public let path: String

        public init(sha256: String, size: Int64, path: String) {
            self.sha256 = sha256
            self.size = size
            self.path = path
        }
    }

    public enum Problem: Equatable, Sendable {
        case missing(String)
        case wrongSize(String, expected: Int64, found: Int64)
    }

    public struct ParseError: Error, Equatable {
        public let line: String
    }

    public let entries: [Entry]
    /// Nil when the manifest names no Hugging Face source, or no valid revision.
    public let source: Source?

    public var totalSize: Int64 { entries.reduce(0) { $0 + $1.size } }

    /// Blank and `#` lines are skipped, apart from `# Source:`, `# Revision:` and `# Files:`; any other line
    /// must be a sum, a whole-number size and a path inside the model's folder (relative, no `..` part).
    public init(parsing text: String) throws {
        var entries: [Entry] = []
        var sourceLine: String?
        var revision: String?
        var count: (line: String, value: Int)?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                if let value = Self.value(line, "# Source: "), sourceLine == nil { sourceLine = value }
                if let value = Self.value(line, "# Revision: "), revision == nil { revision = value }
                if let value = Self.value(line, "# Files: "), count == nil {
                    guard let number = Int(value.prefix { $0 != "," }) else { throw ParseError(line: line) }
                    count = (line, number)
                }
                continue
            }
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let size = Int64(fields[1]) else { throw ParseError(line: line) }
            let path = String(fields[2])
            guard !path.hasPrefix("/"), !path.split(separator: "/", omittingEmptySubsequences: false).contains("..") else {
                throw ParseError(line: line)
            }
            entries.append(Entry(sha256: String(fields[0]), size: size, path: path))
        }
        if let count, count.value != entries.count { throw ParseError(line: count.line) }
        self.entries = entries
        source = Self.source(sourceLine, revision: revision)
    }

    private static func value(_ line: String, _ prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    }

    /// `https://huggingface.co/<owner>/<name>[/<folder>]` and a 40-letter lower-case revision, or nil.
    private static func source(_ line: String?, revision: String?) -> Source? {
        let host = "https://huggingface.co/"
        guard let line, line.hasPrefix(host), let revision, revision.count == 40,
              revision.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else { return nil }
        let parts = line.dropFirst(host.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let plain = { (part: String) in
            !part.isEmpty && part != "." && part != ".."
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        }
        guard parts.count == 2 || parts.count == 3, parts.allSatisfy(plain) else { return nil }
        return Source(repo: parts[0] + "/" + parts[1], folder: parts.count == 3 ? parts[2] : "", revision: revision)
    }

    /// What is wrong with a folder, given the size of each file found in it (by path from the folder).
    /// Files the manifest does not name are ignored.
    public func problems(found: [String: Int64]) -> [Problem] {
        entries.compactMap { entry in
            guard let size = found[entry.path] else { return .missing(entry.path) }
            return size == entry.size ? nil : .wrongSize(entry.path, expected: entry.size, found: size)
        }
    }
}
