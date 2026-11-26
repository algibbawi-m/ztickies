/// The resident model decision, independent of AppKit and Core ML.
public enum VoiceModelResidency {
    public enum Action: Equatable, Sendable { case wait, load, unload, verify }

    public static func action(selected: Bool, resident: Bool, busy: Bool, mayLoad: Bool,
                              needsVerification: Bool = false) -> Action {
        guard !busy else { return .wait }
        guard selected else { return resident ? .unload : .wait }
        if resident { return needsVerification ? .verify : .wait }
        return mayLoad ? .load : .wait
    }
}
