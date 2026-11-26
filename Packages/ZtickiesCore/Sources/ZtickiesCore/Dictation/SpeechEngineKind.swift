import Foundation

/// The speech engines Ztickies can dictate with: Parakeet, the voice model built into the app (the default,
/// owner, Nov 17, v2), Parakeet Ultra, a second build of the same family that is not built in (model-picker
/// plan; for now only a Debug check reaches it), and Apple's on-device engine, the other choice in Settings.
/// The raw value is what `Preferences.speechEngine` stores.
public enum SpeechEngineKind: String, CaseIterable, Sendable {
    case parakeetV2
    case parakeetUltra
    case apple
}
