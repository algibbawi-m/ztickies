import AppKit
import SwiftUI

struct FocusView: View {
    @Environment(\.colorScheme) private var scheme
    let model: FocusModel
    let scale: CGFloat
    let leave: () -> Void
    let editorReady: (EditorTextView) -> Void
    var act: (CardAction) -> Void = { _ in }
    var canDeleteDone = false
    /// The Remind Me bar takes the format bar's place while it shows (visual pass block 2): the format bar fades out.
    var formatBarHidden = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(model.scrimShown ? (scheme == .dark ? Theme.focusScrimDark : Theme.focusScrimLight) : 0)
                .contentShape(Rectangle())
                .onTapGesture(perform: leave)
                .accessibilityLabel("Return to spread")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { leave() }
            let side = model.sourceFrame.width
            let frame = model.frame
            let final = model.finalFrame
            let radius = model.grown ? Theme.focusRadius : Theme.cardRadius(side: side)
            FocusPaper(model: model, scheme: scheme)
                .id(model.jump)
            NoteEditor(document: model.document, dark: scheme == .dark, insertionIndex: model.insertionIndex,
                       viewportSize: final.size, ready: { editor in
                editor.onRestoreDone = model.card.isDone ? { act(.restoreDone) } : nil
                editorReady(editor)
            })
                .frame(width: final.width, height: final.height)
                .position(x: final.midX + model.slide, y: final.midY)
                // The live text shows only through the paper. While the paper leaves, text that fades out
                // must not hang in the air where the paper was.
                .mask {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .frame(width: frame.width, height: frame.height)
                        .rotationEffect(.degrees(model.angle))
                        .position(x: frame.midX + model.slide, y: frame.midY)
                        .id(model.jump)
                }
                .opacity(model.liveShown ? model.stepOpacity : 0)
                .focusTrace("live", rect: final, value: model.liveShown ? model.stepOpacity : 0)
                .allowsHitTesting(model.liveShown)
                .accessibilityHidden(!model.liveShown)
            FormatBar(document: model.document, isDone: model.card.isDone, canDeleteDone: canDeleteDone, act: act)
                .fixedSize()
                .position(x: final.midX,
                          y: final.maxY + Theme.formatBarOffset + Theme.formatBarHeight / 2
                              + (model.barShown || model.reduced ? 0 : Theme.formatBarRise))
                .opacity(model.barShown && !formatBarHidden ? 1 : 0)
                .animation(Motion.easeOut(Motion.values.fadeIn), value: formatBarHidden)
                .allowsHitTesting(model.barShown && !formatBarHidden)
                .accessibilityHidden(!model.barShown || formatBarHidden)
        }
        .frame(width: model.screenSize.width, height: model.screenSize.height)
        .onChange(of: model.document.contentHeight) { model.contentDidResize() }
        .onAppear { model.open() }
    }
}

/// The sheet of paper a sticky is in Focus, with the card's own writing on it (hidden once the live text
/// has taken over). It needs a parent the size of the screen: it places itself.
struct FocusPaper: View {
    let model: FocusModel
    let scheme: ColorScheme

    var body: some View {
        let side = model.sourceFrame.width
        let frame = model.frame
        let radius = model.grown ? Theme.focusRadius : Theme.cardRadius(side: side)
        // The card's writing grows to the editor's size and moves to the editor's margin, so that when the
        // live text takes over, the title and every short line are already where the editor sets them.
        let scale = model.grown ? Theme.editorFont / Theme.cardPreviewFont : 1
        let shift = model.grown ? Theme.focusPadding - Theme.cardPadding(side: side) * scale : 0
        let grownShift = Theme.focusPadding - Theme.cardPadding(side: side) * Theme.editorFont / Theme.cardPreviewFont
        let finalShift = CGSize(width: grownShift, height: grownShift + Theme.editorFirstLineDrop)
        Color.clear
            .frame(width: frame.width, height: frame.height)
            .overlay(alignment: .topLeading) {
                CardContent(card: model.card, side: side, scheme: scheme)
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(x: shift, y: shift + (model.grown ? Theme.editorFirstLineDrop : 0))
                    .opacity(model.snapshotShown ? 1 : 0)
                    .focusTrace("writing", rect: CGRect(x: shift, y: shift + (model.grown ? Theme.editorFirstLineDrop : 0), width: 0, height: 0),
                                value: scale, extra: finalShift)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(Paper(colorIndex: model.document.colorIndex, scheme: scheme, radius: radius, lifted: model.grown))
            .rotationEffect(.degrees(model.angle))
            .position(x: frame.midX + model.slide, y: frame.midY)
            .focusTrace("paper", rect: frame, value: model.angle)
            .opacity(model.paperShown ? model.stepOpacity : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Debug builds record this value frame by frame during an opening (`FocusTrace`); Release draws nothing extra.
    @ViewBuilder
    func focusTrace(_ name: String, rect: CGRect, value: Double, extra: CGSize = .zero) -> some View {
        #if DEBUG
        modifier(FocusTraceProbe(name: name, rect: rect, value: value, extra: extra))
        #else
        self
        #endif
    }
}
