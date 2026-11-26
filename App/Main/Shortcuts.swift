import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let openZtickies = Self("openZickies", initial: .init(.z, modifiers: [.control, .option]))
    static let newSticky = Self("newSticky", initial: .init(.n, modifiers: [.control, .option]))
    static let pasteSticky = Self("pasteSticky", initial: .init(.v, modifiers: [.control, .option]))
    /// Held to dictate with "Key shortcut". The default Control gesture does not need recorded keys.
    static let dictate = Self("dictate")
}

/// The keys recorded for dictating, asked for the same way as `OpenKeys`, so a check can stand in a pretend
/// answer and never reads or clears the owner's own keys.
enum DictateKeys {
    static var recorded: String? {
        #if DEBUG
        if Preferences.isolated { return pretend }
        #endif
        return KeyboardShortcuts.getShortcut(for: .dictate)?.description
    }

    static var areRecorded: Bool { recorded != nil }

    /// Whether Ztickies asked the Mac to listen for the keys: only with "Dictate with: Key shortcut".
    private(set) static var listening = false

    static func listen(_ on: Bool) {
        listening = on
        if on { KeyboardShortcuts.enable(.dictate) } else { KeyboardShortcuts.disable(.dictate) }
    }

    #if DEBUG
    /// What a check sees as the recorded keys. Nil: none are recorded, as on a new Mac.
    static var pretend: String?
    #endif
}

/// The keys recorded for opening Ztickies. Settings, the tutorial and the launch all ask here, so a check
/// can stand in a pretend answer: a check must neither read nor clear the owner's own shortcut.
enum OpenKeys {
    /// The recorded keys as the Mac writes them, or nil when none are recorded.
    static var recorded: String? {
        #if DEBUG
        if Preferences.isolated { return pretend }
        #endif
        return KeyboardShortcuts.getShortcut(for: .openZtickies)?.description
    }

    static var areRecorded: Bool { recorded != nil }

    /// Control-Option-Z again, for a field that would otherwise start empty.
    static func restoreDefault() {
        #if DEBUG
        if Preferences.isolated {
            pretend = pretendDefault
            return
        }
        #endif
        KeyboardShortcuts.reset(.openZtickies)
    }

    /// Whether Ztickies asked the Mac to listen for the keys. Only the chosen way is listened for.
    private(set) static var listening = false

    static func listen(_ on: Bool) {
        listening = on
        if on { KeyboardShortcuts.enable(.openZtickies) } else { KeyboardShortcuts.disable(.openZtickies) }
    }

    #if DEBUG
    static let pretendDefault = "⌃⌥Z"
    /// What a check or a film sees as the recorded keys. Nil: none are recorded.
    static var pretend: String? = pretendDefault
    #endif
}

enum NewStickyKeys {
    static var recorded: String? {
        #if DEBUG
        if Preferences.isolated { return pretend }
        #endif
        return KeyboardShortcuts.getShortcut(for: .newSticky)?.description
    }

    #if DEBUG
    static var pretend: String? = "⌃⌥N"
    #endif
}
