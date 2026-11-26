import AppKit
import SwiftUI
import ZtickiesCore

/// Runs the tutorial: shows its card in the corner of a screen and moves it on when the owner does a step.
/// The card's window never takes the keyboard, so writing in a sticky goes on under it.
@MainActor
final class TutorialController {
    private(set) var model: TutorialModel?
    private var panel: OverlayPanel?
    private var colourPanelState: (panel: NSColorPanel, level: NSWindow.Level, behavior: NSWindow.CollectionBehavior,
                                   wasVisible: Bool)?
    private var colourPanelCloseObserver: NSObjectProtocol?
    /// The sticky open now, as the coordinator reported it.
    private(set) var focused: UUID?
    /// The sticky made in this run that still exists.
    private var practice: UUID?
    /// The tutorial ended. On a replay this carries the practice sticky, which is then removed.
    var onEnd: ((UUID?) -> Void)?
    /// The last page changed the Mac's login item: Settings shows the same switch and reads it again.
    var onLoginItemChange: (() -> Void)?
    var onBackdropPreview: ((BoardBackdropAppearance?) -> Void)?
    var onColourPickerClosed: (() -> Void)?
    var colourPickerHasKeyboard: Bool {
        guard let colourPanelState else { return false }
        return NSApp.keyWindow === colourPanelState.panel
    }

    var isRunning: Bool { model != nil }
    /// Reads the Mac's microphone permission for Ztickies, never asking. The dictation controller sets it to its
    /// own reading, so a check's pretend microphone reaches the card too.
    var readMicrophone: () -> DictationFlow.Microphone = { MicrophoneCapture.status }
    /// Reads whether the chosen voice model is ready, never loading it. The dictation controller sets it.
    var readVoiceReady: () -> Bool = { true }
    var onVoiceModelGateChange: (() -> Void)?
    /// The first-run tutorial postpones the voice model until the writing step.
    var holdsBackVoiceModel: Bool {
        guard let model, !model.replay else { return false }
        return model.guide.current == .reach || model.guide.current == .make
    }
    #if DEBUG
    /// VoiceOver as the check pretends it is; nil reads the Mac.
    var checkVoiceOver: Bool?
    /// The words last sent to VoiceOver, for the check.
    private(set) var checkLastAnnouncement: String?
    #endif

    /// The tutorial teaches the regular Control gesture. Recorded keys can be used under VoiceOver.
    var dictationWay: TutorialModel.DictationWay? {
        guard Preferences.dictation else { return nil }
        if !voiceOver { return .hold(.control) }
        guard Preferences.dictateWith == .keys else { return nil }
        return DictateKeys.recorded.map { .keys($0) }
    }

    private var voiceOver: Bool {
        #if DEBUG
        if let checkVoiceOver { return checkVoiceOver }
        #endif
        return NSWorkspace.shared.isVoiceOverEnabled
    }

    func start(replay: Bool, on screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else { return }
        let heldBack = holdsBackVoiceModel
        dismiss()
        let model = TutorialModel(replay: replay, hover: Preferences.hoverActive,
                                  shortcut: OpenKeys.recorded,
                                  doubleTap: Preferences.doubleTapControl, loginItem: LoginItem.isOn,
                                  newShortcut: NewStickyKeys.recorded,
                                  dictation: dictationWay, microphone: readMicrophone())
        model.voiceReady = readVoiceReady()
        model.onBackdropChange = { [weak self, weak model] appearance in
            if model?.showsBackdropControls == true { self?.onBackdropPreview?(appearance) }
        }
        self.model = model
        practice = nil
        focused = nil
        let panel = OverlayPanel(frame: Self.frame(on: screen), acceptsKeyboard: false)
        panel.title = "Ztickies Tutorial"
        // Above the spread, which covers the whole screen at the status-bar level.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        let card = TutorialCard(model: model, close: { [weak self] in self?.close() },
                                skipDictation: { [weak self] in self?.handle(.dictationSkipped) })
        // On a short display the card keeps its type and width, and the end of the lesson remains reachable.
        let positioned = ViewThatFits(in: .vertical) {
            card.fixedSize(horizontal: false, vertical: true)
            ScrollView { card.fixedSize(horizontal: false, vertical: true) }
                .frame(width: Theme.tutorialWidth)
        }
        .padding([.trailing, .bottom], Theme.tutorialMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        panel.contentView = NSHostingView(rootView: positioned)
        panel.orderFrontRegardless()
        self.panel = panel
        // One turn of the run loop, so the card has a first frame to come up from.
        DispatchQueue.main.async { model.shown = true }
        if heldBack != holdsBackVoiceModel { onVoiceModelGateChange?() }
        announce(model, saying: model.startAnnouncement)
    }

