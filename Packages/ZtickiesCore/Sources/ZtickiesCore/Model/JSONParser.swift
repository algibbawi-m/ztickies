import Foundation

/// Small JSON grammar reader. Only string tokens use Foundation's decoder; number tokens never do.
struct JSONParser {
    static let maximumDepth = 128
    let bytes: [UInt8]
    private var index = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func parse() throws -> JSONValue {
        let value = try value(depth: 0)
        whitespace()
        guard index == bytes.count else { throw NoteStoreError.invalidDetails }
        return value
    }

    private mutating func value(depth: Int) throws -> JSONValue {
        guard depth < Self.maximumDepth else { throw NoteStoreError.unsupportedDetails }
        whitespace()
        guard index < bytes.count else { throw NoteStoreError.invalidDetails }
        switch bytes[index] {
        case 0x7b: return try object(depth: depth)
        case 0x5b: return try array(depth: depth)
        case 0x22: return .string(try string())
        case 0x74: try literal("true"); return .bool(true)
        case 0x66: try literal("false"); return .bool(false)
        case 0x6e: try literal("null"); return .null
        case 0x2d, 0x30...0x39: return .number(try number())
        default: throw NoteStoreError.invalidDetails
        }
    }

    private mutating func object(depth: Int) throws -> JSONValue {
        index += 1
        whitespace()
        var object: [String: JSONValue] = [:]
        if consume(0x7d) { return .object(object) }
        while true {
            whitespace()
            guard index < bytes.count, bytes[index] == 0x22 else { throw NoteStoreError.invalidDetails }
            let key = try string()
            whitespace()
            guard consume(0x3a) else { throw NoteStoreError.invalidDetails }
            // Duplicate keys have ambiguous meaning. Keep such a file unchanged rather than choosing one.
            guard object[key] == nil else { throw NoteStoreError.unsupportedDetails }
            object[key] = try value(depth: depth + 1)
            whitespace()
            if consume(0x7d) { return .object(object) }
            guard consume(0x2c) else { throw NoteStoreError.invalidDetails }
        }
    }

    private mutating func array(depth: Int) throws -> JSONValue {
        index += 1
        whitespace()
        var array: [JSONValue] = []
        if consume(0x5d) { return .array(array) }
        while true {
            array.append(try value(depth: depth + 1))
            whitespace()
            if consume(0x5d) { return .array(array) }
            guard consume(0x2c) else { throw NoteStoreError.invalidDetails }
        }
    }

    private mutating func string() throws -> String {
        let start = index
        index += 1
        var escaped = false
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x22 {
                index += 1
                // Without a backslash the token is its own text: only the UTF-8 needs proving. Starting
                // Foundation's decoder for each of the fifteen or so strings in a details file made a
                // launch with 500 stickies spend most of its time here (M15).
                if !escaped {
                    guard let plain = String(validating: bytes[(start + 1)..<(index - 1)], as: UTF8.self) else {
                        throw NoteStoreError.invalidDetails
                    }
                    return plain
                }
                do { return try JSONDecoder().decode(String.self, from: Data(bytes[start..<index])) }
                catch { throw NoteStoreError.invalidDetails }
            }
            guard byte >= 0x20 else { throw NoteStoreError.invalidDetails }
            if byte == 0x5c {
                guard index + 1 < bytes.count else { throw NoteStoreError.invalidDetails }
                escaped = true
                index += 2
            } else { index += 1 }
        }
        throw NoteStoreError.invalidDetails
    }

    private mutating func number() throws -> String {
        let start = index
        _ = consume(0x2d)
        if !consume(0x30) {
            guard index < bytes.count, (0x31...0x39).contains(bytes[index]) else { throw NoteStoreError.invalidDetails }
            digits()
        }
        if consume(0x2e) {
            let decimalStart = index
            digits()
            guard index > decimalStart else { throw NoteStoreError.invalidDetails }
        }
        if consume(0x65) || consume(0x45) {
            if !consume(0x2b) { _ = consume(0x2d) }
            let exponentStart = index
            digits()
            guard index > exponentStart else { throw NoteStoreError.invalidDetails }
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func digits() {
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
    }

    private mutating func whitespace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0a, 0x0d: index += 1
            default: return
            }
        }
    }

    private mutating func consume(_ byte: UInt8) -> Bool {
        guard index < bytes.count, bytes[index] == byte else { return false }
        index += 1
        return true
    }

    private mutating func literal(_ literal: String) throws {
        let token = Array(literal.utf8)
        guard bytes.count - index >= token.count,
              Array(bytes[index..<(index + token.count)]) == token else { throw NoteStoreError.invalidDetails }
        index += token.count
    }
}
