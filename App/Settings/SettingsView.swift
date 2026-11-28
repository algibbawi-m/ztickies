import KeyboardShortcuts
import SwiftUI
import ZtickiesCore

/// The settings window's content. It opens in a simple mode with the few everyday choices (owner,
/// Nov 13); "Show advanced settings" brings the four tabs of DESIGN.md 10. Plain and native on purpose.
struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: SettingsModel
    let actions: SettingsActions
    /// The advanced tabs, in order.
    enum Page: Hashable { case general, appearance, shortcuts, notes }
    @State private var page: Page

    /// `page`: the advanced tab shown first. The window opens on General.
    init(model: SettingsModel, actions: SettingsActions, page: Page = .general) {
        self.model = model
        self.actions = actions
        _page = State(initialValue: page)
    }

    var body: some View {
        let advanced = setting({ Preferences.advancedSettings }, { Preferences.advancedSettings = $0 })
        VStack(spacing: 0) {
            if advanced.wrappedValue {
                TabView(selection: $page) {
                    Tab("General", systemImage: "gearshape", value: .general) { general }
                    Tab("Appearance", systemImage: "paintbrush", value: .appearance) { appearance }
                    Tab("Shortcuts", systemImage: "keyboard", value: .shortcuts) { shortcuts }
                    Tab("Stickies", systemImage: "note.text", value: .notes) { notes }
                }
                .padding(.top, Theme.settingsPadding)
            } else {
                simple
            }
            Divider()
            Toggle("Show advanced settings", isOn: advanced)
                .toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.settingsPadding)
        }
        .frame(width: Theme.settingsWidth)
    }

    /// A control's value: read from the preferences, written straight back.
    private func setting<Value>(_ get: @escaping () -> Value, _ set: @escaping (Value) -> Void) -> Binding<Value> {
        Binding(get: { _ = model.revision; return get() }, set: { set($0); model.revision += 1 })
    }

    private var hover: Binding<Bool> { setting({ Preferences.hoverEnabled }, { Preferences.hoverEnabled = $0 }) }
    private var openWith: Binding<OpenWith> {
        setting({ Preferences.openWith }, { choice in
            // Chosen with no keys recorded: the field starts with Control-Option-Z again, never empty.
            if choice == .keys, !OpenKeys.areRecorded { OpenKeys.restoreDefault() }
            Preferences.openWith = choice
        })
    }
    private var dictation: Binding<Bool> { setting({ Preferences.dictation }, { Preferences.dictation = $0 }) }
    private var dictateWith: Binding<DictateWith> {
        setting({ Preferences.dictateWith }, { Preferences.dictateWith = $0 })
    }
    private var voiceEngine: Binding<SpeechEngineKind> {
        setting({ Preferences.speechEngine }, { Preferences.speechEngine = $0 })
    }

    /// The "Voice engine" choices, in order. Placeholder words. Parakeet Ultra is not offered: it is not on any
    /// Mac yet, and the voice-model picker that will offer it waits for the owner (model-picker plan).
    static let voiceEngines: [(kind: SpeechEngineKind, title: String)] = [
        (.parakeetV2, "Parakeet (built in)"),
        (.apple, "Apple"),
    ]

    /// The file the "Acknowledgements" button opens: the notices for the voice model and the software inside.
    static var acknowledgementsURL: URL? { Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") }

    /// Opens the notices in the Mac's text app (TextEdit), or in whatever opens text files if it is gone.
    static func openAcknowledgements() {
        guard let url = acknowledgementsURL else { return }
        if let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private var theme: Binding<AppTheme> { setting({ Preferences.theme }, { Preferences.theme = $0 }) }

    private var launchAtLogin: Binding<Bool> {
        setting({ LoginItem.isOn }, { on in
            do {
                try LoginItem.set(on)
                model.loginNote = LoginItem.needsApproval ? LoginItem.approvalNote : nil
            } catch { model.loginNote = error.localizedDescription }
        })
    }

    private var themePicker: some View {
        Picker("Theme", selection: theme) {
            Text("Same as the Mac").tag(AppTheme.system)
            Text("Light").tag(AppTheme.light)
            Text("Dark").tag(AppTheme.dark)
        }
    }

    /// "Open Ztickies with" (owner, Nov 17): one row that shows what opens Ztickies, and where that is changed.
    /// Only the chosen way opens Ztickies. The field for the keys shows only while the keys are the choice, so
    /// the window never shows a shortcut that does nothing.
    @ViewBuilder private var openWithRows: some View {
        Picker("Open Ztickies with", selection: openWith) {
            Text("Double-tap Control").tag(OpenWith.doubleTap)
            Text("Key shortcut").tag(OpenWith.keys)
        }
        switch Preferences.openWith {
        case .doubleTap:
            // VoiceOver uses Control itself, so the double-tap is paused while it is on.
            if NSWorkspace.shared.isVoiceOverEnabled {
                Text("Paused while VoiceOver is on. Choose Key shortcut to open Ztickies from the keyboard.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .keys:
            // A cleared field shows at once what it leads to (the owner found the gap, Nov 17).
            KeyboardShortcuts.Recorder("Shortcut", name: .openZtickies) { _ in model.revision += 1 }
            if !OpenKeys.areRecorded {
                Text("Record keys, or Ztickies goes back to a double-tap of Control when you close Settings.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// The two modifier gestures have fixed jobs. A recorded shortcut can also dictate a sticky.
    @ViewBuilder private var dictationSwitch: some View {
        Toggle("Dictation", isOn: dictation)
            .accessibilityHint("Speak a new sticky")
        if Preferences.dictation {
            if NSWorkspace.shared.isVoiceOverEnabled {
                Text("Control and Option gestures are paused while VoiceOver is on.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Tap, then hold Control for a sticky or Option to dictate at the text cursor.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if Preferences.dictateWith == .keys {
                Text(DictateKeys.recorded.map { "Hold \($0) and speak. Let go to save a new sticky." }
                     ?? "Record keys for dictation under Shortcuts.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            spokenCommandsList
        }
    }

    /// What a person can say while dictating, and what the sticky gets (`SpokenFormatting` in the core). `read`
    /// is the same result in words, for VoiceOver, which reads a lone "." or "☐" badly or not at all. "comma"
    /// works on the words but is not listed: the built-in model misheard it in both recorded trials
    /// (docs/DECISIONS.md, Nov 23), and it writes commas by itself.
    private static let spokenCommands: [(say: String, get: String, read: String)] = [
        ("full stop", ".", "a period"),
        ("question mark", "?", "a question mark"),
        ("exclamation mark", "!", "an exclamation mark"),
        ("new line", "the next line", "the next line"),
        ("new paragraph", "a blank line", "a blank line"),
        ("make a list", "• bullets", "a list with bullets"),
        ("new list", "• bullets", "a list with bullets"),
        ("make a numbered list", "1. 2. 3.", "a numbered list"),
        ("make a checklist", "☐ tick boxes", "a list with tick boxes"),
        ("next item", "the next entry in a list", "the next entry in a list"),
        ("end list", "back to plain text", "back to plain text")
    ]

    /// Closed until asked for, so simple mode stays short.
    private var spokenCommandsList: some View {
        DisclosureGroup("What you can say") {
            Grid(alignment: .leading, horizontalSpacing: Theme.settingsCommandGap,
                 verticalSpacing: Theme.settingsCommandRowGap) {
                ForEach(Self.spokenCommands, id: \.say) { command in
                    GridRow {
                        Text("“\(command.say)”")
                        Text(command.get).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Say \(command.say) for \(command.read)")
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The Shortcuts tab explains text insertion and offers an extra sticky shortcut.
    @ViewBuilder private var dictationRows: some View {
        dictationSwitch
        if Preferences.dictation {
            Text("Option saves a sticky if the field is unavailable or Accessibility access is off.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Picker("Extra dictation shortcut", selection: dictateWith) {
            Text("None").tag(DictateWith.hold)
            Text("Set a shortcut").tag(DictateWith.keys)
        }
        .disabled(!Preferences.dictation)
        if Preferences.dictateWith == .keys {
            KeyboardShortcuts.Recorder("Shortcut", name: .dictate) { shortcut in
                // Keys that already open Ztickies or make a sticky would do two things at once: they are cleared.
                let others: [KeyboardShortcuts.Name] = [.openZtickies, .newSticky, .pasteSticky]
                if let shortcut, others.contains(where: { KeyboardShortcuts.getShortcut(for: $0) == shortcut }) {
                    KeyboardShortcuts.setShortcut(nil, for: .dictate)
                    model.dictateKeysClash = true
                } else {
                    model.dictateKeysClash = false
                }
                model.revision += 1
            }
            .accessibilityLabel("Dictation shortcut")
            .disabled(!Preferences.dictation)
            if model.dictateKeysClash {
                Text("These keys are already used by Ztickies. Record other keys.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if !DictateKeys.areRecorded {
                Text("Record the keys you want to hold to dictate a sticky.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        // Picking Parakeet while it is not yet warm starts its warm-up at once (DictationController).
        Picker("Voice engine", selection: voiceEngine) {
            ForEach(Self.voiceEngines, id: \.kind) { Text($0.title).tag($0.kind) }
        }
        .accessibilityLabel("Voice engine")
        .disabled(!Preferences.dictation)
        switch Preferences.speechEngine {
        case .parakeetV2:
            if model.parakeetMissing {
                Text("The built-in voice model is missing. Reinstall Ztickies.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .parakeetUltra:
            EmptyView()
        case .apple:
            if model.appleModelMissing {
                Text("Apple's English speech model is not on this Mac.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// Whether each engine's model is on this Mac, for the lines under "Voice engine". Never fetches anything.
    private func readVoiceEngines() async {
        model.parakeetMissing = !ParakeetModel.for(.parakeetV2).filesComplete
        model.appleModelMissing = await SpeechEngines.make(.apple).readiness() != .ready
    }

    @ViewBuilder private var loginNote: some View {
        if let note = model.loginNote {
            Text(note).font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Simple mode

    private var simple: some View {
        Form {
            Section {
                Toggle("Open when the pointer rests at the top of the screen", isOn: hover)
                openWithRows
                dictationSwitch
            }
            Section {
                themePicker
                // In simple mode too: with the colour picker gone from the stickies, this is where to look for it.
                stickyColours
                Toggle("Start Ztickies when I log in", isOn: launchAtLogin)
                loginNote
            }
            Section {
                doneRetentionPicker
            }
            Section { tutorialHelp }
        }
        .formStyle(.grouped)
    }

    private var tutorialHelp: some View {
        Group {
            Button("Replay Tutorial") { actions.replayTutorial() }
                .help("Walk through Ztickies again, step by step")
            Text("On the board, hover over a sticky and click Keep on screen (the down arrow). Click Put away on the floating sticky to send it back.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: The safety net (M12)

    private var doneRetentionPicker: some View {
        Picker("Clear done stickies after", selection: setting({ Preferences.doneRetention }, { Preferences.doneRetention = $0 })) {
            ForEach(DoneRetention.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityHint("Permanently deletes stickies after this much time in the Done pile")
    }

    /// Where a deleted sticky can be found again. In both modes: when it is needed, it must be easy to find.
    private var backupRow: some View {
        LabeledContent {
            Button(model.backingUp ? "Backing Up…" : "Back Up Now") {
                model.backingUp = true
                model.backupNote = nil
                actions.backUpNow { failure in
                    model.backingUp = false
                    model.backupNote = failure
                    model.backup = actions.backupStatus()
                }
            }
            .disabled(model.backingUp || model.noteCount == 0)
        } label: {
            Text("Daily backup")
            Text(model.backupNote ?? (model.backup.latest.map { "Latest: \($0) · \(model.backup.count) of \(BackupManager.kept) kept" }
                                      ?? "No backup yet"))
        }
    }

    // MARK: Advanced mode

    private var general: some View {
        Form {
            Section("Hover") {
                Toggle("Open on hover", isOn: hover)
                let delay = setting({ Preferences.hoverDelay }, { Preferences.hoverDelay = $0 })
                LabeledContent("Hover delay") {
                    HStack {
                        Slider(value: delay, in: HoverDelay.range, step: HoverDelay.step)
                            .accessibilityLabel("Hover delay")
                            .accessibilityValue(HoverDelay.label(delay.wrappedValue))
                        Text(HoverDelay.label(delay.wrappedValue)).monospacedDigit()
                    }
                }
                .disabled(!hover.wrappedValue)
                Toggle("Show bead on screens without a notch",
                       isOn: setting({ Preferences.beadOnPlainScreens }, { Preferences.beadOnPlainScreens = $0 }))
                    .disabled(!hover.wrappedValue)
                Toggle("Show bead under the notch",
                       isOn: setting({ Preferences.beadUnderNotch }, { Preferences.beadUnderNotch = $0 }))
                    .disabled(!hover.wrappedValue)
            }
            Section("This Mac") {
                Toggle("Open over full-screen apps",
                       isOn: setting({ Preferences.overFullScreen }, { Preferences.overFullScreen = $0 }))
                Toggle("Launch at login", isOn: launchAtLogin)
                loginNote
                Toggle("Show menu bar icon",
                       isOn: setting({ Preferences.showMenuBarIcon }, { Preferences.showMenuBarIcon = $0 }))
                if !Preferences.showMenuBarIcon {
                    Text("With the icon hidden, open Ztickies again from the Applications folder to see these settings.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                tutorialHelp
            }
            // Last row: the notices that NVIDIA's model licence and FluidAudio's licence ask to travel with the app.
            Section {
                Button("Acknowledgements") { Self.openAcknowledgements() }
                    .accessibilityLabel("Acknowledgements")
                    .help("The voice model and software inside Ztickies, and their licences")
            }
        }
        .formStyle(.grouped)
    }

    private var appearance: some View {
        Form {
            // The sample shows each choice as it is made (DESIGN.md 10).
            Section { AppearanceSample(revision: model.revision) }
                .listRowInsets(EdgeInsets())
            themePicker
            Picker("Text size", selection: setting({ Preferences.textSize }, { Preferences.textSize = $0 })) {
                ForEach(TextSize.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            boardBackdropControls
            stickyColours
            Picker("New sticky colour",
                   selection: setting({ Preferences.defaultColor }, { Preferences.defaultColor = $0 })) {
                Text("Last used").tag(NoteColor?.none)
                ForEach(Array(NoteColor.allCases.enumerated()), id: \.element) { index, color in
                    Text(Theme.paperNames[index]).tag(NoteColor?.some(color))
                }
            }
            .disabled(!Preferences.colourPicking)
            if !Preferences.colourPicking {
                Text("Used when stickies show their own colour.").font(.footnote).foregroundStyle(.secondary)
            }
            Picker("Loose paper", selection: setting({ Preferences.loosePaper }, { Preferences.loosePaper = $0 })) {
                Text("Off").tag(LoosePaper.off)
                Text("A little").tag(LoosePaper.aLittle)
                Text("A lot").tag(LoosePaper.aLot)
            }
            Picker("Motion", selection: setting({ Preferences.motion }, { Preferences.motion = $0 })) {
                ForEach(MotionMode.allCases) { Text($0.rawValue).tag($0) }
            }
        }
        .formStyle(.grouped)
    }

    private var boardBackdropControls: some View {
        Section("Board backdrop") {
            BoardBackdropControls(
                tint: setting({ Preferences.backdropTint }, { Preferences.backdropTint = $0 }),
                frosting: setting({ Preferences.backdropFrosting }, { Preferences.backdropFrosting = $0 })
            )
        }
    }

    /// "Sticky colours" (owner, Nov 17): display only, the saved colours stay. Under "One colour" the colour
    /// to show sits directly under it, each paper by name with its swatch.
    @ViewBuilder private var stickyColours: some View {
        Picker("Sticky colours", selection: setting({ Preferences.stickyColours }, { Preferences.stickyColours = $0 })) {
            Text("Each sticky's own colour").tag(StickyColours.Mode.own)
            Text("One colour").tag(StickyColours.Mode.one)
            Text("Random").tag(StickyColours.Mode.random)
        }
        if Preferences.stickyColours == .one {
            Picker("Colour", selection: setting({ Preferences.oneColour }, { Preferences.oneColour = $0 })) {
                ForEach(Array(NoteColor.allCases.enumerated()), id: \.element) { index, color in
                    Label { Text(Theme.paperNames[index]) } icon: { Image(nsImage: swatch(index)) }
                        .tag(color)
                }
            }
            .accessibilityLabel("Colour for every sticky")
        }
    }

    /// A paper's swatch as a picture: a menu item draws pictures, not views.
    private func swatch(_ index: Int) -> NSImage {
        let scheme = scheme
        let side = Theme.settingsSwatch
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: Theme.swatchEdgeWidth, dy: Theme.swatchEdgeWidth))
            NSColor(Theme.paper(index, scheme)).setFill()
            circle.fill()
            NSColor(Theme.ink(scheme).opacity(Theme.swatchEdge)).setStroke()
            circle.lineWidth = Theme.swatchEdgeWidth
            circle.stroke()
            return true
        }
        return image
    }

    private var shortcuts: some View {
        let newStickyHelp = "Opens a blank sticky on the open board or at your pointer when the board is closed."
        return Form {
            openWithRows
            KeyboardShortcuts.Recorder("New sticky", name: .newSticky)
                .help(newStickyHelp)
                .accessibilityHint(newStickyHelp)
            KeyboardShortcuts.Recorder("Paste clipboard as new sticky", name: .pasteSticky)
            Section("Dictation") { dictationRows }
        }
        .formStyle(.grouped)
        .task(id: model.revision) { await readVoiceEngines() }
    }

    private var notes: some View {
        Form {
            Picker("Arrange", selection: setting({ Preferences.arrangement }, { Preferences.arrangement = $0 })) {
                ForEach(NoteArrangement.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Button("Show Notes Folder", action: actions.showNotesFolder)
            Section("Safety net") {
                doneRetentionPicker
                backupRow
            }
            Section {
                Button("Export All as Markdown…", action: actions.exportAll)
                    .disabled(model.noteCount == 0)
            }
        }
        .formStyle(.grouped)
    }
}

/// One sticky on a strip of chrome over a stand-in desktop, drawn with the choices as they are now:
/// theme, new sticky colour, text size, loose paper and backdrop.
private struct AppearanceSample: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Changes with every setting, so the sample is drawn again.
    let revision: Int

    var body: some View {
        // The sample follows Sticky colours too, as if it were a sticky of its own.
        let color = StickyColours.shown(saved: Preferences.newColor, id: "settings-sample",
                                        mode: Preferences.stickyColours, one: Preferences.oneColour)
        let lean = Preferences.loosePaper.drawn(NoteLean(offsetX: 0, offsetY: 0, tiltDegrees: Theme.sampleTilt))
        let card = SpreadCard(sample: "A sample sticky\n☑ Colour and size\n☐ Loose paper\n#sample",
                              colorIndex: NoteColor.allCases.firstIndex(of: color) ?? 0, lean: lean)
        ZStack {
            // A stand-in for whatever is behind the spread: a desktop with two windows on it. The glass blurs them
            // as the board blurs the real desktop, so "Clear" and "Frosted" look different here too.
            ZStack {
                LinearGradient(colors: Theme.sampleDesktop, startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { area in
                    ForEach(Array(Theme.sampleWindows.enumerated()), id: \.offset) { _, window in
                        RoundedRectangle(cornerRadius: Theme.sampleWindowRadius, style: .continuous)
                            .fill(Color.white.opacity(Theme.sampleWindowOpacity))
                            .frame(width: window.width * area.size.width, height: window.height * area.size.height)
                            .position(x: window.midX * area.size.width, y: window.midY * area.size.height)
                    }
                }
            }
            // Wider than the sample, so the blur has desktop to draw from at the edges and they stay solid.
            .padding(-2 * Theme.sampleBlur)
            .blur(radius: reduceTransparency ? 0 : Theme.sampleBlur * Theme.backdropBlurOpacity())
            BoardBackdropFill(glass: !reduceTransparency)
            CardContent(card: card, side: Theme.sampleSide, scheme: scheme)
                .background(Paper(colorIndex: card.colorIndex, scheme: scheme, radius: Theme.cardRadius(side: Theme.sampleSide)))
                .rotationEffect(.degrees(card.tilt))
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: card.tilt)
        }
        .frame(height: Theme.sampleHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sample sticky")
    }
}
