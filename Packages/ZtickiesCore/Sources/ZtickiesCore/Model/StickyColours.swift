import Foundation

/// The "Sticky colours" setting (owner, Nov 17): which colour a sticky shows. Display only: the saved colour
/// is never changed by it, and it shows again when the setting returns to `own`.
public enum StickyColours {
    public enum Mode: String, CaseIterable, Sendable {
        /// Each note's own colour.
        case own
        /// One colour for every sticky.
        case one
        /// A colour taken from the note's id: the same on every launch and every Mac.
        case random
    }

    public static func shown(saved: NoteColor, id: String, mode: Mode, one: NoteColor) -> NoteColor {
        switch mode {
        case .own: saved
        case .one: one
        case .random: NoteColor.allCases[Int(fnv1a(id) % UInt64(NoteColor.allCases.count))]
        }
    }

    /// FNV-1a, 64-bit, over the UTF-8 bytes. Swift's `Hasher` is seeded anew on every launch, so it cannot be used.
    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}
