import AppKit
import Observation
import SwiftUI
import ZtickiesCore

/// Passive until a deliberate action opens the native text editor. A margin or footer press is
/// routed by the controller without giving the panel keyboard focus.
@MainActor
final class OutStickyPanel: OverlayPanel {
    enum Mouse { case down, rightDown, dragged, up }

    let id: OutStickies.ID
    /// A press, a drag or a release, with its point in global points.
    var onMouse: ((OutStickies.ID, Mouse, CGPoint, NSEvent) -> Void)?
    /// A scroll or another button on this panel: our own input, not "back to work".
    var onOwnInput: (() -> Void)?

    var editorTakesKeys = false
    override var canBecomeKey: Bool { editorTakesKeys }
    var onResignedEditor: (() -> Void)?
    /// Once the editor is mounted, text presses and dragging go through NSTextView's normal tracking.
    var forwardTextPress: ((NSEvent) -> Bool)?
    var onEditorScroll: (() -> Bool)?
    var consumeTextInput: (() -> Bool)?
    private var nativeTextGesture = false

    override func resignKey() {
        let presentingLink = (firstResponder as? EditorTextView)?.enteringLink == true
        super.resignKey()
        // The native Link sheet temporarily takes key; keep its editor and selection mounted.
        if editorTakesKeys, attachedSheet == nil, !presentingLink { onResignedEditor?() }
    }

    init(id: OutStickies.ID, frame: CGRect) {
        self.id = id
        // The window remains nonactivating when it temporarily borrows keyboard input.
        super.init(frame: frame, acceptsKeyboard: false)
        becomesKeyOnlyIfNeeded = true // A passive paper press must leave the previous app typing.
    }

    /// Key equivalents reach the panel before the normal responder chain. An input method gets
    /// the first Escape while composing, in both key-equivalent and raw key-down delivery.
    func offerEscapeToInputMethod(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53, let text = firstResponder as? EditorTextView, text.hasMarkedText() else { return false }
        if text.inputContext?.handleEvent(event) != true {
            text.inputContext?.discardMarkedText()
            text.unmarkText()
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, let text = firstResponder as? EditorTextView, text.hasMarkedText() {
            if onSessionInput?(event) == true { return true }
            return offerEscapeToInputMethod(event)
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            if consumeTextInput?() == true { nativeTextGesture = false; return }
        default: break
        }
        switch event.type {
        case .leftMouseDown:
            nativeTextGesture = forwardTextPress?(event) == true
            if nativeTextGesture { super.sendEvent(event) }
            else { onMouse?(id, .down, convertPoint(toScreen: event.locationInWindow), event) }
        case .rightMouseDown:
            if forwardTextPress?(event) == true { super.sendEvent(event) }
            else { onMouse?(id, .rightDown, convertPoint(toScreen: event.locationInWindow), event) }
        case .leftMouseDragged:
            if nativeTextGesture { super.sendEvent(event); return }
            // The panel moves under the pointer, so a point in the window would slide with it.
            onMouse?(id, .dragged, NSEvent.mouseLocation, event)
        case .leftMouseUp:
            if nativeTextGesture { nativeTextGesture = false; super.sendEvent(event); return }
            onMouse?(id, .up, NSEvent.mouseLocation, event)
        case .scrollWheel:
            onOwnInput?()
            if onEditorScroll?() == true { super.sendEvent(event) }
        case .otherMouseDown:
            onOwnInput?()
            super.sendEvent(event)
        case .keyDown where firstResponder is EditorTextView && event.modifierFlags.contains(.command):
            // These events may come straight to the borrowed keyboard rather than through the app's menu.
            if !performKeyEquivalent(with: event) { super.sendEvent(event) }
        default:
            super.sendEvent(event)
        }
    }
}

/// One out sticky's panel and its view (docs/plans/2026-11-18-sticky-stays-step-1.md, task 10). Made when the
/// hold starts, at the sticky's birth place, sized for the tallest paper so it never resizes; only its place
/// changes. The layout inside it stays as it was at birth: a move shifts the whole panel.
@MainActor
final class OutStickyWindowController {
    /// What a press lands on.
    enum Part { case drop, putAway, undoAddition, done, toast, paper, formatBar }

