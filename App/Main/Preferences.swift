import AppKit
import ZtickiesCore

/// The Theme setting (DESIGN.md 10).
enum AppTheme: String, CaseIterable {
    case system, light, dark

    /// nil follows the Mac.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Choices that belong to this Mac, not to the notes folder (PLAN.md 5.6).
/// How large a sticky's writing is (DESIGN.md 8.3): the editor's size; a card shows 2 pt smaller.
enum TextSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var points: CGFloat { self == .small ? 13 : self == .large ? 17 : 15 }
    var title: String { self == .small ? "Small" : self == .large ? "Large" : "Medium" }
}

enum Preferences {
    /// Called after a setting changes, so the running app follows at once.
    static var onChange: (() -> Void)?
    /// A reminder's device-local identifier is needed only while its Undo is visible.
    static var reminderUndo: ReminderUndoRecord?

    #if DEBUG
    /// True while a Debug check or film runs: every choice then lives in memory only, at its first value,
    /// so a check neither reads nor changes what the owner chose.
    static var isolated = false
    private static var memory: [String: any Sendable] = [:]
    /// Every key of the in-memory store and its value as text, so a check can compare all of them.
    static var checkMemory: [String: String] { memory.mapValues { "\($0)" } }
    #endif

    private static func read(_ key: String) -> Any? {
        #if DEBUG
        if isolated { return memory[key] }
        #endif
        return UserDefaults.standard.object(forKey: key)
    }

    private static func write(_ key: String, _ value: some Sendable, announce: Bool = true) {
        #if DEBUG
        if isolated { memory[key] = value } else { UserDefaults.standard.set(value, forKey: key) }
        #else
        UserDefaults.standard.set(value, forKey: key)
        #endif
        if announce { onChange?() }
    }

    private static func flag(_ key: String, _ fallback: Bool) -> Bool { read(key) as? Bool ?? fallback }

