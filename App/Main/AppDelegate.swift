import AppKit
import KeyboardShortcuts
import UniformTypeIdentifiers
import ZtickiesCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: NoteStore?
    private var autosaver: Autosaver?
    private var statusItemController: StatusItemController?
    private var hotZoneController: HotZoneController?
    private var overlayCoordinator: OverlayCoordinator?
    private var settingsWindow: SettingsWindowController?
    private var safetyNet: SafetyNet?
    private let controlTap = ControlTapListener()
    private var dictation: DictationController?
    /// What the cards were last drawn with: only a change here needs them drawn again.
    private var cardLook: [String] = []
    #if DEBUG
    private var motionLab: MotionLabWindow?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // First of all: a check that never ends must not stay on the screen.
        CheckWatchdog.armIfRequested()
        if KeepOnScreenCheck.runSpaceHostIfRequested() { return }
        #endif
        MainMenu.install()
        #if DEBUG
        // A film or a bench shows the motion as designed, not as the owner last set it.
        if UserDefaults.standard.bool(forKey: "ZtickiesFilm") || UserDefaults.standard.integer(forKey: "ZtickiesBench") > 0 {
            Preferences.isolated = true
        }
        #endif
        loadNotes()
        #if DEBUG
        ColoursCheck.applyLaunchChoice()
        #endif
        autosaver?.onError = { error in NSApp.presentError(error) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(flushNotes),
                                                        name: NSWorkspace.willSleepNotification, object: nil)
        let hotZoneController = HotZoneController()
        self.hotZoneController = hotZoneController
        let coordinator = OverlayCoordinator(hotZones: hotZoneController, store: store, autosaver: autosaver)
        overlayCoordinator = coordinator
        coordinator.onClose = { [weak self] in self?.flushNotes() }
        coordinator.onSettings = { [weak self] in self?.showSettings(nil) }
        coordinator.onExport = { [weak self] in self?.export($0, as: $1) }
        if let store {
            let safetyNet = SafetyNet(store: store, protectedDoneNote: { [weak coordinator] in
                coordinator?.focusedNoteID
            }) { [weak self] in self?.savePendingNotes() == true }
            safetyNet.onDoneExpired = { [weak coordinator] ids in coordinator?.doneNotesExpired(ids) }
            self.safetyNet = safetyNet
            #if DEBUG
            // A check drives the purge and the backup itself, on its own notes.
            if !Preferences.isolated { safetyNet.start() }
            #else
            safetyNet.start()
            #endif
        }
        KeyboardShortcuts.onKeyDown(for: .openZtickies) { [weak coordinator] in
            coordinator?.toggleSpread()
        }
        coordinator.tutorial.onLoginItemChange = { [weak self] in self?.settingsWindow?.loginItemChanged() }
        controlTap.onDoubleTap = { [weak coordinator] in
            coordinator?.toggleSpread()
        }
        let dictation = DictationController(coordinator: coordinator, storeAvailable: store != nil)
        self.dictation = dictation
        // The listening window is made now, once, and moved to the pointer's screen at each session.
        dictation.attachWindow()
        controlTap.onHold = { [weak dictation] event, modifier in dictation?.hold(event, modifier: modifier) }
        // Registered once; the keys are listened for only with "Dictate with: Key shortcut" (applySettings).
        KeyboardShortcuts.onKeyDown(for: .dictate) { [weak dictation] in dictation?.keysDown() }
        KeyboardShortcuts.onKeyUp(for: .dictate) { [weak dictation] in dictation?.keysUp() }
        KeyboardShortcuts.onKeyDown(for: .newSticky) { [weak coordinator] in
            coordinator?.newSticky(viaShortcut: true)
        }
        KeyboardShortcuts.onKeyDown(for: .pasteSticky) { [weak coordinator] in
            coordinator?.pasteSticky()
        }
        store?.onChange = { [weak coordinator, weak dictation] id in
            coordinator?.notesDidChange()
            dictation?.out.noteChanged(id)
        }
        // A dictated sticky out over the other apps: the pointer monitor reports the pointer over it, and
        // every press while a flight is under way.
        let out = dictation.out
        coordinator.onTutorialEnded = { [weak self] in self?.offerKeptStickiesWhenReady() }
        out.onFramesChanged = { [weak hotZoneController] in hotZoneController?.outFrames = $0 }
        out.onWatchesPressesChanged = { [weak hotZoneController] in hotZoneController?.watchesPresses = $0 }
        hotZoneController.watchesPresses = out.watchesPresses
        hotZoneController.onOutPointer = { [weak out] in out?.pointerMoved($0) }
        hotZoneController.onPress = { [weak out] in out?.pointerPressed(inOtherApp: $0) }
        let openSettings: () -> Void = { [weak self] in self?.showSettings(nil) }
        let showStickies = { [weak coordinator] in _ = coordinator?.toggleSpread(viaShortcut: false) }
        let dictateFromMenu: () -> Void = { [weak dictation] in dictation?.menuAction() }
        let dictating = { [weak dictation] in dictation?.isDictating ?? false }
        let stickiesOut = { [weak out] in out?.anyOut ?? false }
        let putAwayStickies: () -> Void = { [weak out] in out?.putAwayAll() }
        #if DEBUG
        let lab = MotionLabWindow(coordinator: coordinator)
        motionLab = lab
        statusItemController = StatusItemController(hotZoneController: hotZoneController, store: store,
                                                    showStickies: showStickies,
                                                    newSticky: { [weak coordinator] in coordinator?.newSticky() },
                                                    dictate: dictateFromMenu, dictating: dictating,
                                                    stickiesOut: stickiesOut, putAwayStickies: putAwayStickies,
                                                    openSettings: openSettings, openMotionLab: { lab.show() })
        statusItemController?.startFirstTutorial = { [weak coordinator] in coordinator?.startTutorial(replay: false) }
        #else
        statusItemController = StatusItemController(hotZoneController: hotZoneController, store: store,
                                                    showStickies: showStickies,
                                                    newSticky: { [weak coordinator] in coordinator?.newSticky() },
                                                    dictate: dictateFromMenu, dictating: dictating,
                                                    stickiesOut: stickiesOut, putAwayStickies: putAwayStickies,
                                                    openSettings: openSettings)
        #endif
        statusItemController?.onMenuOpening = { [weak out] in out?.leaveEditorForOutsideClick() }
        dictation.onChange = { [weak self] in self?.statusItemController?.dictationChanged() }
        out.onChange = { [weak self] in self?.statusItemController?.stickiesOutChanged() }
        // The app may have quit with Settings open on "Key shortcut" and an empty field.
        Preferences.settleOpenWith(recorded: OpenKeys.areRecorded)
        Preferences.settleDictateWith(recorded: DictateKeys.areRecorded)
        // Let the first-run tutorial set its gate before dictation follows the launch settings.
        startTutorialIfNew()
        applySettings()
        offerKeptStickiesWhenReady()
        Preferences.onChange = { [weak self] in self?.applySettings() }
        #if DEBUG
        MotionBench.runIfRequested(coordinator)
        MotionFilm.runIfRequested(coordinator, dictation: dictation)
        SpreadCheck.runIfRequested(coordinator)
        EditorCheck.runIfRequested(coordinator, store: store)
        CardCheck.runIfRequested(coordinator, store: store)
        KeepOnScreenCheck.runIfRequested(coordinator, store: store, out: out)
        BoardsCheck.runIfRequested(coordinator, store: store, out: out)
        DoneCheck.runIfRequested(coordinator, store: store, out: out)
        RemindersCheck.runIfRequested(coordinator, store: store)
        DragCheck.runIfRequested(coordinator, store: store, out: out)
        PeekCheck.runIfRequested(coordinator, store: store)
        FindCheck.runIfRequested(coordinator, store: store)
        SettingsCheck.runIfRequested(coordinator, hotZones: hotZoneController, controlTap: controlTap, store: store,
                                     statusItem: statusItemController) { [weak self] activate in
            self?.showSettings(activate: activate)
            return self?.settingsWindow
        }
        TutorialCheck.runIfRequested(coordinator, store: store, actions: settingsActions, dictation: dictation)
        KeysCheck.runIfRequested(coordinator, store: store)
        HardCheck.runIfRequested(coordinator, store: store)
        TapCheck.runIfRequested()
        DictationCheck.runIfRequested(coordinator, store: store, controlTap: controlTap, dictation: dictation,
                                      statusItem: statusItemController)
        FieldDictationCheck.runIfRequested(coordinator, store: store, controlTap: controlTap, dictation: dictation)
        TypingServiceCheck.runIfRequested()
        LoginCheck.runIfRequested()
        MoveCheck.runIfRequested(store: store)
        InkCheck.runIfRequested(store: store)
        ColoursCheck.runIfRequested(coordinator, store: store)
        SafetyCheck.runIfRequested(coordinator, store: store, safetyNet: safetyNet, actions: settingsActions) { [weak self] in
            self?.showSettings(activate: false)
            return self?.settingsWindow
        }
        #endif
    }

    private func offerKeptStickiesWhenReady() {
        // Finish launch or the tutorial's dismissal before asking. Quit and sleep never ask.
        Task { @MainActor [weak self] in
            guard let self, store != nil, overlayCoordinator?.tutorial.isRunning == false else { return }
            dictation?.out.offerKeptStickies()
        }
    }

    /// The first launch with a new, empty notes folder starts the tutorial. It asks for no permission.
    /// A Debug check or film never starts it.
    private func startTutorialIfNew() {
        #if DEBUG
        if Preferences.isolated { return }
        #endif
        guard let store, let coordinator = overlayCoordinator else { return }
        let stamp = TutorialController.stamp(of: store.layout.root)
        coordinator.tutorial.folderStamp = stamp
        guard store.notes.isEmpty, store.issues.isEmpty,
              stamp != 0, Preferences.tutorialSeenFor != stamp else { return }
        coordinator.startTutorial(replay: false)
    }

    /// Every setting takes hold here: at launch, and again after each change.
    private func applySettings() {
        MotionTuning.shared.mode = Preferences.motion
        let appearance = Preferences.theme.appearance
        if NSApp.appearance?.name != appearance?.name { NSApp.appearance = appearance }
        hotZoneController?.hoverEnabled = Preferences.hoverActive
        hotZoneController?.hoverDelay = Preferences.hoverDelay
        statusItemController?.isShown = Preferences.showMenuBarIcon
        // "Open Ztickies with": only the chosen way is listened for. The other is not registered at all, so
        // its keys go to the app in front, as if Ztickies were not there.
        let openWith = Preferences.openWith
        OpenKeys.listen(openWith.opens(by: .keys))
        statusItemController?.showsOpenShortcut = openWith.opens(by: .keys)
        // Both modifier holds keep their own action. Recorded keys can also start ordinary dictation.
        controlTap.configure(tap: openWith.opens(by: .doubleTap), dictation: Preferences.dictation)
        DictateKeys.listen(Preferences.dictation && Preferences.dictateWith == .keys)
        dictation?.followSettings()
        overlayCoordinator?.tutorial.followSettings()
        if controlTap.tapEnabled || Preferences.dictation { controlTap.start() } else { controlTap.stop() }
        let look = [Preferences.theme.rawValue, Preferences.loosePaper.rawValue, Preferences.textSize.rawValue,
                    Preferences.stickyColours.rawValue, Preferences.oneColour.rawValue]
        overlayCoordinator?.settingsChanged(redrawCards: look != cardLook)
        cardLook = look
    }

    /// The gear in the shoe, the menu bar icon, Cmd-comma. The spread is collected first (DESIGN.md 10).
    @objc func showSettings(_ sender: Any?) { showSettings(activate: true) }

    private func showSettings(activate: Bool) {
        overlayCoordinator?.makeWay()
        if settingsWindow == nil { settingsWindow = SettingsWindowController(actions: settingsActions) }
        settingsWindow?.show(activate: activate)
    }

    /// What the settings window can ask the app to do.
    private var settingsActions: SettingsActions {
        SettingsActions(
            showNotesFolder: { [weak self] in self?.statusItemController?.showNotesFolder() },
            noteCount: { [weak self] in self?.store?.notes.count ?? 0 },
            backupStatus: { [weak self] in self?.safetyNet?.status ?? BackupManager.Status(latest: nil, count: 0) },
            backUpNow: { [weak self] done in
                guard let safetyNet = self?.safetyNet else { done("The notes folder is not available."); return }
                safetyNet.run(force: true, done: done)
            },
            exportAll: { [weak self] in self?.exportAll() },
            replayTutorial: { [weak self] in
                // The settings window would sit under the stickies: it makes way for the walkthrough.
                self?.settingsWindow?.close()
                self?.overlayCoordinator?.startTutorial(replay: true)
            })
    }

    /// "Export" on one sticky: the spread goes away, then the Mac asks where to save.
    private func export(_ id: UUID, as format: ExportFormat) {
        guard let note = store?.notes[id] else { return }
        overlayCoordinator?.makeWay()
        NSApp.activate()
        let panel = NSSavePanel()
        panel.title = "Export Sticky"
        panel.nameFieldStringValue = "\(ExportNames.name(for: note.plainText)).\(format.fileExtension)"
        panel.allowedContentTypes = [format == .rtf ? .rtf : UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try NoteExporter.data(for: note, as: format).write(to: url) }
            catch { NSApp.presentError(error) }
        }
    }

    /// "Export all": one Markdown file per sticky, in a new folder inside the folder the owner chooses.
    private func exportAll() {
        guard let store else { return }
        flushNotes()
        overlayCoordinator?.makeWay()
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Export All Stickies"
        panel.message = "Choose where to put the folder of exported stickies."
        panel.prompt = "Export"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let folder = panel.url else { return }
            do {
                let made = try NoteExporter.exportAll(store.allLiveNotes, boards: store.orderedBoards, into: folder)
                NSWorkspace.shared.activateFileViewerSelecting([made])
            } catch { NSApp.presentError(error) }
        }
    }

    /// Ztickies was opened again while running (from the Applications folder): with no Dock icon and perhaps
    /// no menu bar icon, this is the way back to the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings(activate: true)
        return false
    }

    private func loadNotes() {
        do {
            #if DEBUG
            // One at a time: a single chain of ten is more than the compiler will type-check.
            let fixtures: [() throws -> NoteStore?] = [
                EditorCheck.makeStoreIfRequested, SpreadCheck.makeStoreIfRequested, CardCheck.makeStoreIfRequested,
                DragCheck.makeStoreIfRequested, PeekCheck.makeStoreIfRequested, FindCheck.makeStoreIfRequested,
                SettingsCheck.makeStoreIfRequested, SafetyCheck.makeStoreIfRequested, TutorialCheck.makeStoreIfRequested,
                KeysCheck.makeStoreIfRequested, HardCheck.makeStoreIfRequested, TapCheck.makeStoreIfRequested,
                InkCheck.makeStoreIfRequested, ColoursCheck.makeStoreIfRequested, LoginCheck.makeStoreIfRequested,
                MoveCheck.makeStoreIfRequested, DictationCheck.makeStoreIfRequested, KeepOnScreenCheck.makeStoreIfRequested,
                BoardsCheck.makeStoreIfRequested, DoneCheck.makeStoreIfRequested, RemindersCheck.makeStoreIfRequested,
                FieldDictationCheck.makeStoreIfRequested, TypingServiceCheck.makeStoreIfRequested,
            ]
            var requested: NoteStore?
            for make in fixtures where requested == nil { requested = try make() }
            if let fixture = requested {
                // A check must not read or change the order the owner chose for his own notes.
                Preferences.isolated = true
                store = fixture
                autosaver = Autosaver(store: fixture)
                return
            }
            #endif
            let store = try NoteStore(layout: NotesFolder.layout())
            try store.load()
            self.store = store
            let autosaver = Autosaver(store: store)
            autosaver.onError = { error in NSApp.presentError(error) }
            self.autosaver = autosaver
            if !store.issues.isEmpty {
                let error = NSError(domain: "Ztickies", code: 2,
                                    userInfo: [NSLocalizedDescriptionKey:
                                        "\(store.issues.count) stickies could not be loaded. Their files were kept."])
                Task { @MainActor in NSApp.presentError(error) }
            }
        } catch {
            Task { @MainActor in NSApp.presentError(error) }
        }
    }

    @objc private func flushNotes() {
        _ = savePendingNotes()
    }

    private func savePendingNotes() -> Bool {
        guard overlayCoordinator?.flushEditor() != false else { return false }
        do { try autosaver?.flush(); return true }
        catch { NSApp.presentError(error); return false }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard overlayCoordinator?.flushForTermination() != false else { return .terminateCancel }
        do { try autosaver?.flush(); return .terminateNow }
        catch {
            // Keep pending edits and the running app available for retry instead of losing them at quit.
            NSApp.presentError(error)
            return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        hotZoneController?.stop()
        controlTap.stop()
        overlayCoordinator?.stop()
        safetyNet?.stop()
    }
}
