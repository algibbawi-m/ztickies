import AppKit
import SwiftUI
import ZtickiesCore

// Visual pass block 5: tear-off and Keep on Screen. A sticky kept on screen leaves the board as paper: its card's
// picture goes from under the pointer (a tear-off) or from its place (the card's menu) to the floating sticky's
// paper, changing size and corner radius on the way, and the card left on the board becomes a ghost of itself.
// The floating sticky's window is under the board (`.floating`, under the spread's `.statusBar`), so the picture
// stands in for it while the board is open and fades with the backdrop when the board closes, as the real paper
// comes out from under the glass. The model's state changes at once (the card, `notesOut`, the floating sticky):
// only pictures move.

/// Where a kept sticky's picture starts: the card as it is drawn now, in the spread window's top-left coordinates.
struct KeepRequest {
    let card: SpreadCard
    let side: CGFloat
    /// The middle of the card as drawn: in its tilt, swung about the point it hangs from, and grown while lifted.
    let centre: CGPoint
    let rotation: Double
    let scale: CGFloat
    /// Let go over the glass: the quicker change, on `keptPaperTear`. False: from the card's menu.
    let tearOff: Bool
    let showsPutAway: Bool
}

/// One kept sticky's picture on the board.
struct KeptPaper: Identifiable, Equatable {
    let run: Int
    let card: SpreadCard
    let side: CGFloat
    let fromCentre: CGPoint
    let fromRotation: Double
    let fromScale: CGFloat
    let tearOff: Bool
    let showsPutAway: Bool
    /// The floating paper, in the spread window's coordinates, its tilt and its words.
    var paper: CGRect
    var tilt: Double
    var text: String
    let reduced: Bool
    /// The paper is on no part of this window: the picture only fades where it is.
    let skipped: Bool
    /// A click or key ended the change: drawn at its end, with no motion.
    var settled = false
    /// The change has played to its end by itself: a later click has nothing to finish.
    var arrived = false

    /// The view is made again, at its end, when a click or key settles it.
    var id: String { "\(run)\(settled ? "-settled" : "")" }

    var frameWithFoot: CGRect {
        guard showsPutAway else { return paper }
        return CGRect(x: paper.minX, y: paper.minY, width: paper.width, height: paper.height + Theme.outFootHeight)
    }

    static func == (a: KeptPaper, b: KeptPaper) -> Bool {
        a.run == b.run && a.paper == b.paper && a.tilt == b.tilt && a.text == b.text
            && a.settled == b.settled && a.arrived == b.arrived
    }
}

extension SpreadModel {
    /// Keep on Screen is about to place the floating paper of the card at `index`: its picture starts as the card is
    /// drawn now, carried or in its place.
    func requestKeptPaper(index: Int, showsPutAway: Bool) {
        guard cards.indices.contains(index) else { return }
        let card = cards[index]
        placedKeep = nil
        if let drag, drag.cardID == card.id {
            // Carried: the card turns by its tilt and its swing about the pointer it hangs from, then grows about its
            // own middle (`CardFlight`).
            let middle = CGPoint(x: carriedCentre.x, y: carriedCentre.y - scrollOffset)
            let swung = KeptPaperGeometry.turned(middle, about: carry.pointer, degrees: carry.swing)
            let scale = reduced ? 1 : Theme.carriedScale * (tearOffReady ? Theme.tearOffLiftScale : 1)
            keepRequest = KeepRequest(card: card, side: layout.side,
                                      centre: CGPoint(x: middle.x + (swung.x - middle.x) * scale,
                                                      y: middle.y + (swung.y - middle.y) * scale),
                                      rotation: card.tilt + carry.swing, scale: scale, tearOff: true, showsPutAway: false)
            return
        }
        let place = self.place(of: index)
        guard layout.slots.indices.contains(place) else { return }
        var centre = card.lean.center(in: layout.slots[place])
        centre.y -= scrollOffset
        // The menu was opened on the card under the pointer: it starts from its hover lift.
        let lifted = mark(of: card.id).hovered && !reduced
        if lifted { centre.y -= Theme.hoverRise }
        keepRequest = KeepRequest(card: card, side: layout.side, centre: centre, rotation: card.tilt,
                                  scale: lifted ? Theme.hoverScale : 1, tearOff: false, showsPutAway: showsPutAway)
    }

