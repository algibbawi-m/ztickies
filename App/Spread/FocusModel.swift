import AppKit
import SwiftUI
import ZtickiesCore

/// Focus (DESIGN.md 8.5): one sheet of paper leaves the card's slot, grows into the editor, and goes back.
/// The card's writing rides on it, growing to the editor's size, and trades places with the live text at the end.
@MainActor @Observable
final class FocusModel {
    let document: EditorDocument
    var card: SpreadCard
    /// The card's slot: where the picture returns to. It can change while editing (pin, a new neighbour).
    var sourceFrame: CGRect
    /// Where the picture starts, when that is not its slot: a new card comes out of the shoe.
    let startFrame: CGRect?
    /// A card made by + in this Focus. Left empty, it is discarded.
    let isNew: Bool
    let visibleArea: CGRect
    let screenSize: CGSize
    let insertionIndex: Int
    let reduced: Bool
    var frame: CGRect
    var angle: Double
    /// The paper is the editor's: its corners, its lifted shadow, and its writing at the editor's size.
    var grown: Bool
    var scrimShown = false
    var liveShown = false
    var snapshotShown = true
    var returning = false
    var barShown = false
    var isAnimating = true
    /// Ctrl-Tab (DESIGN.md 8.5): how far to the side the sticky is drawn, and how much of it shows,
    /// while it arrives after another one, or leaves as that other one's picture.
    var slide: CGFloat = 0
    var stepOpacity: Double = 1
    /// Raised by every jump to the end. The paper and the live text's mask are drawn under it as their
    /// identity, so a jump draws them fresh where they end. Setting `frame` to the target it already has
    /// would leave SwiftUI's spring running, and the paper would trail behind the live text.
    var jump = 0
    @ObservationIgnored var onReturned: (() -> Void)?
    @ObservationIgnored private var run = 0

    /// - arriving: this sticky follows another by Ctrl-Tab. It does not grow out of its slot: it is the
    ///   editor from its first frame, and comes in from this far to the side.
    init(document: EditorDocument, card: SpreadCard, sourceFrame: CGRect, startFrame: CGRect? = nil, isNew: Bool = false,
         visibleArea: CGRect, screenSize: CGSize, insertionIndex: Int, reduced: Bool, arriving: CGFloat? = nil) {
        self.document = document
        self.card = card
        self.sourceFrame = sourceFrame
        self.startFrame = startFrame
        self.isNew = isNew
        self.visibleArea = visibleArea
        self.screenSize = screenSize
        self.insertionIndex = insertionIndex
        self.reduced = reduced
        frame = reduced ? FocusLayout.frame(screenSize: screenSize, visibleArea: visibleArea, contentHeight: 0, metrics: Theme.focusMetrics) : (startFrame ?? sourceFrame)
        angle = reduced ? 0 : card.tilt
        grown = reduced
        if let arriving {
            frame = finalFrame
            angle = 0
            grown = true
            scrimShown = true
            liveShown = true
            snapshotShown = false
            barShown = true
            slide = arriving
            stepOpacity = 0
            arrives = true
        }
    }

    @ObservationIgnored private var arrives = false
    /// The view asks for the opening when it appears. That can come a frame after the first key, so it is
    /// honoured once, and not at all once the sticky has been told to return or has been replaced.
    @ObservationIgnored private var opened = false

    /// With Reduce Motion the paper does not travel; it fades in and out in place with the editor.
    var paperShown: Bool { reduced ? liveShown : true }

    var finalFrame: CGRect {
        FocusLayout.frame(screenSize: screenSize, visibleArea: visibleArea,
                          contentHeight: document.contentHeight, metrics: Theme.focusMetrics)
    }

    /// Where a dictation's drop sits while words go in at the caret (open-board design 5): the centre of the editor's
    /// top edge, in board coordinates. It follows the editor as the words make it taller.
    var dictationDropCentre: CGPoint { CGPoint(x: finalFrame.midX, y: finalFrame.minY) }

