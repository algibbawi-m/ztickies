import AppKit

@MainActor
class OverlayPanel: NSPanel {
    private let acceptsKeyboard: Bool
    var onEscape: (() -> Void)?
    /// Called before any click or key press in this window is handled, so a running animation can finish first.
    /// This sees only events aimed at our own window; it is not a keyboard monitor and needs no permission.
    var onInput: ((NSEvent) -> Void)?
    /// Cmd-N in the spread: a new sticky.
    var onNew: (() -> Void)?
    /// Cmd-comma in the spread: the settings window.
    var onSettings: (() -> Void)?
    /// Cmd-Z in the spread, outside Focus: returns true when it put back a move or a deletion.
    var onUndo: (() -> Bool)?
    /// A key pressed in this window, before the text field or the editor sees it. True: the spread used it
    /// (an arrow key moved the selection, Ctrl-Tab went to the next sticky), and it goes no further.
    /// Like `onInput`, this sees only this window's own events.
    var onKey: ((NSEvent) -> Bool)?
    /// While a dictation runs on the board, it sees every click, key and scroll in this window before anything
    /// else (plan `docs/plans/2026-11-18-open-board-pointer-plan.md` R8). True: used up, and it goes no further.
    /// Like `onInput`, this sees only this window's own events.
    var onSessionInput: ((NSEvent) -> Bool)?
    /// The modifier keys changed while this window is key. Like `onInput`, this sees only this window's own
    /// events; it is not a keyboard monitor and needs no permission.
    var onFlags: ((NSEvent) -> Void)?
    /// The session used up this press: its drags and its release go no further either.
    private var usedUpPress = false
    /// A press in this window while something small in it holds the keyboard (the New Board name bar). True: the
    /// press was outside it and closed it, and it goes no further. Like `onInput`, this sees only this window's
    /// own events.
    var onPressAway: ((NSEvent) -> Bool)?
    /// A press closed the name bar: its drags and its release go no further either.
    private var usedUpAwayPress = false

    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect, acceptsKeyboard: Bool) {
        self.acceptsKeyboard = acceptsKeyboard
        // Borderless removes window chrome; nonactivating preserves the app the owner is using.
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false // SwiftUI must be able to leave the rest of the overlay transparent.
        backgroundColor = .clear // An opaque window fill would cover the menu bar at rest.
        hasShadow = false // Content owns its shadow, so the window frame never casts one.
        hidesOnDeactivate = false // Peek and spread must remain above the other active app.
        acceptsMouseMovedEvents = true // The local pointer monitor must see movement inside our own panel.
        level = .statusBar // Cover the menu bar and appear above full-screen apps.
        followSettings()
        isReleasedWhenClosed = false // Controllers retain panels across repeated opens.
        becomesKeyOnlyIfNeeded = false // The spread must accept typing immediately on opening.
    }

    /// "Open over full-screen apps": off, the overlay stays out of another app's full-screen Space.
    func followSettings() {
        var behavior: NSWindow.CollectionBehavior = [
            .canJoinAllSpaces, // Keep the overlay available in the owner's current Space.
            .stationary, // Do not move the overlay during Space transitions.
            .ignoresCycle // Do not put a utility overlay in Command-` window cycling.
        ]
        // Allow it alongside another app's full-screen window.
        if Preferences.overFullScreen { behavior.insert(.fullScreenAuxiliary) }
        if collectionBehavior != behavior { collectionBehavior = behavior }
    }

    /// Every SwiftUI window carries the system's tooltip tracker. When the pointer comes into the window, the
    /// tracker asks the window server which window lies under the pointer and waits for the answer on the main
    /// thread. Measured at the final review: up to 115 ms when that fell inside a 90-sticky deal, the largest
    /// hitch of the opening. So while motion runs, the tracker's "the pointer came in" event waits here;
    /// `releasePointerHints` delivers it when the motion has ended. Tooltips work as before from then on.
    private var holdsPointerHints = false
    private var heldHint: NSEvent?

    func holdPointerHints() { holdsPointerHints = true }

    func releasePointerHints() {
        holdsPointerHints = false
        guard let event = heldHint else { return }
        heldHint = nil
        super.sendEvent(event)
    }

    /// The window is going away: the tracker never hears that the pointer came in.
    func dropPointerHints() {
        holdsPointerHints = false
        heldHint = nil
    }

    /// The event belongs to the tooltip tracker. Told by the name of the tracker's class, which is the system's
    /// own; if that name ever changes, nothing waits and the window behaves as it did before.
    private static func isForTooltips(_ event: NSEvent) -> Bool {
        guard let owner = event.trackingArea?.owner else { return false }
        return NSStringFromClass(type(of: owner)).localizedCaseInsensitiveContains("tooltip")
    }

    /// Whether a dictation on the board used this event up. Without it, a click during the session would open a
    /// card or start a drag, a key would type into the search field, and Esc would close the board or leave Focus.
    private func usedUpBySession(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            usedUpPress = onSessionInput?(event) == true
            return usedUpPress
        // A release or drag with no press before it would reach a gesture that never began.
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return usedUpPress
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            defer { usedUpPress = false }
            return usedUpPress
        case .keyDown, .scrollWheel:
            return onSessionInput?(event) == true
        default:
            return false
        }
    }

    /// Whether a press outside the name bar used this event up. Without it, the press that closes the bar would
    /// also reach the backdrop and close the spread, or open the card under it.
    private func usedUpAway(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            usedUpAwayPress = onPressAway?(event) == true
            return usedUpAwayPress
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return usedUpAwayPress
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            defer { usedUpAwayPress = false }
            return usedUpAwayPress
        default:
            return false
        }
    }

    override func sendEvent(_ event: NSEvent) {
        // First, before the animations finish or a key reaches the spread: a dictation's input (plan R8).
        if onSessionInput != nil, usedUpBySession(event) { return }
        if usedUpAway(event) { return }
        if event.type == .mouseEntered, holdsPointerHints, Self.isForTooltips(event) {
            heldHint = event
            return
        }
        // The pointer left before the tracker heard that it came in: it needs neither event.
        if event.type == .mouseExited, heldHint != nil, Self.isForTooltips(event) {
            heldHint = nil
            return
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel: onInput?(event)
        default: break
        }
        if event.type == .flagsChanged { onFlags?(event) }
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // A key equivalent (Cmd-Z, Esc) can come here before `sendEvent`: without this, it would undo or close
        // the board in the middle of a dictation (plan R8). A key the session did not use up comes back to it in
        // `sendEvent`, and the session then lets it go on.
        if event.type == .keyDown, onSessionInput?(event) == true { return true }
        if event.keyCode == 53 { onEscape?(); return true }
        // The spread's own keys come before the menus': Cmd-F with no sticky open is the search field.
        if event.type == .keyDown, onKey?(event) == true { return true }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if modifiers == .command, let onNew, event.charactersIgnoringModifiers?.lowercased() == "n" {
            onNew()
            return true
        }
        if modifiers == .command, let onSettings, event.charactersIgnoringModifiers == "," {
            onSettings()
            return true
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "z", onUndo?() == true {
            return true
        }
        if modifiers == .command || modifiers == [.command, .shift] {
            let action: Selector?
            switch (event.charactersIgnoringModifiers?.lowercased(), modifiers.contains(.shift)) {
            case ("a", false): action = #selector(NSText.selectAll(_:))
            case ("c", false): action = #selector(NSText.copy(_:))
            case ("v", false): action = #selector(NSText.paste(_:))
            case ("x", false): action = #selector(NSText.cut(_:))
            case ("z", false): action = #selector(EditorTextView.undo(_:))
            case ("z", true): action = #selector(EditorTextView.redo(_:))
            case ("v", true): action = #selector(NSTextView.pasteAsPlainText(_:))
            case ("b", false): action = #selector(EditorTextView.toggleNoteBold(_:))
            case ("i", false): action = #selector(EditorTextView.toggleNoteItalic(_:))
            case ("u", false): action = #selector(EditorTextView.toggleNoteUnderline(_:))
            case ("x", true): action = #selector(EditorTextView.toggleNoteStrike(_:))
            case ("h", true): action = #selector(EditorTextView.toggleNoteHighlight(_:))
            case ("k", false): action = #selector(EditorTextView.editNoteLink(_:))
            case ("l", true): action = #selector(EditorTextView.toggleNoteChecklist(_:))
            case ("u", true): action = #selector(EditorTextView.toggleNoteTick(_:))
            case ("f", false): action = #selector(EditorTextView.findInNote(_:))
            default:
                // With Shift held a digit key reports its symbol, which differs by keyboard; ask for the bare key.
                switch modifiers.contains(.shift) ? event.characters(byApplyingModifiers: []) : nil {
                case "7": action = #selector(EditorTextView.toggleNoteBullets(_:))
                case "9": action = #selector(EditorTextView.toggleNoteNumbers(_:))
                default: action = nil
                }
            }
            if let action {
                // A nonactivating floating editor can own the keyboard while another app is still active.
                let editor = firstResponder as? EditorTextView
                if NSApp.sendAction(action, to: editor, from: self) { return true }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
