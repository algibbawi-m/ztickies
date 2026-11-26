import Foundation

/// Numbers retain their original JSON token, so future fields never depend on a numeric range.
public indirect enum JSONValue: Equatable, Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    public static func parse(_ data: Data) throws -> JSONValue {
        var parser = JSONParser(bytes: Array(data))
        return try parser.parse()
    }

    public func encodedData() throws -> Data {
        var bytes: [UInt8] = []
        try append(to: &bytes, depth: 0)
        return Data(bytes)
    }

    private func append(to bytes: inout [UInt8], depth: Int) throws {
        guard depth < JSONParser.maximumDepth else { throw NoteStoreError.unsupportedDetails }
        switch self {
        case .object(let object):
            bytes.append(0x7b)
            for (index, key) in object.keys.sorted().enumerated() {
                if index > 0 { bytes.append(0x2c) }
                bytes.append(contentsOf: try JSONEncoder().encode(key))
                bytes.append(0x3a)
                try object[key]!.append(to: &bytes, depth: depth + 1)
            }
            bytes.append(0x7d)
        case .array(let array):
            bytes.append(0x5b)
            for (index, value) in array.enumerated() {
                if index > 0 { bytes.append(0x2c) }
                try value.append(to: &bytes, depth: depth + 1)
            }
            bytes.append(0x5d)
        case .string(let string): bytes.append(contentsOf: try JSONEncoder().encode(string))
        case .number(let token):
            // Public callers can construct values: validate the token before writing raw bytes.
            guard case .number = try Self.parse(Data(token.utf8)) else { throw NoteStoreError.invalidDetails }
            bytes.append(contentsOf: token.utf8)
        case .bool(let value): bytes.append(contentsOf: (value ? "true" : "false").utf8)
        case .null: bytes.append(contentsOf: "null".utf8)
        }
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var double: Double? { if case .number(let value) = self { Double(value) } else { nil } }
    var boolean: Bool? { if case .bool(let value) = self { value } else { nil } }

    /// Recognizes the value one exactly, including 1.0 and 10e-1, without rounding a later version to one.
    var isExactlyOne: Bool {
        guard case .number(let token) = self, !token.hasPrefix("-") else { return false }
        let parts = token.lowercased().split(separator: "e", omittingEmptySubsequences: false)
        guard let exponent = parts.count == 2 ? Int(parts[1]) : 0 else { return false }
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let fractionalCount = mantissa.count == 2 ? mantissa[1].count : 0
        let digits = Array(parts[0].filter { $0 != "." })
        guard let first = digits.firstIndex(where: { $0 != "0" }),
              let last = digits.lastIndex(where: { $0 != "0" }),
              first == last, digits[first] == "1" else { return false }
        let trailingZeros = digits.count - last - 1
        return exponent == fractionalCount - trailingZeros
    }
}
