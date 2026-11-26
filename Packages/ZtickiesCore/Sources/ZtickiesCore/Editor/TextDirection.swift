import Foundation

/// Which way a line reads. A line reads right to left when its first letter is from a right-to-left script,
/// the same rule the editor's natural writing direction follows, so a card and its editor agree.
public enum TextDirection {
    public static func isRightToLeft(_ line: String) -> Bool {
        for scalar in line.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
                return true
            default:
                if scalar.properties.isAlphabetic { return false }
            }
        }
        return false
    }
}
