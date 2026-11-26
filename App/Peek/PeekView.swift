import SwiftUI
import ZtickiesCore

/// The bead, the drop and the peek shelf, in one transparent window per screen.
struct PeekView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let model: PeekModel
    let triggerFrame: CGRect
    /// Opens the spread: plain, with one sticky in Focus, or with a new sticky.
    var boardCommand: (BoardCommand) -> Void = { _ in }
    var boardMenuTracking: (Bool) -> Void = { _ in }
    let openSpread: (SpreadOpening?) -> Void

    var body: some View {
        let open = [.dripping, .open, .retracting].contains(model.stage)
        let glass = Surface.usesGlass(reduceTransparency: reduceTransparency)
        ZStack(alignment: .topLeading) {
            // Path A needs both shapes in one container: closer than `spacing`, the system merges them.
            GlassEffectContainer(spacing: glass && MotionTuning.shared.dropPath == .merge ? MotionTuning.shared.dropMergeSpacing : 0) {
                ZStack(alignment: .topLeading) {
                    if MotionTuning.shared.dropPath != .liquid {
                        glassShape(model.anchor, capsule: true)
                    } else if model.liquidOpacity > 0 {
                        // The water at the edge: one outline for the bead, the swell, the neck and the stub.
                        // Not in the view at all while hidden: see `glassShape`.
                        Color.clear
                            .frame(width: Theme.dropFrame.width, height: Theme.dropFrame.height)
                            .chromeSurface(LiquidShape(liquid: model.liquid, lean: model.lean, restDepth: model.restDepth, style: .standard))
                            .opacity(model.liquidOpacity)
                            .position(x: model.windowSize.width / 2, y: model.anchorY + Theme.dropFrame.height / 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    glassShape(model.body, capsule: false)
                }
                .frame(width: model.windowSize.width, height: model.windowSize.height, alignment: .topLeading)
            }
            ShelfContent(model: model, openSpread: openSpread,
                         boardCommand: boardCommand, boardMenuTracking: boardMenuTracking)
            if open {
                // The owner's Nov 12 rule: while the peek shows, a click at the trigger also opens the spread.
                Button { openSpread(nil) } label: {
                    Color.clear.frame(width: triggerFrame.width, height: triggerFrame.height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open spread from hover trigger")
                .position(x: triggerFrame.midX, y: triggerFrame.midY)
            }
        }
        .frame(width: model.windowSize.width, height: model.windowSize.height, alignment: .topLeading)
    }

    /// A circle or a capsule gets circular corners: continuous corners as large as half the side leave
    /// small marks in the plain surface's outline. Any other shape gets the design's continuous corners.
    static func outline(_ shape: PeekModel.GlassShape, capsule: Bool) -> RoundedRectangle {
        let half = min(shape.size.width, shape.size.height) / 2
        let radius = capsule ? shape.size.height / 2 : shape.radius
        return RoundedRectangle(cornerRadius: min(radius, half), style: radius >= half - 0.5 ? .circular : .continuous)
    }

    /// A hidden shape is not in the view at all. Opacity 0 alone is not trusted to hide system glass: the owner's
    /// photo of Nov 18 shows a 12 pt ball under the bead at rest, where the hidden drop sits.
    @ViewBuilder
    private func glassShape(_ shape: PeekModel.GlassShape, capsule: Bool) -> some View {
        if shape.opacity > 0 {
            Color.clear
                .frame(width: shape.size.width, height: shape.size.height)
                .chromeSurface(Self.outline(shape, capsule: capsule))
                .opacity(shape.opacity)
                .position(shape.center)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Minis and the + button, clipped to the growing glass body and faded in during the fill (DESIGN.md 5).
private struct ShelfContent: View {
    let model: PeekModel
    let openSpread: (SpreadOpening?) -> Void
    let boardCommand: (BoardCommand) -> Void
    let boardMenuTracking: (Bool) -> Void
    /// How far the row of minis goes on beyond each end of the strip, in points.
    @State private var beyond = Beyond(leading: 0, trailing: 0)

    private struct Beyond: Equatable {
        var leading: CGFloat
        var trailing: CGFloat
    }

    var body: some View {
        let shelf = model.shelf
        let shape = model.body
        let board = model.boardMenu.flatMap { $0.showsPeekBubbles ? $0 : nil }
        let strip = ShelfLayout.strip(in: shelf, showsBoard: board != nil)
        ZStack(alignment: .topLeading) {
            // A click on the panel itself opens the spread.
            Button { openSpread(nil) } label: {
                Color.clear.frame(width: shelf.width, height: shelf.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open spread")
            .position(x: shelf.midX, y: shelf.midY)
            if model.cards.isEmpty {
                Text("No stickies yet")
                    .font(.system(size: Theme.peekEmptyFont))
                    .foregroundStyle(.secondary)
                    .position(x: strip.midX, y: strip.midY)
                    .allowsHitTesting(false)
            } else {
                minis
                    .frame(width: strip.width, height: strip.height)
                    .position(x: strip.midX, y: strip.midY)
                    // A new scroll view for each open: the minis start at the first sticky again.
                    .id(model.openID)
            }
            if let board {
                PeekBoardColumn(menu: board, action: boardCommand, tracking: boardMenuTracking)
                    .position(ShelfLayout.boardCenter(in: shelf))
            }
            PlusButton(diameter: Theme.plusPeek, glyph: Theme.plusPeekGlyph) { openSpread(.new) }
                .position(ShelfLayout.plusCenter(in: shelf))
            if model.hint {
                Text("Click to spread")
                    .font(.system(size: Theme.peekHintFont))
                    .foregroundStyle(.secondary)
                    .position(ShelfLayout.hintCenter(in: shelf))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: model.windowSize.width, height: model.windowSize.height, alignment: .topLeading)
        .opacity(model.contentShown ? 1 : 0)
        .mask(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: shape.radius, style: .continuous)
                .frame(width: shape.size.width, height: shape.size.height)
                .position(shape.center)
                .frame(width: model.windowSize.width, height: model.windowSize.height, alignment: .topLeading)
        }
        .allowsHitTesting(model.contentShown)
    }

    /// The stickies in the spread's order, as a plain horizontal scroll (DESIGN.md 6, the cheaper path).
    /// A click on one opens the spread with that sticky ready to type in.
    private var minis: some View {
        let v = Motion.values
        return ScrollView(.horizontal) {
            LazyHStack(spacing: Theme.miniGap) {
                ForEach(Array(model.cards.enumerated()), id: \.element.id) { index, card in
                    MiniButton(card: card, reduced: model.reduced) { openSpread(.card(card.id)) }
                        .offset(y: model.minisRisen || model.reduced || index >= Theme.miniVisibleRise ? 0 : Theme.miniRise)
                        .animation(Motion.easeOut(v.fillDuration).delay(Motion.seconds(Double(index) * v.miniStagger)),
                                   value: model.minisRisen)
                }
            }
        }
        .scrollIndicators(.hidden)
        // A risen mini shows above and below the strip, but the strip still ends at its sides:
        // the shelf scrolls beside the +, not under it.
        .scrollClipDisabled()
        // An end that has more stickies beyond it fades out (DESIGN.md 6); a mini cut by a hard edge reads
        // as broken. The fade grows with the distance scrolled, so it never appears all at once.
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(1 - min(1, beyond.leading / Theme.shelfFade)), .black],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: Theme.shelfFade)
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(1 - min(1, beyond.trailing / Theme.shelfFade))],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: Theme.shelfFade)
            }
            .padding(.vertical, -Theme.miniHoverRoom)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, offset in
            model.scroll = offset
        }
        .onScrollGeometryChange(for: Beyond.self) { geometry in
            Beyond(leading: max(0, geometry.contentOffset.x),
                   trailing: max(0, geometry.contentSize.width - geometry.contentOffset.x - geometry.containerSize.width))
        } action: { _, value in
            beyond = value
        }
    }
}