    let panel: OutStickyPanel
    let model: OutStickyModel
    private let hosting: NSHostingView<OutStickyView>
    /// The panel's content view: a plain view holding `hosting`. With the flipped hosting view as the content view,
    /// `cacheDisplay` draws the shadow above the paper in `picture()` (the stills, Nov 18).
    private let container: NSView
    private var editorScroll: NSScrollView?
    private var formatBar: OverlayPanel?
    private var formatBarSize = CGSize.zero
    private var editingArea: CGRect?
    var onFormatAction: ((CardAction) -> Void)?
    private(set) var document: EditorDocument?
    private var firstPressAnchor: Int?
    private let birthFrame: CGRect
    private let birthPlacement: OutStickyGeometry.Placement
    private let birthVisible: CGRect
    private(set) var onActiveSpace = true
    /// The paper's height or VoiceOver's focus changed in the view.
    var onChange: (() -> Void)?
    #if DEBUG
    /// While the film runs: the panel is drawn but transparent, the editor opens without taking the keyboard, and
    /// the format bar is drawn but transparent.
    var filming = false {
        didSet { if filming { panel.alphaValue = 0 } }
    }
    #endif

    init(model: OutStickyModel, actions: OutStickyView.Actions, visible: CGRect,
         scope: OutStickies.SpaceScope = .allSpaces) {
        self.model = model
        birthPlacement = model.placement
        birthVisible = visible
        birthFrame = OutStickyGeometry.windowFrame(model.placement, visible: visible, metrics: Theme.outStickyMetrics)
        panel = OutStickyPanel(id: model.id, frame: birthFrame)
        panel.title = "Ztickies Sticky"
        // `.none`: without it AppKit plays its own open and close animation at each order in and out, on a
        // dispatch thread of its own. The sticky's motion is ours (the flights), and while the display sleeps
        // those animations never end: each keeps its thread until the app has none left for the speech model
        // (the dictation check, Nov 18).
        panel.animationBehavior = .none
        // At birth every click passes through to the app underneath; the controller lets clicks in over the
        // paper, the drop and the foot only, as the pointer monitor reports the pointer there (design 5.7).
        panel.ignoresMouseEvents = true
        hosting = NSHostingView(rootView: OutStickyView(model: model, actions: actions))
        container = NSView(frame: CGRect(origin: .zero, size: birthFrame.size))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        follow(scope: scope)
        follow(dictating: model.phase == .dictating)
        relayout()
        // A new line: the layout follows in the same update, so the paper steps with the words (Reduce Motion
        // included) and never lags a turn behind them.
        model.onPaperHeight = { [weak self] in
            guard let self else { return }
            relayout()
            onChange?()
        }
        watch()
    }

    /// While dictating, one level above the spread (`.statusBar`), so the drop shows over an open board. After the
    /// save, `.floating` (planner's call 13): over the other apps' windows, under the menu bar and an open board.
    func follow(dictating: Bool) {
        let level = dictating ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) : .floating
        if panel.level != level { panel.level = level }
    }

    static func collectionBehavior(for scope: OutStickies.SpaceScope) -> NSWindow.CollectionBehavior {
        // Without `.ignoresCycle`, Command-` could cycle onto the sticky.
        // Without `.fullScreenAuxiliary`, the sticky cannot sit next to a full-screen app.
        let local: NSWindow.CollectionBehavior = [.ignoresCycle, .fullScreenAuxiliary]
        // Before it is kept, `.canJoinAllSpaces` lets dictation appear over the app in front and
        // `.stationary` prevents the paper sliding with the desktop during a Space switch.
        return scope == .oneSpace ? local : local.union([.canJoinAllSpaces, .stationary])
    }