    /// The floating paper of `cardID` is at `frame` (the spread window's coordinates). Meets a waiting request with
    /// a new picture; otherwise moves a picture already standing in for it (the paper measured its words).
    /// `visible`: the frame is on this window's screen.
    func keptPaperPlaced(_ cardID: String, frame: CGRect, tilt: Double, text: String, visible: Bool) {
        if let request = keepRequest, request.card.id == cardID {
            keepRequest = nil
            placedKeep = cardID
            keptPaperRun += 1
            let run = keptPaperRun
            let paper = KeptPaper(run: run, card: request.card, side: request.side, fromCentre: request.centre,
                                  fromRotation: request.rotation, fromScale: request.scale, tearOff: request.tearOff,
                                  showsPutAway: request.showsPutAway,
                                  paper: frame, tilt: tilt, text: text, reduced: reduced, skipped: !visible)
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                keptPapers.removeAll { $0.card.id == cardID }
                keptPapers.append(paper)
            }
            let spring = request.tearOff ? Motion.keptPaperTear : Motion.keptPaperMenu
            let seconds = Motion.seconds(reduced || !visible ? Motion.keptPaperReducedFade : spring.response * 1.5)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, let index = keptPapers.firstIndex(where: { $0.run == run }) else { return }
                // At its end already: only the record changes, so a later click has nothing to finish.
                keptPapers[index].arrived = true
            }
            return
        }
        guard let index = keptPapers.firstIndex(where: { $0.card.id == cardID }) else { return }
        if keptPapers[index].paper != frame { keptPapers[index].paper = frame }
        if keptPapers[index].tilt != tilt { keptPapers[index].tilt = tilt }
        if keptPapers[index].text != text { keptPapers[index].text = text }
    }

    /// A click or key during a change: every picture is at its end at once.
    func finishKeptPapers() {
        guard keptPapers.contains(where: { !$0.settled && !$0.arrived }) else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            for index in keptPapers.indices where !keptPapers[index].arrived { keptPapers[index].settled = true }
        }
    }
}

/// A kept sticky's picture: the card's own face, giving way to the floating paper's face (the paper, and its words as
/// the floating sticky sets them) while its frame, corner radius, turn and size change into the paper's. Reduce
/// Motion, or a paper on no part of this window: the card's picture fades out where it was while the paper fades in
/// at its place. The pinned paper's Put away button acts on the real sticky under the board.
struct KeptPaperView: View {
    @Environment(\.colorScheme) private var scheme
    let paper: KeptPaper
    /// The words the paper shows now: the card's, when it is still on this board.
    let text: String
    /// The board's backdrop: the picture fades with it when the board closes.
    let shown: Bool
    let scale: CGFloat
    let putAway: () -> Void
    @State private var arrived: Bool

    init(paper: KeptPaper, text: String, shown: Bool, scale: CGFloat, putAway: @escaping () -> Void) {
        self.paper = paper
        self.text = text
        self.shown = shown
        self.scale = scale
        self.putAway = putAway
        _arrived = State(initialValue: paper.settled)
    }

