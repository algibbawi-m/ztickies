import Foundation

/// The voice models Ztickies knows, in the order a list shows them (model-picker plan, section 2): the
/// built-in model, Parakeet Ultra to download, and Apple's engine. A later model is one manifest in
/// `App/Resources/` and one line here.
public enum VoiceModels {
    /// Where a model's files live.
    public enum Place: Equatable, Sendable {
        /// Inside the app, copied there at build time.
        case bundled
        /// Fetched after a click, from the source its manifest names.
        case download
        /// The Mac's own (Apple's engine).
        case system
    }

    public struct Entry: Equatable, Sendable {
        public let kind: SpeechEngineKind
        public let place: Place
        /// The manifest's name in `App/Resources/` (without `.manifest`); nil for Apple's engine.
        public let manifest: String?
    }

    public static let catalog: [Entry] = [
        Entry(kind: .parakeetV2, place: .bundled, manifest: "parakeet-tdt-0.6b-v2"),
        Entry(kind: .parakeetUltra, place: .download, manifest: "parakeet-ultra"),
        Entry(kind: .apple, place: .system, manifest: nil),
    ]

    public static func entry(_ kind: SpeechEngineKind) -> Entry? { catalog.first { $0.kind == kind } }
}