    func follow(scope: OutStickies.SpaceScope) {
        let behavior = Self.collectionBehavior(for: scope)
        if panel.collectionBehavior != behavior {
            panel.collectionBehavior = behavior
            refreshActiveSpace()
        }
    }

    func refreshActiveSpace() {
        onActiveSpace = panel.collectionBehavior.contains(.canJoinAllSpaces) || panel.isOnActiveSpace
    }

    func show() {
        panel.orderFrontRegardless()
        refreshActiveSpace()
    }

    func close() {
        hideFormatBar()
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
    }

    // MARK: Layout

    /// The paper, drop, foot, hint and toast, in the panel's own points. The foot shows while pointed at.
    func relayout() {
        var layoutPlacement = birthPlacement
        if let editingArea {
            // A note can be dragged down after birth. Limit the live editor to the actual room so
            // the format bar and the paper remain reachable at the edge of the display.
            let room = placement.grows == .down
                ? placement.edgeY - editingArea.minY - Theme.outMargin
                : editingArea.maxY - Theme.outMargin - placement.edgeY + Theme.outFootHeight
            layoutPlacement.maxHeight = min(layoutPlacement.maxHeight, max(0, room))
        }
        let layout = OutStickyLayout(placement: layoutPlacement, paperHeight: model.paperHeight, foot: model.showsFoot,
                                     showsUndo: model.showsAdditionUndo,
                                     window: birthFrame, visible: birthVisible,
                                     rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft)
        if model.layout != layout { model.layout = layout }
        if let editorScroll {
            let frame = panel.convertFromScreen(global(textRect))
            if frame != editorScroll.frame { editorScroll.frame = frame }
        }
        placeFormatBar()
    }

    /// The birth placement, moved with the panel.
    var placement: OutStickyGeometry.Placement {
        var placement = birthPlacement
        placement.centreX += panel.frame.minX - birthFrame.minX
        placement.edgeY += panel.frame.minY - birthFrame.minY
        return placement
    }

    /// The paper with its foot, in global points: what a put-down keeps inside the screen.
    var paperWithFoot: CGRect {
        OutStickyGeometry.paperFrame(placement, height: model.paperHeight, foot: true, metrics: Theme.outStickyMetrics)
    }

