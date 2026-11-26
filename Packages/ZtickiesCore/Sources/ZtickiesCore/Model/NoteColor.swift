import Foundation

/// Stable names belong on disk; the app theme owns their rendering.
public enum NoteColor: String, Codable, CaseIterable, Sendable {
    case butter, peach, rose, lilac, sky, mint, stone
}
