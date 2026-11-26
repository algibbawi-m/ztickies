import Foundation

/// Every card's resting tilt (OWNER-DECISIONS.md, Nov 11): fixed per card, within ±2.5°, never under 0.4°.
/// M3 seeds it from fake card numbers; M4 seeds it from the note's id at creation.
public enum PaperTilt {
    public static let minimumDegrees = 0.4
    public static let maximumDegrees = 2.5
    /// A drop may leave a card this far from its slot's centre, as a fraction of its side
    /// (SPATIAL.md 3: 8 pt at a 232 pt card).
    public static let maximumOffset = 0.035

    public static func degrees(seed: UInt64) -> Double {
        let mixed = splitMix(seed)
        let fraction = Double(mixed >> 11) / Double(1 << 53)
        return degrees(fraction: fraction, negative: mixed & 1 == 1)
    }

    /// Maps 0…1 onto 0.4…2.5 degrees; values outside 0…1 are clamped.
    public static func degrees(fraction: Double, negative: Bool) -> Double {
        let clamped = min(1, max(0, fraction))
        let magnitude = minimumDegrees + clamped * (maximumDegrees - minimumDegrees)
        return negative ? -magnitude : magnitude
    }

    // A fixed public mixing function, so a tilt never changes between app versions.
    private static func splitMix(_ seed: UInt64) -> UInt64 {
        var z = seed &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