    /// A setting changed: the card names the double-tap only while it is on, and its login switch shows
    /// what Settings just did to the login item.
    func followSettings() {
        guard let model else { return }
        followShortcuts(model)
        if model.doubleTap != Preferences.doubleTapControl { model.doubleTap = Preferences.doubleTapControl }
        let before = model.login
        model.login.follow(registered: LoginItem.isOn)
        if model.login != before { model.loginNote = nil }
    }

    private func followShortcuts(_ model: TutorialModel) {
        if model.shortcut != OpenKeys.recorded { model.shortcut = OpenKeys.recorded }
        if model.newShortcut != NewStickyKeys.recorded { model.newShortcut = NewStickyKeys.recorded }
    }

    /// The spread or the peek opened on this screen: the card goes there with it.
    func move(to screen: NSScreen) {
        let frame = Self.frame(on: screen)
        if let panel, panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// A screen was added, removed or resized. The card stays on its screen when that is still there,
    /// and goes to the main screen when it is not.
    func screensChanged() {
        guard let panel, let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        move(to: screen)
    }

    func focusBegan(_ id: UUID, new: Bool) {
        focused = id
        // The replay cleans up the sticky from the writing exercise. A later sticky made for an extra stays.
        if new, practice == nil, let step = model?.guide.current, step == .reach || step == .make { practice = id }
        handle(.focusBegan(new: new))
    }

    func focusEnded(wrote: Bool) {
        if !wrote, focused == practice { practice = nil }
        focused = nil
        handle(.focusEnded(wrote: wrote))
    }

    func handle(_ event: TutorialGuide.Event) {
        guard let model else { return }
        let before = model.guide.done, extrasBefore = model.guide.extraStages
        let heldBack = holdsBackVoiceModel
        model.guide.handle(event)
        followShortcuts(model)
        updateBackdropControls(model)
        model.madePractice = practice != nil
        refreshMicrophone()
        if heldBack != holdsBackVoiceModel { onVoiceModelGateChange?() }
        // "More to try": an extra moved on. Its event changes nothing else, so this is the whole of it.
        if let index = extrasBefore.indices.first(where: { extrasBefore[$0] != model.guide.extraStages[$0] }) {
            announce(model, saying: model.announcement(for: TutorialGuide.Extra.allCases[index]))
            return
        }
        guard model.guide.done != before else { return }
        // Once a step is done the owner has met the tutorial: it does not start by itself again.
        markSeen()
        // The finished card stays until Done: it holds a choice, and a choice waits for the person.
        announce(model)
    }

    private func updateBackdropControls(_ model: TutorialModel) {
        let shows = model.guide.current == .make && model.guide.surface == .spread && focused == nil
        guard model.showsBackdropControls != shows else { return }
        model.showsBackdropControls = shows
        if shows, let panel {
            let colours = NSColorPanel.shared
            colourPanelState = (colours, colours.level, colours.collectionBehavior, colours.isVisible)
            // The system picker must sit above the full-screen board and the tutorial.
            colours.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            colours.collectionBehavior.remove(.fullScreenNone)
            colours.collectionBehavior.insert(.fullScreenAuxiliary)
            colourPanelCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                              object: colours, queue: .main) { [weak self] _ in
                // AppKit picks the next key window after the picker closes.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.colourPanelState != nil else { return }
                    self.onColourPickerClosed?()
                }
            }
            onBackdropPreview?(model.backdrop)
        } else {
            endBackdropPreview()
        }
    }

    private func endBackdropPreview() {
        if let observer = colourPanelCloseObserver { NotificationCenter.default.removeObserver(observer) }
        colourPanelCloseObserver = nil
        let pickerHadKeyboard = colourPickerHasKeyboard
        if let state = colourPanelState {
            if !state.wasVisible { state.panel.orderOut(nil) }
            state.panel.level = state.level
            state.panel.collectionBehavior = state.behavior
            colourPanelState = nil
        }
        onBackdropPreview?(nil)
        if pickerHadKeyboard { onColourPickerClosed?() }
    }

    /// Reads the microphone's permission again, so the dictation step's hint follows the person's answer to
    /// the Mac's prompt. Called at each step and at each start and end of a dictation. It never asks.
    func refreshMicrophone() {
        guard let model else { return }
        let now = readMicrophone()
        if model.microphone != now { model.microphone = now }
        let ready = readVoiceReady()
        if model.voiceReady != ready { model.voiceReady = ready }
    }

    /// The card's button: Skip before the last page, Done on it. Done is the one moment the Mac's login
    /// items can change (owner, Nov 17): Skip leaves them as they are, and so does quitting.
    func close() {
        guard let model else { return }
        let registered = LoginItem.isOn
        guard let wanted = model.login.change(finished: model.guide.isComplete, registered: registered) else {
            end()
            return
        }
        var note: String?
        do { try LoginItem.set(wanted) } catch { note = error.localizedDescription }
        let now = LoginItem.isOn
        if now != registered { onLoginItemChange?() }
        if now == wanted {
            end()
            return
        }
        // The Mac did not take it. The card stays and says why; its switch shows what the Mac holds, so a
        // second Done closes the card with nothing more asked.
        model.login.follow(registered: now)
        model.login.set(now)
        model.loginNote = LoginItem.needsApproval ? LoginItem.approvalNote : note ?? "The Mac did not change the login item."
        announce(model, saying: model.loginNote)
    }

    /// Takes the card away and reports the end. It changes no setting.
    func end() {
        guard let model, let panel else { return }
        let heldBack = holdsBackVoiceModel
        let replay = model.replay, practice = practice
        markSeen()
        self.model = nil
        self.panel = nil
        self.practice = nil
        endBackdropPreview()
        model.shown = false
        // The window goes once the card has faded.
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.seconds(Motion.values.tutorialLeave) + 0.05) { panel.close() }
        if heldBack { onVoiceModelGateChange?() }
        onEnd?(replay ? practice : nil)
    }

    /// Takes the card away at once, with no report: before a restart, and at quit.
    func dismiss() {
        endBackdropPreview()
        panel?.close()
        panel = nil
        model = nil
        practice = nil
    }

    /// The date the notes folder was made, as the mark of "this owner, these notes".
    static func stamp(of folder: URL) -> Double {
        let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate
        return made?.timeIntervalSinceReferenceDate ?? 0
    }

    /// Set by the app at launch: the stamp of the notes folder in use.
    var folderStamp: Double = 0

    private func markSeen() {
        if folderStamp != 0, Preferences.tutorialSeenFor != folderStamp { Preferences.tutorialSeenFor = folderStamp }
    }

    private func announce(_ model: TutorialModel, saying words: String? = nil) {
        #if DEBUG
        checkLastAnnouncement = words ?? model.announcement
        #endif
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words ?? model.announcement,
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// The bottom trailing corner of the screen, clear of the Dock.
    private static func frame(on screen: NSScreen) -> CGRect {
        let visible = screen.visibleFrame
        let width = Theme.tutorialWidth + 2 * Theme.tutorialMargin
        let height = min(Theme.tutorialHeightRoom, visible.height)
        return CGRect(x: visible.maxX - width, y: visible.minY, width: width, height: height)
    }
}
