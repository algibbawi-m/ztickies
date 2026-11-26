import AVFAudio
import ZtickiesCore

/// Each value carries the complete update from one recognition pass.
enum Transcript: Sendable {
    case segment(String, final: Bool)
    case live(confirmed: String?, provisional: String)
    /// The built-in engine's final pass over the whole session replaces the preview.
    case whole(String)
}

enum SpeechEngineError: Error {
    /// The engine named no audio format it can take.
    case noAudioFormat
    /// `start()` came before `prepare()`.
    case notPrepared
}

/// One speech engine, used for one dictation session and then dropped.
///
/// Why a protocol, when AGENTS.md prefers a struct and a function: there are two engines (Parakeet, which runs
/// each Parakeet build, and Apple's), and the controller must not care which one it talks to (docs/DECISIONS.md, v2 dictation).
/// Adding one is a file, a case in `SpeechEngineKind`, and its line in `SpeechEngines.make`, which the
/// compiler asks for.
///
/// There is no model fetch here, ever: Parakeet ships inside the app, and Apple's model is the Mac's own.
@MainActor
protocol SpeechEngine: AnyObject {
    var kind: SpeechEngineKind { get }
    /// Whether the engine can take a new dictation. Never fetches a model.
    func readiness() async -> DictationFlow.Model
    /// Prepares the engine and says which audio format `feed` takes.
    func prepare() async throws -> AVAudioFormat
    /// Starts listening to what `feed` gives. The stream ends when the engine is done, after `finish()`,
    /// `cancel()`, or on its own when it fails.
    func start() throws -> AsyncStream<Transcript>
    /// Audio in the format `prepare()` named.
    func feed(_ buffer: AVAudioPCMBuffer)
    /// How long the session waits for the last words after the microphone closes, from the audio heard so
    /// far; nil waits the confirm wait (`Motion.dictationConfirmWait`).
    var lastWordsWait: TimeInterval? { get }
    /// No more audio: returns once the last words are out.
    func finish() async
    /// Stops at once; words still on the way are dropped.
    func cancel()
}

enum SpeechEngines {
    static func make(_ kind: SpeechEngineKind) -> any SpeechEngine {
        switch kind {
        case .parakeetV2, .parakeetUltra: ParakeetEngine(kind: kind)
        case .apple: AppleSpeechEngine()
        }
    }
}