    func open() {
        guard !opened else { return }
        opened = true
        #if DEBUG
        EditorCheck.focusStage("motion starts")
        FocusTrace.note("open() called")
        #endif
        run += 1
        let token = run
        let v = Motion.values
        if arrives {
            // In from the side while the last sticky's picture leaves. With Reduce Motion it only fades in.
            let seconds = reduced ? v.reducedStep : v.stepDuration
            withAnimation(Motion.easeOut(seconds)) { slide = 0; stepOpacity = 1 }
            complete(after: seconds, token: token) {
                self.isAnimating = false
                #if DEBUG
                EditorCheck.finishFocusProbe()
                #endif
            }
            return
        }
        if reduced {
            showScrimAndBar(token: token)
            frame = finalFrame
            snapshotShown = false
            withAnimation(Motion.linear(v.reducedFocus)) { liveShown = true }
            complete(after: v.reducedFocus, token: token) {
                self.isAnimating = false
                #if DEBUG
                EditorCheck.finishFocusProbe()
                #endif
            }
            return
        }
        // The paper leaves once the editor is set up in the window. That set-up holds the main thread for
        // a few frames, longer for a long sticky. Inside the flight it froze the paper while the cross-fade's
        // timer ran on, so the live text could show before the paper had arrived.
        flightToken = token
        if editorPrepared {
            fly()
        } else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Motion.focusEditorWait))
                self?.fly()
            }
        }
    }

    @ObservationIgnored private var editorPrepared = false
    /// The opening that waits for the editor; nil once the paper has left.
    @ObservationIgnored private var flightToken: Int?

    /// The live editor is sized in its window and has the keyboard.
    func editorDidPrepare() {
        editorPrepared = true
        fly()
    }

    private func fly() {
        guard let token = flightToken, token == run else { return }
        flightToken = nil
        let v = Motion.values
        #if DEBUG
        EditorCheck.focusStage("paper leaves")
        FocusTrace.note("paper leaves")
        #endif
        showScrimAndBar(token: token)
        withAnimation(Motion.spring(v.focus)) { frame = finalFrame; angle = 0; grown = true }
        complete(after: max(0, v.focus.response - v.focusCrossfade), token: token) {
            #if DEBUG
            EditorCheck.focusStage("crossfade starts")
            EditorCheck.focusStage("crossfade window=\(self.document.textView?.window != nil)")
            EditorCheck.focusGeometry(snapshot: self.frame, editor: self.finalFrame)
            FocusTrace.note("crossfade timer")
            #endif
            withAnimation(Motion.linear(v.focusCrossfade)) { self.liveShown = true; self.snapshotShown = false }
        }
        complete(after: v.focus.response, token: token) {
            self.isAnimating = false
            #if DEBUG
            EditorCheck.finishFocusProbe()
            #endif
        }
    }

    private func showScrimAndBar(token: Int) {
        let v = Motion.values
        withAnimation(Motion.easeOut(v.focusScrimIn)) { scrimShown = true }
        complete(after: v.formatBarDelay, token: token) {
            withAnimation(Motion.easeOut(v.fadeIn)) { self.barShown = true }
        }
    }

    /// Ctrl-Tab took the keyboard to the next sticky. What is left of this one is its picture: the paper
    /// with its writing. It is shown whole first; `slideAway()` then moves it.
    func becomePicture(leavingTo offset: CGFloat) {
        finishNow()
        opened = true
        run += 1
        snapshotShown = true
        pictureOffset = offset
    }

    /// The picture slides to the side and fades (with Reduce Motion: only fades). Called once it is on
    /// screen: a view that arrives already moved has nowhere to move from.
    func slideAway() {
        let v = Motion.values
        withAnimation(Motion.easeIn(reduced ? v.reducedStep : v.stepDuration)) { slide = pictureOffset; stepOpacity = 0 }
    }

    @ObservationIgnored private var pictureOffset: CGFloat = 0

    /// Still on its way into the editor (or in from the side, after Ctrl-Tab).
    var isOpening: Bool { isAnimating && !returning }

    func returnToSlot() {
        if isOpening {
            // Cut short, the opening turns back from where the paper is: no jump to the end first, which
            // would show the whole editor for a frame. The writing it carries stays until the cross-fade below.
            run += 1
            flightToken = nil
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { slide = 0; stepOpacity = 1 }
        } else {
            finishNow()
        }
        opened = true
        returning = true
        isAnimating = true
        run += 1
        let token = run
        let v = Motion.values
        withAnimation(Motion.easeIn(v.focusScrimOut)) { scrimShown = false; barShown = false }
        if reduced {
            withAnimation(Motion.linear(v.reducedFocus)) { liveShown = false }
            complete(after: v.reducedFocus, token: token) { self.finishNow() }
        } else {
            withAnimation(Motion.linear(v.focusCrossfade)) { liveShown = false; snapshotShown = true }
            withAnimation(Motion.spring(v.settle)) { frame = sourceFrame; angle = card.tilt; grown = false }
            complete(after: v.settle.response, token: token) { self.finishNow() }
        }
    }

    func contentDidResize() {
        guard !isAnimating, !returning else { return }
        frame = finalFrame
    }

    func finishNow() {
        guard isAnimating else { return }
        run += 1
        opened = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            jump += 1
            slide = 0
            stepOpacity = 1
            if returning {
                frame = sourceFrame
                if !reduced { angle = card.tilt; grown = false; snapshotShown = true }
                scrimShown = false
                liveShown = false
                barShown = false
                isAnimating = false
            } else {
                frame = finalFrame
                angle = 0
                grown = true
                scrimShown = true
                liveShown = true
                snapshotShown = false
                barShown = true
                isAnimating = false
            }
        }
        #if DEBUG
        EditorCheck.finishFocusProbe()
        #endif
        if returning { onReturned?() }
    }

    private func complete(after seconds: Double, token: Int, _ body: @escaping @MainActor () -> Void) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Motion.seconds(seconds)))
            guard let self, run == token else { return }
            body()
        }
    }
}
