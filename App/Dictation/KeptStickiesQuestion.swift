import AppKit
import Observation
import SwiftUI
import ZtickiesCore

/// The question at launch about stickies that were out (visual pass block 5; docs/plans/2026-11-24-keep-on-screen.md,
/// "After a restart"). Same moment, same answers and the same wait as the stock alert it replaces: `ask` returns only
/// when the person has answered. A glass capsule in the listening chip's place on the main display, dropping in from
/// the top. Return is Bring back and Escape is Leave on board, as the alert's default and cancel buttons were.
@MainActor
final class KeptStickiesQuestion {
    let panel: OverlayPanel
    private let model: KeptQuestionModel
    /// The answer, once given: true for Bring back.
    private var result: Bool?
    /// Kept alive while it fades out after an answer.
    private static var leaving: [KeptStickiesQuestion] = []

    init(count: Int, on screen: NSScreen) {
        let line = Self.line(count)
        let size = CGSize(width: KeptQuestionCapsule.width(line: line), height: Theme.keptQuestionHeight)
        let layout = KeptQuestionLayout(screenFrame: screen.frame, topInset: ScreenResolver.topInset(of: screen),
                                        metrics: Theme.listeningMetrics, size: size)
        model = KeptQuestionModel(line: line, layout: layout,
                                  reduced: Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
        // Takes the keyboard for Return and Escape. Nonactivating (`OverlayPanel`), so the app the person was in
        // stays in front and keeps its menus.
        panel = OverlayPanel(frame: layout.window, acceptsKeyboard: true)
        panel.title = "Ztickies Stickies on screen"
        // One level above the spread (`.statusBar`), as the listening window: the question shows over everything.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        // Without `.fullScreenAuxiliary` the question could not show over a full-screen app; without
        // `.canJoinAllSpaces` it would stay on the Space that was active when it was made.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.animationBehavior = .none // The capsule's motion is its own.
        panel.contentView = NSHostingView(rootView: KeptQuestionView(model: model,
                                                                      bringBack: { [weak self] in self?.answer(true) },
                                                                      leave: { [weak self] in self?.answer(false) }))
        panel.onEscape = { [weak self] in self?.answer(false) }
        panel.onKey = { [weak self] event in
            // Return and the keypad's Enter: the default answer.
            guard event.keyCode == 36 || event.keyCode == 76 else { return false }
            self?.answer(true)
            return true
        }
        #if DEBUG
        Self.checkCurrent = self
        #endif
    }

    /// "3 stickies were out on your screen." The count is the notes that still exist.
    static func line(_ count: Int) -> String {
        count == 1 ? "1 sticky was out on your screen." : "\(count) stickies were out on your screen."
    }

    /// Asks and waits for the answer: true for Bring back.
    static func ask(_ count: Int) -> Bool {
        guard let screen = NSScreen.screens.first else { return false }
        let question = KeptStickiesQuestion(count: count, on: screen)
        // The panel takes the keyboard without bringing Ztickies to the front (`OverlayPanel` is nonactivating): the
        // app the person was in stays in front, and has the keyboard again when the capsule goes. Nothing is
        // activated here and nothing needs handing back; the on-screen check proves it (Nov 24).
        question.present()
        let bringBack = question.wait()
        question.dismiss()
        return bringBack
    }

    /// Shows the capsule, dropping in, and tells VoiceOver the line.
    func present() {
        panel.makeKeyAndOrderFront(nil)
        model.shown = true
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: model.line,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The capsule fades out, then the window goes: nothing is left behind.
    func dismiss() {
        if result == nil { result = false }
        model.leaving = true
        panel.ignoresMouseEvents = true
        Self.leaving.append(self)
        let seconds = Motion.seconds(Motion.keptQuestionLeave)
        Task { @MainActor [self] in
            try? await Task.sleep(for: .seconds(seconds))
            panel.orderOut(nil)
            panel.contentView = nil
            Self.leaving.removeAll { $0 === self }
        }
    }

    private func answer(_ bringBack: Bool) {
        guard result == nil else { return }
        result = bringBack
        // The wait wakes only for an event. A click or a key is one; an answer from VoiceOver is not.
        if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(wake, atStart: false)
        }
    }

    /// Waits for the answer, as the alert's modal loop did, with the window left where it is.
    /// `NSApp.runModal(for:)` is not used: it moved this window down, under the menu bar's height, and put it on the
    /// modal level, which is under the board and under a full-screen app (seen in the on-screen check, Nov 24). So
    /// the loop is written out. Clicks and keys go on only to this window; those for any other window of Ztickies
    /// are dropped, as a modal loop drops them. Everything else (the system's own events) goes on as usual.
    private func wait() -> Bool {
        while result == nil {
            guard let event = NSApp.nextEvent(matching: .any, until: .distantFuture, inMode: .modalPanel, dequeue: true)
            else { continue }
            if event.window === panel || !Self.isInput(event) { NSApp.sendEvent(event) }
        }
        return result == true
    }

    /// A click, a key, a scroll or a touch gesture: what a person does to a window.
    private static func isInput(_ event: NSEvent) -> Bool {
        switch event.type {
        case .appKitDefined, .systemDefined, .applicationDefined, .periodic, .cursorUpdate, .mouseEntered, .mouseExited,
             .mouseMoved:
            false
        default:
            true
        }
    }

    #if DEBUG
    /// The Keep on Screen check's view of the question: the last one made, its layout and line, and where each chip
    /// is drawn, in the window's content coordinates (top-left origin, as SwiftUI reports them).
    static var checkCurrent: KeptStickiesQuestion?
    static var checkChipFrames: [String: CGRect] = [:]
    var checkLayout: KeptQuestionLayout { model.layout }
    var checkLine: String { model.line }
    /// The check gives up on a question nobody answered: it ends as Leave on board.
    func checkStop() { answer(false) }

    /// The film shows the capsule without waiting for an answer.
    func filmPresent() {
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        model.shown = true
    }
    #endif
}

@MainActor @Observable
final class KeptQuestionModel {
    let line: String
    let layout: KeptQuestionLayout
    let reduced: Bool
    var shown = false
    var leaving = false