    private static func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        guard let raw = read(key) as? String, let value = T(rawValue: raw) else { return fallback }
        return value
    }

    // MARK: Kept by the app itself

    private static let keptStickyPlacementsKey = "keptStickyPlacements"

    /// Live board coordinates belong to this Mac and never rewrite a sticky's files.
    static var boardPositions: [UUID: [UUID: BoardPosition]] {
        get {
            guard let data = read("boardPositions") as? Data else { return [:] }
            return (try? PropertyListDecoder().decode([UUID: [UUID: BoardPosition]].self, from: data)) ?? [:]
        }
        set {
            if let data = try? PropertyListEncoder().encode(newValue) { write("boardPositions", data, announce: false) }
        }
    }

    static var keptStickyPlacements: [KeptStickyPlacement] {
        get {
            guard let data = read(keptStickyPlacementsKey) as? Data else { return [] }
            return (try? JSONDecoder().decode([KeptStickyPlacement].self, from: data)) ?? []
        }
        set {
            if newValue.isEmpty {
                #if DEBUG
                if isolated {
                    memory.removeValue(forKey: keptStickyPlacementsKey)
                    return
                }
                #endif
                UserDefaults.standard.removeObject(forKey: keptStickyPlacementsKey)
            } else if let data = try? JSONEncoder().encode(newValue) {
                write(keptStickyPlacementsKey, data, announce: false)
            }
        }
    }

    /// How many times the peek has opened on this Mac: the "Click to spread" hint shows for the first three.
    static var peekOpens: Int {
        get { read("peekOpens") as? Int ?? 0 }
        set { write("peekOpens", newValue, announce: false) }
    }

    /// How many fresh dictated stickies have shown the first-run hint: it shows for the first
    /// `Theme.outHintTimes` (docs/plans/2026-11-17-dictated-sticky-stays.md, 4.10).
    static var dictationHints: Int {
        get { read("dictationHints") as? Int ?? 0 }
        set { write("dictationHints", newValue, announce: false) }
    }

    /// When the notes folder whose owner saw the tutorial was made. A new, empty notes folder has another
    /// date, so the tutorial starts again there. Zero: never seen.
    static var tutorialSeenFor: Double {
        get { read("tutorialSeenFor") as? Double ?? 0 }
        set { write("tutorialSeenFor", newValue, announce: false) }
    }

    /// The colour last given to a sticky (DESIGN.md 8.2). Butter until one is chosen.
    static var lastColor: NoteColor {
        get { choice("lastNoteColor", .butter) }
        set { write("lastNoteColor", newValue.rawValue, announce: false) }
    }

    /// My order, or one of the four date views. A view belongs to this Mac; My order itself is in the notes.
    static var arrangement: NoteArrangement {
        get { choice("arrangement", .myOrder) }
        set { write("arrangement", newValue.rawValue, announce: false) }
    }

    static func arrangement(on board: UUID?) -> NoteArrangement {
        if board == NoteBoard.mainID { return arrangement }
        return choice("arrangement.\(board?.uuidString ?? "all")", .myOrder)
    }

    static func setArrangement(_ value: NoteArrangement, on board: UUID?) {
        if board == NoteBoard.mainID {
            arrangement = value
        } else {
            write("arrangement.\(board?.uuidString ?? "all")", value.rawValue, announce: false)
        }
    }

    /// The stickies as this Mac shows them: My order, or the chosen date view. Pinned ones are first in both.
    static func arranged(_ drafts: NoteDrafts) -> [Note] {
        arrangement.arranged(drafts.orderedNotes, textEdited: drafts.textEdited)
    }

    // MARK: General (DESIGN.md 10)

    /// "Open on hover". Off: only the shortcuts open Ztickies, and no bead is drawn (DESIGN.md 4).
    static var hoverEnabled: Bool {
        get { flag("hoverEnabled", true) }
        set { write("hoverEnabled", newValue) }
    }

    /// "Pause hover" in the menu: until it is switched back, or Ztickies starts again. Never saved.
    static var hoverPaused = false {
        didSet { if hoverPaused != oldValue { onChange?() } }
    }

    /// Whether resting at the top of a screen opens the peek now.
    static var hoverActive: Bool { hoverEnabled && !hoverPaused }

    /// How long the pointer rests at the top before the drop: 0 to 1 s in steps of 0.05.
    static var hoverDelay: TimeInterval {
        get { HoverDelay.snapped(read("hoverDelay") as? Double ?? HoverDelay.standard) }
        set { write("hoverDelay", HoverDelay.snapped(newValue)) }
    }

    static var beadOnPlainScreens: Bool {
        get { flag("beadOnPlainScreens", true) }
        set { write("beadOnPlainScreens", newValue) }
    }

    static var beadUnderNotch: Bool {
        get { flag("beadUnderNotch", true) }
        set { write("beadUnderNotch", newValue) }
    }

    /// Whether a screen draws its bead at rest.
    static func showsBead(hasNotch: Bool) -> Bool {
        hoverActive && (hasNotch ? beadUnderNotch : beadOnPlainScreens)
    }

    static var overFullScreen: Bool {
        get { flag("overFullScreen", true) }
        set { write("overFullScreen", newValue) }
    }

    static var showMenuBarIcon: Bool {
        get { flag("showMenuBarIcon", true) }
        set { write("showMenuBarIcon", newValue) }
    }

    /// The double-tap of Control opens Ztickies (owner, Nov 17). Since the same day it is one of the two
    /// choices of "Open Ztickies with": on is the double-tap, off is the recorded key shortcut. Only the
    /// chosen way opens Ztickies.
    static var doubleTapControl: Bool {
        get { flag("doubleTapControl", true) }
        set { write("doubleTapControl", newValue) }
    }

    /// "Open Ztickies with": what Settings shows in one row, stored as `doubleTapControl`.
    static var openWith: OpenWith {
        get { OpenWith(doubleTap: doubleTapControl) }
        set { doubleTapControl = newValue.storedAsDoubleTap }
    }

    /// Settings closed, or the app starts: "Key shortcut" with no keys recorded goes back to the double-tap,
    /// so one way always opens Ztickies from the keyboard.
    static func settleOpenWith(recorded: Bool) {
        let settled = openWith.settled(recorded: recorded)
        if settled != openWith { openWith = settled }
    }

    /// Dictation enables both modifier gestures, any chosen shortcut, and the menu item.
    static var dictation: Bool {
        get { flag("dictation", true) }
        set { write("dictation", newValue) }
    }

    static var typingAccessOffered: Bool {
        get { flag("typingAccessOffered", false) }
        set { write("typingAccessOffered", newValue, announce: false) }
    }

    /// An optional recorded shortcut for ordinary dictation. Both modifier gestures remain available.
    static var dictateWith: DictateWith {
        get { choice("dictateWith", .hold) }
        set { write("dictateWith", newValue.rawValue) }
    }

    /// "Voice engine" (v2): Parakeet, built in (the default: the owner does not like Apple's dictation), or
    /// Apple's engine. No key existed before, so every install starts on Parakeet. A session keeps the engine
    /// it began with.
    static var speechEngine: SpeechEngineKind {
        get { choice("speechEngine", .parakeetV2) }
        set { write("speechEngine", newValue.rawValue) }
    }

    /// Settings closed, or the app starts: an empty "Key shortcut" returns the picker to Control.
    static func settleDictateWith(recorded: Bool) {
        let settled = dictateWith.settled(recorded: recorded)
        if settled != dictateWith { dictateWith = settled }
    }

    static var doneRetention: DoneRetention {
        get { choice("doneRetention", .thirtyDays) }
        set { write("doneRetention", newValue.rawValue) }
    }

    /// The settings window shows everything, not only the few everyday choices.
    static var advancedSettings: Bool {
        get { flag("advancedSettings", false) }
        set { write("advancedSettings", newValue, announce: false) }
    }

    // MARK: Appearance

    static var theme: AppTheme {
        get { choice("theme", .system) }
        set { write("theme", newValue.rawValue) }
    }

    /// The colour of every new sticky; nil takes the last colour used.
    static var defaultColor: NoteColor? {
        get { (read("defaultNoteColor") as? String).flatMap { NoteColor(rawValue: $0) } }
        set { write("defaultNoteColor", newValue?.rawValue ?? "", announce: false) }
    }

    /// The colour a new sticky takes.
    static var newColor: NoteColor { defaultColor ?? lastColor }

    /// The paper a sticky made now would show, as an index into `Theme.papers`, for the listening slip. With
    /// Random colours the sticky's id decides its colour and it has no id yet, so the slip shows the
    /// new-sticky colour and the sticky may come out another.
    static var newColorIndex: Int {
        NoteColor.allCases.firstIndex(of: stickyColours == .one ? oneColour : newColor)!
    }

    /// "Sticky colours" (owner, Nov 17): each note's own colour, one colour, or random. Display only.
    static var stickyColours: StickyColours.Mode {
        get { choice("stickyColours", .own) }
        set { write("stickyColours", newValue.rawValue) }
    }

    /// The colour every sticky shows under "One colour". Butter, the classic yellow, until one is chosen.
    static var oneColour: NoteColor {
        get { choice("oneColour", .butter) }
        set { write("oneColour", newValue.rawValue) }
    }

    /// Whether a sticky's own colour can be chosen: only while stickies show their own colour.
    static var colourPicking: Bool { stickyColours == .own }

    /// The colour a sticky shows now. Every place that draws or names a sticky's paper takes it from here.
    static func shownColor(of note: Note) -> NoteColor {
        StickyColours.shown(saved: note.details.color, id: note.id.uuidString, mode: stickyColours, one: oneColour)
    }

    /// The shown colour as an index into `Theme.papers`.
    static func shownIndex(of note: Note) -> Int { NoteColor.allCases.firstIndex(of: shownColor(of: note))! }

    static var loosePaper: LoosePaper {
        get { choice("loosePaper", .aLittle) }
        set { write("loosePaper", newValue.rawValue) }
    }

    static var textSize: TextSize {
        get { choice("textSize", .medium) }
        set { write("textSize", newValue.rawValue) }
    }

    /// Keep the previous slider position. At the midpoint the board has its original glass.
    static var backdropFrosting: Double {
        get { min(1, max(0, read("backdropStrength") as? Double ?? Theme.defaultBackdropFrosting)) }
        set { write("backdropStrength", min(1, max(0, newValue))) }
    }

    /// The custom tint in sRGB, or nil to follow the board's original appearance.
    static var backdropTint: UInt32? {
        get {
            guard let value = read("backdropTint") as? Int, (0...0xFFFFFF).contains(value) else { return nil }
            return UInt32(value)
        }
        set { write("backdropTint", newValue.map(Int.init) ?? -1) }
    }

    static var motion: MotionMode {
        get { choice("motion", .fluid) }
        set { write("motion", newValue.rawValue) }
    }
}