    /// A rectangle of the layout in global points (y up).
    func global(_ rect: CGRect) -> CGRect {
        let frame = panel.frame
        return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A global point in the panel's own points (top-left origin).
    func local(_ point: CGPoint) -> CGPoint {
        let frame = panel.frame
        return CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
    }

    // MARK: Hit-testing

    /// The SwiftUI paper rotates about its top and lifts around the group centre. Resolve
    /// the press in that paper's coordinates before deciding between words, margin and foot.
    private var paperTransform: CGAffineTransform {
        guard model.phase == .fresh || model.phase == .staying else { return .identity }
        let reduced = Motion.isReduced(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let group = model.layout.paper.union(model.layout.drop)
        let top = model.layout.paper.minY
        let scale = model.restingScale(reduced: reduced)
        return CGAffineTransform(translationX: group.midX, y: group.midY + model.rise(reduced: reduced))
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: 0, y: top - group.midY)
            .rotated(by: model.shownTilt * .pi / 180)
            .translatedBy(x: -group.midX, y: -top)
    }

    private func paperPoint(_ point: CGPoint) -> CGPoint {
        local(point).applying(paperTransform.inverted())
    }

    private var dropTakesClicks: Bool {
        if model.listens { return model.dropLanded && model.session?.dropCancels == true && !model.cancelling }
        switch model.phase {
        case .fresh: return true
        default: return false
        }
    }

    /// What a press at `point` (global) lands on, or nil: it is not on this sticky.
    func part(at point: CGPoint) -> Part? {
        if formatBarFrame?.contains(point) == true { return .formatBar }
        let q = paperPoint(point)
        let layout = model.layout
        switch model.phase {
        case .dictating:
            return dropTakesClicks && layout.drop.contains(q) ? .drop : nil
        case .done:
            return layout.toast.contains(q) ? .toast : nil
        case .goingUp:
            return nil
        case .fresh, .staying, .carried:
            if dropTakesClicks, layout.drop.contains(q) { return .drop }
            if model.showsFoot {
                if model.showsAdditionUndo, layout.undo.contains(q) { return .undoAddition }
                if layout.done.contains(q) { return .done }
                if layout.putAway.contains(q) { return .putAway }
            }
            return layout.paper.contains(q) ? .paper : nil
        }
    }

    /// Where the pointer monitor should report the pointer: the places that take clicks, in global points.
    var hitBounds: CGRect? {
        let layout = model.layout
        switch model.phase {
        case .dictating: return dropTakesClicks ? global(layout.drop) : nil
        case .fresh: return global(layout.paper.union(layout.drop).applying(paperTransform)).union(formatBarFrame ?? .null)
        case .staying, .carried:
            let paper = global((dropTakesClicks ? layout.paper.union(layout.drop) : layout.paper).applying(paperTransform))
            return paper.union(formatBarFrame ?? .null)
        case .done: return global(layout.toast)
        case .goingUp: return nil
        }
    }

    /// Where a press at `point` (global) holds the sticky, as a share of the paper and its drop: the swing turns
    /// about it.
    func grab(at point: CGPoint) -> UnitPoint {
        let q = local(point)
        let group = model.layout.paper.union(model.layout.drop)
        guard group.width > 0, group.height > 0 else { return .center }
        return UnitPoint(x: (q.x - group.minX) / group.width, y: (q.y - group.minY) / group.height)
    }

    /// Words occupy the inside of the paper, above its foot; the padding remains a drag handle.
    var textRect: CGRect {
        var body = model.layout.paper
        body.size.height = min(body.height, model.paperHeight)
        return body.insetBy(dx: Theme.outPadding, dy: Theme.outPadding)
    }

    func isText(at point: CGPoint) -> Bool {
        part(at: point) == .paper && textRect.contains(paperPoint(point))
    }

    /// Capture the insertion point in the smaller preview; the real editor may wrap the same text differently.
    func previewInsertion(at point: CGPoint) -> Int {
        let font = Theme.outPreviewFont
        let para = NSMutableParagraphStyle()
        para.lineSpacing = max(0, Theme.outLine - Theme.naturalLineHeight(Theme.outFont))
        let storage = NSTextStorage(string: model.text, attributes: [.font: font, .paragraphStyle: para])
        guard storage.length > 0 else { return 0 }
        let container = NSTextContainer(size: CGSize(width: textRect.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        // The preview shows the last thirteen lines when the note overflows.
        let clipped = max(0, layout.usedRect(for: container).height - textRect.height)
        let p = paperPoint(point)
        return layout.characterIndex(for: CGPoint(x: p.x - textRect.minX, y: p.y - textRect.minY + clipped),
                                     in: container, fractionOfDistanceBetweenInsertionPoints: nil)
    }

    func openEditor(_ document: EditorDocument, insertion: Int) {
        self.document = document
        model.isEditing = true
        editingArea = panel.screen?.visibleFrame ?? birthVisible
        relayout()
        let dark = hosting.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let (scroll, text) = NoteEditor.native(document: document, dark: dark, viewportSize: textRect.size, padding: 0)
        text.preparedForWindow = true
        editorScroll = scroll
        container.addSubview(scroll)
        relayout()
        text.onHeight = { [weak self, weak document] height in
            guard let self, let document, self.document === document else { return }
            let lines = min(CGFloat(Theme.outLines), max(1, ceil(height / Theme.outLine)))
            model.paperHeight = lines * Theme.outLine + 2 * Theme.outPadding
        }
        text.sizeToFit()
        text.measureContent()
        panel.editorTakesKeys = true
        #if DEBUG
        if filming {
            panel.orderFrontRegardless()
        } else {
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(text)
        }
        #else
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
        #endif
        let range = NSRange(location: min(insertion, text.string.utf16.count), length: 0)
        text.setSelectedRange(range)
        text.scrollRangeToVisible(range)
        firstPressAnchor = range.location
        text.publishFormat()
        showFormatBar()
    }

    /// A failed save can leave its editor mounted after it yields the keyboard.
    func placeCaretInEditor(at point: CGPoint) {
        guard let editor = document?.textView else { return }
        let p = editor.convert(panel.convertPoint(fromScreen: point), from: nil)
        let index = min(editor.string.utf16.count, editor.characterIndexForInsertion(at: p))
        editor.setSelectedRange(NSRange(location: index, length: 0))
        firstPressAnchor = index
    }

    /// The initiating press selected a character of the preview before its text reflowed. Its drag
    /// extends from that original anchor. Subsequent presses use native NSTextView selection.
    func extendFirstSelection(to point: CGPoint) -> Bool {
        guard let anchor = firstPressAnchor, let editor = document?.textView else { return false }
        let p = editor.convert(panel.convertPoint(fromScreen: point), from: nil)
        let index = min(editor.string.utf16.count, editor.characterIndexForInsertion(at: p))
        let range = NSRange(location: min(anchor, index), length: abs(anchor - index))
        editor.setSelectedRange(range)
        editor.scrollRangeToVisible(NSRange(location: index, length: 0))
        return true
    }

    func releaseFirstSelection() { firstPressAnchor = nil }

    /// Relinquish just the borrowed keyboard. An in-flight save may still need the view.
    /// Ordering forward without activation leaves the app chosen by the outside click in place.
    func yieldEditorKeyboard() {
        hideFormatBar()
        panel.editorTakesKeys = false
        // AppKit releases key status during a Space change. Reordering an off-Space panel can move it.
        if panel.isKeyWindow && panel.isOnActiveSpace {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    func closeEditor(yieldKeyboard: Bool) {
        guard let document, let scroll = editorScroll else { return }
        hideFormatBar()
        panel.editorTakesKeys = false
        firstPressAnchor = nil
        if let text = document.textView { text.onChange = nil; text.onHeight = nil; text.onFormat = nil }
        document.textView = nil
        scroll.removeFromSuperview()
        editorScroll = nil
        self.document = nil
        editingArea = nil
        model.isEditing = false
        model.unsavedAfterLeaving = false
        model.paperHeight = model.previewHeight
        relayout()
        // Reshowing a non-key panel gives the prior app its keyboard back and keeps the sticky out.
        if yieldKeyboard { yieldEditorKeyboard() }
    }

    /// The board's capsule is wider than the floating paper. Its child panel keeps the paper's original
    /// size and moves with it, while the text view remains in the parent's responder chain. The panel is larger
    /// than the capsule by `Theme.formatBarRoom` on each side: a panel of the capsule's exact size cut the
    /// capsule's shadow and soft edge off in a hard rectangle. The room takes no click (`formatBarTakesClicks`).
    func showFormatBar() {
        guard formatBar == nil, let document else { return }
        let bar = OverlayPanel(frame: .zero, acceptsKeyboard: false)
        bar.ignoresMouseEvents = true // Until the pointer is on the capsule itself.
        #if DEBUG
        if filming { bar.alphaValue = 0 }
        #endif
        bar.title = "Format bar"
        bar.level = panel.level // The child must stay with the floating note below an open board.
        bar.collectionBehavior = panel.collectionBehavior // The child belongs to the sticky's Space.
        bar.animationBehavior = .none // Showing controls must not introduce another window animation.
        bar.onInput = { [weak panel] event in
            if event.type != .keyDown { panel?.onOwnInput?() }
        }
        bar.onSessionInput = { [weak panel] _ in
            panel?.attachedSheet != nil || panel?.consumeTextInput?() == true
        }
        let host = NSHostingView(rootView: FormatBar(document: document) { [weak self] in self?.onFormatAction?($0) }
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self, weak bar] size in
                guard let self, let bar, formatBar === bar, formatBarSize != size else { return }
                formatBarSize = size
                placeFormatBar()
                onChange?()
            }
            .padding(Theme.formatBarRoom))
        bar.contentView = host
        formatBar = bar
        let fitting = host.fittingSize
        formatBarSize = CGSize(width: fitting.width - 2 * Theme.formatBarRoom,
                               height: fitting.height - 2 * Theme.formatBarRoom)
        placeFormatBar()
        panel.addChildWindow(bar, ordered: .above)
        bar.orderFrontRegardless()
        onChange?()
    }

    func hideFormatBar() {
        guard let bar = formatBar else { return }
        formatBar = nil
        panel.removeChildWindow(bar)
        bar.orderOut(nil)
        onChange?()
    }

    private func placeFormatBar() {
        guard let bar = formatBar, let editingArea else { return }
        let paper = global(model.layout.paper)
        let width = formatBarSize.width
        let height = formatBarSize.height
        let left = editingArea.minX + Theme.outMargin
        let right = max(left, editingArea.maxX - Theme.outMargin - width)
        let bottom = editingArea.minY + Theme.outMargin
        let top = max(bottom, editingArea.maxY - Theme.outMargin - height)
        let below = paper.minY - Theme.formatBarOffset - height
        let above = paper.maxY + Theme.formatBarOffset
        let x = min(max(paper.midX - width / 2, left), right)
        let y = min(max(below >= bottom ? below : above, bottom), top)
        let frame = CGRect(x: x, y: y, width: width, height: height)
            .insetBy(dx: -Theme.formatBarRoom, dy: -Theme.formatBarRoom)
        if bar.frame != frame { bar.setFrame(frame, display: true) }
    }

    /// The capsule itself, in global points: its panel without the room for its shadow.
    var formatBarFrame: CGRect? {
        formatBar.map { $0.frame.insetBy(dx: Theme.formatBarRoom, dy: Theme.formatBarRoom) }
    }

    /// The bar's panel takes clicks only while the pointer is on the capsule, as the paper's panel does: a click
    /// on the room around it goes to whatever is behind. A press that began on the capsule keeps its release.
    func formatBarTakesClicks(_ takes: Bool) {
        guard let bar = formatBar, takes || NSEvent.pressedMouseButtons == 0 else { return }
        #if DEBUG
        if filming { return }
        #endif
        if bar.ignoresMouseEvents == takes { bar.ignoresMouseEvents = !takes }
    }

    #if DEBUG
    var checkFormatBar: NSPanel? { formatBar }
    #endif

    // MARK: Moving

    func move(to origin: CGPoint) {
        panel.setFrameOrigin(origin)
    }

    /// The panel slides by `delta` over `duration`, or jumps there with no duration (Reduce Motion).
    func slide(by delta: CGVector, duration: TimeInterval?, completion: @escaping @MainActor () -> Void) {
        let target = panel.frame.offsetBy(dx: delta.dx, dy: delta.dy)
        guard let duration, duration > 0 else {
            panel.setFrame(target, display: true)
            completion()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            panel.animator().setFrame(target, display: true)
        } completionHandler: {
            MainActor.assumeIsolated { completion() }
        }
    }

    /// What the panel and VoiceOver can ask of the view.
    var actions: OutStickyView.Actions { hosting.rootView.actions }

    // MARK: The picture for the flight up

    /// The panel's view as it is drawn now, tilt and shadow included.
    func picture() -> NSImage? {
        let bounds = container.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = container.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        container.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: Watching the view

    /// The view reports VoiceOver's focus; the layout and the controller follow. The paper's height is followed
    /// at once by `onPaperHeight`.
    private func watch() {
        withObservationTracking {
            _ = model.voiceOverFocused
        } onChange: { [weak self] in
            // Called before the change; the new values are read on the next turn.
            Task { @MainActor in
                guard let self else { return }
                self.relayout()
                self.onChange?()
                self.watch()
            }
        }
    }
}