    init(line: String, layout: KeptQuestionLayout, reduced: Bool) {
        self.line = line
        self.layout = layout
        self.reduced = reduced
    }
}

/// The window's view: the capsule at its place, dropping in from above the screen's top on the `lift` spring.
/// Reduce Motion: it fades in where it is.
struct KeptQuestionView: View {
    let model: KeptQuestionModel
    let bringBack: () -> Void
    let leave: () -> Void

    var body: some View {
        let local = model.layout.local
        let window = model.layout.window.size
        let dropped = model.shown || model.reduced
        KeptQuestionCapsule(line: model.line, width: local.width, reduced: model.reduced, bringBack: bringBack,
                            leave: leave)
            .offset(x: local.minX, y: dropped ? local.minY : -local.height)
            .opacity(model.shown && !model.leaving ? 1 : 0)
            .animation(model.reduced ? Motion.linear(Motion.keptQuestionReducedFade) : Motion.spring(Motion.values.lift),
                       value: model.shown)
            .animation(Motion.easeOut(Motion.keptQuestionLeave), value: model.leaving)
            .frame(width: window.width, height: window.height, alignment: .topLeading)
    }
}

/// The capsule: the line, then a quiet "Leave on board" chip and a filled accent "Bring back" chip. Plain chrome
/// under Reduce Transparency (`chromeSurface`).
struct KeptQuestionCapsule: View {
    let line: String
    let width: CGFloat
    let reduced: Bool
    let bringBack: () -> Void
    let leave: () -> Void

    static let leaveTitle = "Leave on board"
    static let bringBackTitle = "Bring back"

    var body: some View {
        HStack(spacing: Theme.keptQuestionSpacing) {
            Text(line)
                .font(.system(size: Theme.keptQuestionFont))
                .foregroundStyle(Theme.listeningInk)
                .lineLimit(1)
                .minimumScaleFactor(Theme.listeningChipMinimumScale)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Theme.reminderChipGap) {
                KeptQuestionChip(title: Self.leaveTitle, accent: false, reduced: reduced, action: leave)
                    .accessibilityHint("Leaves the stickies on the board")
                KeptQuestionChip(title: Self.bringBackTitle, accent: true, reduced: reduced, action: bringBack)
                    .accessibilityHint("Puts the stickies back on your screen")
            }
            .fixedSize()
        }
        .padding(.leading, Theme.keptQuestionInset)
        .padding(.trailing, Theme.keptQuestionEndInset)
        .frame(width: width, height: Theme.keptQuestionHeight)
        // Every layer of the glass is the one true capsule, as its chips are: a continuous corner, or a rounded
        // rectangle, flattened the round ends into a short straight edge (visual pass, design review).
        .chromeSurface(Capsule(style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stickies on screen")
        .accessibilityAddTraits(.isModal)
    }

    /// The capsule's width for this line, measured in AppKit: the line, the two chips and the insets.
    static func width(line: String) -> CGFloat {
        let lineWidth = (line as NSString)
            .size(withAttributes: [.font: NSFont.systemFont(ofSize: Theme.keptQuestionFont)]).width
        let chipFont = NSFont.systemFont(ofSize: Theme.reminderChipFont, weight: .medium)
        let chips = [leaveTitle, bringBackTitle].reduce(CGFloat(0)) { total, word in
            total + ceil((word as NSString).size(withAttributes: [.font: chipFont]).width) + Theme.reminderChipSlack
                + 2 * Theme.reminderChipPadding
        }
        return ceil(Theme.keptQuestionInset + ceil(lineWidth) + Theme.keptQuestionSpacing + chips + Theme.reminderChipGap
                    + Theme.keptQuestionEndInset)
    }
}

/// One answer, drawn as the Delete now confirmation's chips: quiet, or filled with the accent and white words.
private struct KeptQuestionChip: View {
    let title: String
    let accent: Bool
    let reduced: Bool
    let action: () -> Void

    var body: some View {
        let shape = Capsule(style: .circular)
        Button(action: action) {
            Text(title)
                .font(.system(size: Theme.reminderChipFont, weight: .medium))
                .foregroundStyle(accent ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary.opacity(Theme.quietChipLabel)))
                .lineLimit(1)
                .padding(.horizontal, Theme.reminderChipPadding)
                .frame(height: Theme.reminderChipHeight)
                .background(shape.fill(accent ? AnyShapeStyle(Color.accentColor)
                                       : AnyShapeStyle(Color.primary.opacity(Theme.reminderChipFill))))
                .overlay(shape.strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                            lineWidth: Theme.bubbleStrokeWidth))
                .contentShape(shape)
        }
        .buttonStyle(BubblePress(reduced: reduced))
        .fixedSize()
        .accessibilityLabel(title)
        .help(title)
        #if DEBUG
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            KeptStickiesQuestion.checkChipFrames[title] = frame
        }
        #endif
    }
}
