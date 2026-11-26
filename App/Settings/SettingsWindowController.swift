import AppKit
import SwiftUI
import ZtickiesCore

/// What the settings window shows that is not itself a saved choice.
@Observable
final class SettingsModel {
    /// Bumped after each change, so the controls read their values again.
    var revision = 0
    /// Why "Launch at login" could not be changed, in the system's words.
    var loginNote: String?
    var noteCount = 0
    var backup = BackupManager.Status(latest: nil, count: 0)
    var backingUp = false
    /// Why "Back up now" failed.
    var backupNote: String?
    /// The dictation keys just recorded were already Ztickies' own, so they were cleared.
    var dictateKeysClash = false
    /// Apple's English speech model is not on this Mac (read when the Shortcuts tab shows).
    var appleModelMissing = false
    /// The built-in voice model's files are missing or cut short.
    var parakeetMissing = false
}

/// What the settings window can ask the app to do.
struct SettingsActions {
    var showNotesFolder: () -> Void = {}
    var noteCount: () -> Int = { 0 }
    var backupStatus: () -> BackupManager.Status = { BackupManager.Status(latest: nil, count: 0) }
    /// Calls back with the reason, if the copy failed.
    var backUpNow: (@escaping @MainActor (String?) -> Void) -> Void = { $0(nil) }
    var exportAll: () -> Void = {}
    /// Closes this window and starts the tutorial again.
    var replayTutorial: () -> Void = {}
}

/// The settings window (DESIGN.md 10). A window the app opens itself: the built-in Settings scene is
/// unreliable in an app with no Dock icon (PLAN.md 2.2 row 5).
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = SettingsModel()
    private let actions: SettingsActions

    init(actions: SettingsActions) {
        self.actions = actions
    }

    #if DEBUG
    var checkWindow: NSWindow? { window }
    var checkModel: SettingsModel { model }
    #endif

    /// `activate`: false only for a Debug check, which must not pull the owner out of the app he is in.
    func show(activate: Bool = true) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model, actions: actions))
            // The window is as tall as the mode it shows: short in simple mode, taller with the tabs.
            host.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable]
            window.title = "Ztickies Settings"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        model.loginNote = nil
        model.backupNote = nil
        model.dictateKeysClash = false
        model.noteCount = actions.noteCount()
        model.backup = actions.backupStatus()
        model.revision += 1
        // With two screens, the gear clicked on one must not bring the window up on the other: a window that is
        // not showing comes up on the screen the pointer is on. A window already showing stays where it was put.
        if let window, !window.isVisible, let screen = ScreenResolver.pointerScreen(), window.screen != screen {
            let area = screen.visibleFrame
            window.setFrameOrigin(CGPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
        // The app is an agent: it does not come forward by itself.
        if activate { NSApp.activate() }
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    /// However the window closes: "Key shortcut" with an empty field goes back to "Double-tap Control", and
    /// for dictation back to "Tap, then hold Control".
    func windowWillClose(_ notification: Notification) {
        Preferences.settleOpenWith(recorded: OpenKeys.areRecorded)
        Preferences.settleDictateWith(recorded: DictateKeys.areRecorded)
    }

    /// The tutorial's last page changed the login item: the window's switch reads it again.
    func loginItemChanged() {
        model.loginNote = LoginItem.needsApproval ? LoginItem.approvalNote : nil
        model.revision += 1
    }
}
