/// The way dictation starts from the keyboard.
public enum DictateWith: String, CaseIterable, Sendable {
    /// The original stored value for the default gesture.
    case hold
    /// Hold the recorded key shortcut. It has no default keys.
    case keys

    public enum Modifier: String, Sendable {
        case control = "Control"
        case option = "Option"

        public var label: String { "Tap, then hold \(rawValue)" }
        public var instruction: String { "Press \(rawValue) once, let go, then press and hold it while you talk" }
    }

    public var modifier: Modifier? {
        switch self {
        case .hold: .control
        case .keys: nil
        }
    }

    /// An empty shortcut falls back to the default so dictation still works from the keyboard.
    public func settled(recorded: Bool) -> DictateWith { self == .keys && !recorded ? .hold : self }
}
