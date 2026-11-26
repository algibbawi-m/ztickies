import Foundation

/// Lexicographic fractional keys: inserting a note never renumbers its neighbours.
public enum FractionalRank {
    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)

    public static func isValid(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        return !bytes.isEmpty && bytes.last != digits[0] && bytes.allSatisfy { digits.contains($0) }
    }

    public static func between(_ lower: String?, _ upper: String?) throws -> String {
        guard lower.map(isValid) ?? true, upper.map(isValid) ?? true,
              lower == nil || upper == nil || lower! < upper! else { throw NoteStoreError.invalidRank }
        let a = lower.map { Array($0.utf8) } ?? []
        let b = upper.map { Array($0.utf8) }
        var result: [UInt8] = []
        var index = 0
        var upperBound = b
        // Iteration avoids a stack limit after many insertions into the same narrow gap.
        while true {
            let low = index < a.count ? digits.firstIndex(of: a[index])! : 0
            let high = upperBound.flatMap { index < $0.count ? digits.firstIndex(of: $0[index]) : nil } ?? digits.count
            if high - low > 1 {
                // In a gap between two stickies, take the middle. At an open end, step by one: the front
                // is where every new sticky goes, and halving the room there each time would add a
                // character to the key every five stickies. A step of one adds one every sixty or so.
                let pick = lower == nil ? high - 1 : upper == nil ? low + 1 : (low + high) / 2
                result.append(digits[pick])
                return String(decoding: result, as: UTF8.self)
            }
            result.append(digits[low])
            if low != high { upperBound = nil }
            index += 1
        }
    }
}