    var body: some View {
        let travels = !paper.reduced && !paper.skipped
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if travels {
                    changing
                } else {
                    if !paper.skipped {
                        face(size: paper.frameWithFoot.size, radius: paperRadius, lifted: false)
                            .rotationEffect(.degrees(paper.tilt))
                            .position(KeptPaperGeometry.hangingCentre(paper.frameWithFoot, degrees: paper.tilt))
                            .opacity(arrived ? 1 : 0)
                    }
                    cardPicture(width: paper.side)
                        .rotationEffect(.degrees(paper.fromRotation))
                        .scaleEffect(paper.fromScale)
                        .position(paper.fromCentre)
                        .opacity(arrived ? 0 : 1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            if paper.showsPutAway && !paper.skipped && (paper.arrived || paper.settled) && shown {
                putAwayButton
            }
        }
        .animation(travels ? nil : Motion.linear(Motion.keptPaperReducedFade), value: arrived)
        .opacity(shown ? 1 : 0)
        .transition(.identity)
        .onAppear { if !arrived { arrived = true } }
    }

    /// The picture on its way: the frame, the corner and the turn change on one spring; the card's face fades out,
    /// then the paper's words fade in.
    private var changing: some View {
        let spring = Motion.spring(paper.tearOff ? Motion.keptPaperTear : Motion.keptPaperMenu)
        let size = arrived ? paper.frameWithFoot.size : CGSize(width: paper.side, height: paper.side)
        let radius = arrived ? paperRadius : Theme.cardRadius(side: paper.side)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // Visual pass, design review: the two faces never show their words together. The card's face fades out
        // first, over bare paper; only then do the paper's words fade in.
        let faceOut = paper.tearOff ? Motion.keptPaperFaceOut : Motion.keptPaperMenuFaceOut
        let faceIn = paper.tearOff ? Motion.keptPaperFaceIn : Motion.keptPaperMenuFaceIn
        return face(size: size, radius: radius, lifted: !arrived, words: arrived,
                    wordsFade: Motion.linear(faceIn).delay(Motion.seconds(faceOut)))
            .overlay(alignment: .topLeading) {
                cardPicture(width: size.width)
                    .padding(-Theme.snapshotMargin * size.width / max(1, paper.side))
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .clipShape(shape)
                    .opacity(arrived ? 0 : 1)
                    .animation(Motion.linear(faceOut), value: arrived)
            }
            .rotationEffect(.degrees(arrived ? paper.tilt : paper.fromRotation))
            .scaleEffect(arrived ? 1 : paper.fromScale)
            .position(arrived ? KeptPaperGeometry.hangingCentre(paper.frameWithFoot, degrees: paper.tilt) : paper.fromCentre)
            .animation(spring, value: arrived)
            // The paper measured its words a moment later: the picture follows it on the same spring.
            .animation(spring, value: paper.paper)
    }

    /// The floating paper's corner, from its height.
    private var paperRadius: CGFloat {
        OutStickyGeometry.radius(height: paper.frameWithFoot.height, metrics: Theme.outStickyMetrics)
    }

    private var putAwayButton: some View {
        let frame = paper.frameWithFoot
        return Button(action: putAway) {
            StickyScreenFootLabel(title: "Put away", symbol: Theme.outFootPutAwayGlyph)
                .frame(height: Theme.outFootHeight)
                .modifier(StickyButtonHighlight(ink: Theme.ink(scheme)))
                .padding(.horizontal, Theme.outPadding - Theme.stickyButtonTextInset)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Put away")
        .accessibilityHint(paper.card.title)
        .frame(width: frame.width, height: frame.height, alignment: .bottomLeading)
        .rotationEffect(.degrees(paper.tilt))
        .position(KeptPaperGeometry.hangingCentre(frame, degrees: paper.tilt))
    }

    /// The card's picture, at `width` for its paper, with its baked shadow round it.
    private func cardPicture(width: CGFloat) -> some View {
        let grown = (paper.side + 2 * Theme.snapshotMargin) * width / max(1, paper.side)
        return Image(nsImage: CardSnapshot.image(paper.card, side: paper.side, scheme: scheme, scale: scale))
            .resizable()
            .frame(width: grown, height: grown)
    }

    /// The floating sticky's face: its paper and its words, set as the floating sticky sets them, at the paper's own
    /// width so they do not reflow while the frame changes. `words`: the words show; they come and go on `wordsFade`.
    private func face(size: CGSize, radius: CGFloat, lifted: Bool, words: Bool = true,
                      wordsFade: Animation? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack(alignment: .topLeading) {
            OutStickyText(confirmed: text, provisional: "", scheme: scheme)
                .padding(Theme.outPadding)
                .frame(width: paper.paper.width, height: paper.paper.height, alignment: .top)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: Theme.footerFade)
                    }
                }
                .opacity(words ? 1 : 0)
                .animation(wordsFade, value: words)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
        .background(Paper(colorIndex: paper.card.colorIndex, scheme: scheme, radius: radius, lifted: lifted))
    }
}
