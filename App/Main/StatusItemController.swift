import AppKit
import KeyboardShortcuts
import ZtickiesCore

/// The menu bar icon and its menu. What the menu holds, in what order and when, is `MenuPlan` in ZtickiesCore;
/// this file only draws that plan into an NSMenu and carries out the clicks.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let hotZoneController: HotZoneController
    private let store: NoteStore?
    private let openMotionLab: (() -> Void)?
    private let openSettings: () -> Void
    private let showStickies: () -> Void
    private let newSticky: () -> Void
    private let dictate: () -> Void
    private let dictating: () -> Bool
    private let stickiesOut: () -> Bool
    private let putAwayStickies: () -> Void
    private let menu = NSMenu(title: "Ztickies")
    var onMenuOpening: (() -> Void)?

    /// One NSMenuItem per line, made once and reused on every refresh. Remade items would each leave a
    /// KeyboardShortcuts observer behind for their shortcut.
    private var items: [MenuPlan.ID: NSMenuItem] = [:]
    /// The keys each item shows now, so a refresh sets a shortcut only when it changes.
    private var shownKeys: [MenuPlan.ID: MenuPlan.Keys?] = [:]

    /// "Show Stickies" names the key shortcut only while that is the chosen way to open Ztickies. A double-tap
    /// of Control cannot be written as a menu shortcut, so with that choice the item shows a small line instead.
    var showsOpenShortcut = true {
        didSet { if oldValue != showsOpenShortcut { refresh() } }
    }

    /// "Show menu bar icon". Hidden, the settings stay reachable from the gear in the spread, Cmd-comma
    /// there, and by opening Ztickies again from the Applications folder.
    var isShown: Bool {
        get { statusItem.isVisible }
        set { if statusItem.isVisible != newValue { statusItem.isVisible = newValue } }
    }

    /// - dictate: "Dictate New Sticky", or "Stop and Save Sticky" while `dictating()` says a session runs.
    /// - putAwayStickies: "Put Away Stickies", shown while `stickiesOut()` says a dictated sticky is out.
    init(hotZoneController: HotZoneController, store: NoteStore?, showStickies: @escaping () -> Void,
         newSticky: @escaping () -> Void, dictate: @escaping () -> Void, dictating: @escaping () -> Bool,
         stickiesOut: @escaping () -> Bool, putAwayStickies: @escaping () -> Void,
         openSettings: @escaping () -> Void, openMotionLab: (() -> Void)? = nil) {
        self.hotZoneController = hotZoneController
        self.store = store
        self.openMotionLab = openMotionLab
        self.openSettings = openSettings
        self.showStickies = showStickies
        self.newSticky = newSticky
        self.dictate = dictate
        self.dictating = dictating
        self.stickiesOut = stickiesOut
        self.putAwayStickies = putAwayStickies
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        // The note mark: a sticky note with a bold Z (owner, Nov 17; App/Theme/Mark.swift). A template image,
        // so the menu bar colours it for light, dark and tinted bars.
        statusItem.button?.image = Mark.menuBarImage()
        statusItem.button?.setAccessibilityLabel("Ztickies")
        menu.delegate = self
        // The plan decides what is enabled. Left on, AppKit would enable every item that has a target and
        // action, so "New Sticky" with no notes folder would be clickable.
        menu.autoenablesItems = false
        refresh()
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        onMenuOpening?()
        refresh()
    }

    /// A dictation session started or ended: its line says Dictate or Stop and Save at once, even while the
    /// menu is open.
    func dictationChanged() { refresh() }

    /// A dictated sticky came out or the last one went back: "Put Away Stickies" shows or goes at once, even
    /// while the menu is open.
    func stickiesOutChanged() { refresh() }

    /// The plan for this moment: the pause, "Open on hover" and "Open Ztickies with" can change while the menu
    /// is closed, and the pause has no other place to show.
    private var plan: MenuPlan {
        #if DEBUG
        let developer = true
        let hotZoneShown = hotZoneController.showsHotZone
        #else
        let developer = false
        let hotZoneShown = false
        #endif
        return MenuPlan(storeAvailable: store != nil, openWith: showsOpenShortcut ? .keys : .doubleTap,
                        hoverEnabled: Preferences.hoverEnabled, hoverPaused: Preferences.hoverPaused,
                        dictation: Preferences.dictation ? Preferences.dictateWith : nil, dictating: dictating(),
                        developer: developer, hotZoneShown: hotZoneShown, stickiesOut: stickiesOut())
    }

    private func refresh() { fill(menu, with: plan.entries) }

    private func fill(_ menu: NSMenu, with entries: [MenuPlan.Entry]) {
        menu.removeAllItems()
        for entry in entries {
            if entry.isSeparator { menu.addItem(.separator()); continue }
            let item = self.item(for: entry.id)
            item.title = entry.title
            item.subtitle = entry.subtitle
            item.isEnabled = entry.isEnabled
            item.state = entry.isChecked ? .on : .off
            if shownKeys[entry.id] != .some(entry.keys) {
                shownKeys[entry.id] = .some(entry.keys)
                show(entry.keys, on: item)
            }
            if !entry.children.isEmpty {
                let submenu = item.submenu ?? NSMenu(title: entry.title)
                submenu.autoenablesItems = false
                fill(submenu, with: entry.children)
                item.submenu = submenu
            }
            menu.addItem(item)
        }
    }

    private func show(_ keys: MenuPlan.Keys?, on item: NSMenuItem) {
        switch keys {
        case .openShortcut: item.setShortcut(for: .openZtickies)
        case .newStickyShortcut: item.setShortcut(for: .newSticky)
        case .dictateShortcut: item.setShortcut(for: .dictate)
        case .command(let key):
            item.setShortcut(for: nil)
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = .command
        case nil:
            item.setShortcut(for: nil)
            item.keyEquivalent = ""
        }
    }

    private func item(for id: MenuPlan.ID) -> NSMenuItem {
        if let item = items[id] { return item }
        let item = NSMenuItem(title: "", action: action(for: id), keyEquivalent: "")
        item.target = id == .quit ? NSApp : self
        items[id] = item
        return item
    }

    private func action(for id: MenuPlan.ID) -> Selector? {
        switch id {
        case .showStickies: #selector(openStickies)
        case .newSticky: #selector(makeSticky)
        case .dictate: #selector(dictateSticky)
        case .putAwayStickies: #selector(putAwayAllStickies)
        case .pause: #selector(togglePause)
        case .settings: #selector(showSettings)
        case .quit: #selector(NSApplication.terminate(_:))
        case .showNotesFolder: #selector(showNotesFolder)
        #if DEBUG
        case .addSamples: #selector(addSampleNotes)
        case .showHotZone: #selector(toggleHotZone)
        case .motionLab: #selector(showMotionLab)
        case .startTutorial: #selector(startTutorial)
        #endif
        default: nil
        }
    }

    @objc private func togglePause() { Preferences.hoverPaused.toggle() }

    @objc private func showSettings() { openSettings() }

    @objc private func openStickies() { showStickies() }

    @objc private func makeSticky() { newSticky() }

    @objc private func dictateSticky() { dictate() }

    @objc private func putAwayAllStickies() { putAwayStickies() }

    /// Both the menu and Settings open the Notes directory for the current build.
    @objc func showNotesFolder() {
        guard let store else { return }
        if !NSWorkspace.shared.open(store.layout.notes) {
            NSApp.presentError(NSError(domain: "Ztickies", code: 1,
                                       userInfo: [NSLocalizedDescriptionKey: "The notes folder could not be opened."]))
        }
    }

    #if DEBUG
    @objc private func addSampleNotes() {
        guard let store else { return }
        do { try SampleNotes.addTwelve(to: store) }
        catch { NSApp.presentError(error) }
    }

    @objc private func showMotionLab() { openMotionLab?() }

    /// Runs the tutorial the way a first launch does (the practice sticky stays), without emptying the notes folder.
    var startFirstTutorial: (() -> Void)?
    @objc private func startTutorial() { startFirstTutorial?() }

    @objc private func toggleHotZone() { hotZoneController.showsHotZone.toggle() }

    /// One menu line as a check reads it.
    struct CheckLine: Equatable {
        var title: String
        var subtitle: String?
        var isEnabled: Bool
        var isSeparator: Bool
        var isChecked: Bool
        var children: [CheckLine]
    }

    /// The live menu after the same refresh opening it does, read as plain data. It is never put on screen.
    func checkMenu() -> [CheckLine] {
        menuWillOpen(menu)
        func lines(_ menu: NSMenu) -> [CheckLine] {
            menu.items.map {
                CheckLine(title: $0.isSeparatorItem ? "" : $0.title, subtitle: $0.subtitle,
                          isEnabled: $0.isSeparatorItem ? false : $0.isEnabled, isSeparator: $0.isSeparatorItem, isChecked: $0.state == .on,
                          children: $0.submenu.map(lines) ?? [])
            }
        }
        return lines(menu)
    }

    /// What `checkMenu()` should read for the menu as the plan sets it out now.
    func checkExpected() -> [CheckLine] {
        func lines(_ entries: [MenuPlan.Entry]) -> [CheckLine] {
            entries.map {
                CheckLine(title: $0.title, subtitle: $0.subtitle, isEnabled: $0.isSeparator ? false : $0.isEnabled,
                          isSeparator: $0.isSeparator, isChecked: $0.isChecked, children: lines($0.children))
            }
        }
        return lines(plan.entries)
    }
    #endif
}
