import Foundation

/// The menu bar menu, as plain data (owner, Nov 17). The app draws exactly this list and rebuilds it each time
/// the menu opens, so the pause, "Open on hover" and "Open Ztickies with" are always current.
public struct MenuPlan: Equatable, Sendable {
    public enum ID: String, Sendable {
        case unavailable, showStickies, newSticky, dictate, putAwayStickies, pause, settings, developer, quit
        case separator
        case addSamples, showNotesFolder, showHotZone, motionLab, startTutorial
    }

    /// The keys a line shows beside its title. The two shortcuts are the recorded ones, so the app reads them.
    public enum Keys: Equatable, Sendable {
        case openShortcut
        case newStickyShortcut
        case dictateShortcut
        case command(String)
    }

    public struct Entry: Equatable, Sendable {
        public var id: ID
        public var title: String
        public var subtitle: String?
        public var keys: Keys?
        public var isEnabled: Bool
        public var isChecked: Bool
        public var children: [Entry]
        public var isSeparator: Bool { id == .separator }

        init(_ id: ID, _ title: String, subtitle: String? = nil, keys: Keys? = nil, enabled: Bool = true,
             checked: Bool = false, children: [Entry] = []) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.keys = keys
            self.isEnabled = enabled
            self.isChecked = checked
            self.children = children
        }

        static let separator = Entry(.separator, "")
    }

    public let entries: [Entry]

    /// `dictation` is how dictation starts, or nil when it is off. `dictating` is true while a session runs.
    /// `developer` is true only in a Debug build. `hotZoneShown` ticks the Developer tool that tints the hot zone.
    /// `stickiesOut` is true while a dictated sticky is out over the other apps (fresh, staying or carried).
    public init(storeAvailable: Bool, openWith: OpenWith, hoverEnabled: Bool, hoverPaused: Bool,
                dictation: DictateWith?, dictating: Bool, developer: Bool, hotZoneShown: Bool = false,
                stickiesOut: Bool = false) {
        var entries: [Entry] = []
        if !storeAvailable { entries.append(Entry(.unavailable, "Stickies Unavailable", enabled: false)) }
        // A double-tap of Control cannot be written as a menu key equivalent, so that choice is named in a small
        // line instead. The two never show together: only the chosen way opens Ztickies.
        let doubleTap = openWith.opens(by: .doubleTap)
        entries.append(Entry(.showStickies, "Show Stickies", subtitle: doubleTap ? "or double-tap Control" : nil,
                             keys: doubleTap ? nil : .openShortcut))
        entries.append(Entry(.newSticky, "New Sticky", keys: .newStickyShortcut, enabled: storeAvailable))
        // A tap followed by a hold cannot be written as a key equivalent either, so it gets a small line like the
        // double-tap. A running session is stopped from here, so that line always works. Off: left out.
        if dictating {
            entries.append(Entry(.dictate, "Stop and Save Sticky"))
        } else if let dictation {
            entries.append(Entry(.dictate, "Dictate New Sticky",
                                 subtitle: dictation.modifier?.instruction,
                                 keys: dictation == .keys ? .dictateShortcut : nil, enabled: storeAvailable))
        }
        // Puts every out sticky away at once, so a few kept stickies never become clutter (design 4.3). Shown only
        // while one is out; it moves no note, so it works even when the notes folder cannot be read.
        if stickiesOut { entries.append(Entry(.putAwayStickies, "Put Away Stickies")) }
        entries.append(.separator)
        // With "Open on hover" off there is nothing to pause, so the line is left out rather than greyed.
        // The label says what a click does; no tick (owner, Nov 17).
        if hoverEnabled {
            entries.append(Entry(.pause, hoverPaused ? "Resume Opening at Top of Screen" : "Pause Opening at Top of Screen"))
            entries.append(.separator)
        }
        entries.append(Entry(.showNotesFolder, "Show Notes in Finder", enabled: storeAvailable))
        entries.append(Entry(.settings, "Settings…", keys: .command(",")))
        if developer {
            entries.append(Entry(.developer, "Developer", children: [
                Entry(.addSamples, "Add 12 Sample Stickies", enabled: storeAvailable),
                Entry(.showHotZone, "Show Hot Zone", checked: hotZoneShown),
                Entry(.motionLab, "Motion Lab"),
                Entry(.startTutorial, "Start Tutorial as on First Launch"),
            ]))
        }
        entries.append(Entry(.quit, "Quit Ztickies", keys: .command("q")))
        self.entries = entries
    }
}
