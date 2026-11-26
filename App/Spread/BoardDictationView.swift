import SwiftUI
import ZtickiesCore

// A dictation on the open board (docs/plans/2026-11-18-open-board-pointer.md 2 to 4; plan R6, R7, R9). These are
// the builder's placeholders at the design's sizes and places: the drop is `ListeningDrop` at `Theme.boardDrop`,
// the hanging paper a plain rounded rectangle in the sticky's colour, and every change a plain fade on a `Motion`
// value. The look and motion are the look pass's. Every part is in the view tree only while it is shown: a glass
// shape is never hidden by opacity alone (docs/NEXT-SESSION.md 5).

/// The session's layer over the board: the drop and, on the glass, the hanging paper. Board coordinates, upright,
/// above the cards and the toolbar and under the toast (plan R6). It takes no click: the board's input goes to the
/// session first (R8).
struct BoardDictationLayer: View {
    @Environment(\.colorScheme) private var scheme
    let model: SpreadModel
    let dictation: BoardDictationModel

    var body: some View {
        let reduced = model.reduced
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if dictation.paperShown, let paper = dictation.paper {
                    HangingPaper(dictation: dictation, geometry: paper, side: model.layout.side, scheme: scheme)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(paperFade(reduced: reduced), value: dictation.paperShown)
            ZStack(alignment: .topLeading) {
                if dictation.dropShown, let centre = dictation.dropCenter {
                    let session = dictation.session
                    ListeningDrop(loudness: session?.loudness ?? 0, heardSound: session?.heardSound ?? false,
                                  secondsLeft: dictation.ticked ? nil : session?.secondsLeft,
                                  processing: session?.processing == true,
                                  // Saved: the bars become a tick, and it stays while the drop shrinks away.
                                  kept: dictation.ticked, reduced: reduced, size: Theme.boardDrop,
                                  barWidth: Theme.outBarWidth, barGap: Theme.outBarGap, restHeights: Theme.outBarRest,
                                  topHeight: Theme.outBarHigh, glyphSize: Theme.outGlyphSize,
                                  glyphWeight: Theme.outGlyphWeight, ringInset: Theme.outRingInset,
                                  ringWidth: Theme.outRingWidth)
                        .position(centre)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(dropFade(reduced: reduced), value: dictation.dropShown)
        }
        .frame(width: model.screenSize.width, height: model.screenSize.height, alignment: .topLeading)
        .allowsHitTesting(false)
        // The session's announcements are the dictation controller's (plan R20).
        .accessibilityHidden(true)
    }

    /// In: on `lift`. Away: `dictationRetract`, ease-in. Reduce Motion: `dictationReducedFade` both ways.
    private func dropFade(reduced: Bool) -> Animation {
        if reduced { return Motion.easeOut(Motion.dictationReducedFade) }
        return dictation.dropShown ? Motion.spring(Motion.values.lift) : Motion.easeIn(Motion.dictationRetract)
    }

    /// In: `fadeIn`. Away as a card: `boardDictationMorphFade`; with the drop: `dictationRetract`. Reduce Motion:
    /// `dictationReducedFade` both ways.
    private func paperFade(reduced: Bool) -> Animation {
        if reduced { return Motion.easeOut(Motion.dictationReducedFade) }
        if dictation.paperShown { return Motion.easeOut(Motion.values.fadeIn) }
        return dictation.slid ? Motion.easeOut(Motion.boardDictationMorphFade) : Motion.easeIn(Motion.dictationRetract)
    }
}

/// The paper that hangs from the drop on the glass: a card side wide, from one line tall to the side, in the new
/// sticky's colour, with the out sticky's type, padding and radius (design 3). Its place is `BoardPaperGeometry`'s.
private struct HangingPaper: View {
    let dictation: BoardDictationModel
    let geometry: BoardPaperGeometry
    let side: CGFloat
    let scheme: ColorScheme

    var body: some View {
        let session = dictation.session
        let rect = geometry.paper(height: dictation.paperHeight)
        let lines = max(1, Int((side - 2 * Theme.outPadding) / Theme.outLine))
        let radius = min(Theme.outRadiusHigh, max(Theme.outRadiusLow, rect.height * Theme.outRadiusShare))
        let words = BoardWords(session: session, ticked: dictation.ticked)
        ListeningSlipText(confirmed: words.confirmed, provisional: words.provisional, lines: lines, scheme: scheme,
                          font: Theme.outFont, weight: Theme.outFontWeight, line: Theme.outLine) { [dictation] height in
            // The paper grows with its words, a line at a time, up to the side.
            dictation.paperHeight = min(height, CGFloat(lines) * Theme.outLine) + 2 * Theme.outPadding
        }
            .padding(Theme.outPadding)
            // On a board too small for the side, the newest words stay in view.
            .frame(width: rect.width, height: rect.height, alignment: .bottom)
            // The paper clips its words; its shadow, drawn by the background after the clip, is not clipped.
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            // A real paper, lifted, with the fine edge of a paper that hangs: over a card of its own colour it
            // still reads as a second sheet (the owner's note of Nov 18).
            .background(Paper(colorIndex: session?.colorIndex ?? 0, scheme: scheme, radius: radius, lifted: true,
                              hanging: true))
            .position(x: rect.midX, y: rect.midY)
    }
}

/// The live words on the one card the session writes onto (plan R7): paper in the card's colour with the note's
/// last lines and the new words at the bottom, under a one-line fade at the top; in the toolbar case the words
/// fill the new card from its top. Drawn inside the card's own flight, so it turns and lifts with the card. Plain
/// SwiftUI text: no text view, and the card's picture stays as it is under it.
struct BoardCardWords: View {
    @Environment(\.colorScheme) private var scheme
    let card: SpreadCard
    let dictation: BoardDictationModel
    let side: CGFloat

    var body: some View {
        let size = Theme.cardPreviewFont
        let line = size * Theme.editorLineHeight
        let words = BoardWords(session: dictation.session, ticked: dictation.ticked)
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius(side: side), style: .continuous)
        let writing = VStack(alignment: .leading, spacing: Theme.lineExtra(size: size, lineHeight: line)) {
            StickyText(lines: card.lines, size: size, lineHeight: line, scheme: scheme,
                       titleClearance: card.pinned ? Theme.pinClearance : 0)
            if words.any {
                // As many lines as the card holds, so the words never cut themselves short inside it.
                ListeningSlipText(confirmed: words.confirmed, provisional: words.provisional,
                                  lines: Int(side / line) + 1, scheme: scheme, font: size,
                                  weight: Theme.boardCardWordsWeight, line: line)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.cardPadding(side: side))
        .frame(width: side, alignment: .leading)
        // What is written stays where it is while it and the new words fit on the card (the owner's note of
        // Nov 18: the old text must not jump down). Only once they pass the foot does the writing move up, so the
        // newest line stays in view and the oldest lines fade out at the top.
        ViewThatFits(in: .vertical) {
            writing
            writing
                .frame(height: side, alignment: .bottomLeading)
                .clipped()
                // DESIGN 8.3: the end of the note shows, so the lines above it fade out at the top. Increase
                // Contrast: a clean cut.
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [Theme.increasedContrast ? .black : .clear, .black],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: Theme.cardOverflowFade)
                        Color.black
                    }
                }
        }
        .frame(width: side, height: side, alignment: .topLeading)
        .background(shape.fill(Theme.paper(card.colorIndex, scheme)))
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// In: `boardDictationToEnd`. Away: back to the top on `boardDictationBackToTop`; a cancel on
    /// `boardDictationCancelFade`; a flown-back card on `boardDictationFlyBack`; with the drop on `dictationRetract`.
    /// Reduce Motion: `dictationReducedFade` every way.
    static func fade(_ dictation: BoardDictationModel?, reduced: Bool) -> Animation {
        if reduced { return Motion.easeOut(Motion.dictationReducedFade) }
        guard let dictation else { return Motion.easeIn(Motion.dictationRetract) }
        if dictation.cardWordsShown { return Motion.easeOut(Motion.boardDictationToEnd) }
        if dictation.wordsFaded { return Motion.easeIn(Motion.boardDictationCancelFade) }
        if dictation.backAtTop { return Motion.easeOut(Motion.boardDictationBackToTop) }
        if dictation.flownBack { return Motion.easeIn(Motion.boardDictationFlyBack) }
        return Motion.easeIn(Motion.dictationRetract)
    }
}

/// The session's words as the board shows them: the confirmed ones in full ink and the provisional ones lighter
/// while listening; once saved (the tick), every word is dark.
private struct BoardWords {
    let confirmed: String
    let provisional: String

    init(session: ListeningModel?, ticked: Bool) {
        let confirmed = session?.confirmed ?? ""
        let provisional = session?.provisional ?? ""
        if ticked, !provisional.isEmpty {
            self.confirmed = confirmed + DictationText.separator(between: confirmed, and: provisional) + provisional
            self.provisional = ""
        } else {
            self.confirmed = confirmed
            self.provisional = provisional
        }
    }

    var any: Bool { !confirmed.isEmpty || !provisional.isEmpty }
}
