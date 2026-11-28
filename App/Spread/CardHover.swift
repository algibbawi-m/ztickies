import SwiftUI
import ZtickiesCore

/// The board card's hover controls. In the Done pile the footer also shows when the sticky was completed.
/// With Reduce Motion the card's edge darkens in place of the lift (DESIGN.md 13).
struct CardHover: View {
    @Environment(\.colorScheme) private var scheme
    let model: SpreadModel
    let card: SpreadCard
    let side: CGFloat
    let hovered: Bool
    let act: (CardAction) -> Void
    /// A dictation writes onto this card (plan R9): no footer, and under Reduce Motion the edge stroke in place of
    /// the lift, as on hover.
    var targeted = false
    @State private var choosingColour = false
    @State var pointedControl: String? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius(side: side), style: .continuous)
        ZStack(alignment: .bottom) {
            Color.clear
                .contentShape(Rectangle())
            if hovered {
                footer(side: side).transition(.opacity)
            }
            if (hovered || targeted) && model.reduced {
                shape.strokeBorder(Theme.ink(scheme).opacity(Theme.reducedHoverEdge), lineWidth: Theme.reducedHoverEdgeWidth)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .clipShape(shape)
        // The pointer is "on the card" for the whole stack, footer buttons included. Asked of the clear layer
        // alone, a button lying over it took the pointer away: the card dropped, the footer went, the clear layer
        // had the pointer again, and the card shook for as long as the pointer stayed on Pin or Colour.
        .onHover { inside in
            if inside { model.hoveredID = card.id }
            else if model.hoveredID == card.id { model.hoveredID = nil }
        }
        .animation(Motion.easeOut(Motion.values.fadeIn), value: hovered)
        .animation(Motion.easeOut(Motion.values.fadeIn), value: targeted)
        .onChange(of: hovered) {
            if !hovered {
                choosingColour = false
                pointedControl = nil
            }
        }
    }

    private func footer(side: CGFloat) -> some View {
        let ink = Theme.ink(scheme)
        let paper = Theme.paper(card.colorIndex, scheme)
        let canPinToScreen = !card.isDone && !model.notesOut.contains(card.id)
        let showsSwatches = choosingColour && model.colourPicking
        let fitsScreenControl = canPinToScreen && !showsSwatches
        let inset = fitsScreenControl ? Theme.outPadding : Theme.cardPadding(side: side)
        // The board tag takes the place of the leading words on a Done match.
        let leadingInk = card.boardName == nil ? Theme.secondaryInk : 0
        return Group {
            if showsSwatches {
                HStack(spacing: 0) {
                    ForEach(Array(NoteColor.allCases.enumerated()), id: \.offset) { index, color in
                        Button {
                            choosingColour = false
                            if index != card.colorIndex { act(.color(color)) }
                        } label: {
                            Swatch(index: index, current: index == card.colorIndex, diameter: Theme.footerSwatch)
                                .frame(maxWidth: .infinity, minHeight: Theme.footerTarget)
                                .modifier(StickyButtonHighlight(ink: ink, restingInk: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Theme.paperNames[index])
                        .help(Theme.paperNames[index])
                        .accessibilityAddTraits(index == card.colorIndex ? .isSelected : [])
                    }
                }
            } else {
                HStack(spacing: 0) {
                    if card.isDone {
                        Text(doneWords)
                            .font(.system(size: Theme.footerFont))
                            .foregroundStyle(ink.opacity(leadingInk))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 2)
                    } else if canPinToScreen {
                        // The trailing glyphs have fixed targets, leaving the remaining width for this action.
                        ViewThatFits(in: .horizontal) {
                            BoardFooterLabelFit(preferredInset: inset, minimumInset: Theme.boardFootMinimumLeadingInset) {
                                keepOnScreen(ink: ink, showsTitle: true)
                                keepOnScreenLabel(showsTitle: true, titleScale: Theme.boardFootMinimumTitleScale)
                                    .hidden()
                                    .accessibilityHidden(true)
                            }
                            keepOnScreen(ink: ink, showsTitle: false)
                                .padding(.leading, inset)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }
                    if card.isDone {
                        glyph(Theme.restoreDoneGlyph, "Restore", ink) { act(.restoreDone) }
                        if model.showsDone { glyph("trash", "Delete now", ink) { act(.deleteDone) } }
                    } else {
                        glyph(card.pinned ? "pin.fill" : "pin", card.pinned ? "Unpin" : "Pin", ink) { act(.togglePin) }
                        if model.colourPicking { glyph("paintpalette", "Colour", ink) { choosingColour = true } }
                        glyph(Theme.doneGlyph, "Mark Done", ink, help: "Mark as done and move to the Done pile") { markDone() }
                    }
                }
            }
        }
        .padding(.leading, fitsScreenControl ? 0 : inset)
        .padding(.trailing, inset - Theme.footerTrailingPull)
        .frame(height: Theme.footerHeight)
        .frame(maxWidth: .infinity)
        // The footer sits on clean paper: the writing fades out under it.
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [paper.opacity(0), paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: Theme.footerFade)
                paper
            }
            .padding(.top, -Theme.footerFade)
        }
    }

    private func keepOnScreen(ink: Color, showsTitle: Bool) -> some View {
        footerButton(Self.keepOnScreenTitle, ink, action: { act(.pinToScreen) }) {
            keepOnScreenLabel(showsTitle: showsTitle, minimumTitleScale: Theme.boardFootMinimumTitleScale)
        }
    }

    private func keepOnScreenLabel(showsTitle: Bool, titleScale: CGFloat = 1, minimumTitleScale: CGFloat = 1) -> some View {
        StickyScreenFootLabel(title: showsTitle ? Self.keepOnScreenTitle : nil, symbol: Theme.boardFootPinGlyph,
                              titleScale: titleScale, minimumTitleScale: minimumTitleScale)
            .frame(minWidth: Theme.footerTarget, minHeight: Theme.outFootHeight, alignment: .center)
    }

    /// "Done yesterday", "Done 2 hours ago"; "Done" when the time is not known.
    private var doneWords: String { card.doneAt.map { "Done \(Self.relative($0))" } ?? "Done" }

    static let keepOnScreenTitle = "Keep on screen"

    /// The tick in the foot (visual pass block 4): the model keeps what the foot shows, so the card's flying picture
    /// carries the same foot with the tick filled and popping, then the sticky is marked Done at once.
    private func markDone() {
        var glyphs = [card.pinned ? "pin.fill" : "pin"]
        if model.colourPicking { glyphs.append("paintpalette") }
        glyphs.append(Theme.doneGlyph)
        model.footerTick = (card.id, FlyingFooter(glyphs: glyphs))
        act(.markDone)
        if model.footerTick?.id == card.id { model.footerTick = nil }
    }

    private func glyph(_ symbol: String, _ label: String, _ ink: Color, help: String? = nil,
                       _ action: @escaping () -> Void) -> some View {
        footerButton(label, ink, help: help, action: action) {
            StickyControlGlyph(symbol: symbol, size: Theme.footerGlyph)
                .frame(width: Theme.footerTarget, height: Theme.footerTarget)
        }
    }

    private func footerButton<Label: View>(_ label: String, _ ink: Color, help: String? = nil,
                                           action: @escaping () -> Void, @ViewBuilder content: () -> Label) -> some View {
        let pointed = pointedControl == label
        return Button(action: action) {
            content().modifier(StickyButtonHighlight(ink: ink, pointed: pointed))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { pointedControl = label }
            else if pointedControl == label { pointedControl = nil }
        }
        .accessibilityLabel(label)
        .help(help ?? label)
    }

    /// "now", "2 hours ago", "yesterday", "last week".
    private static func relative(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// The fitting view uses the measured smallest label as its ideal width, then gives the visible label as much room
/// as possible. Spend the margin outside the capsule first so the text can stay at its original size longer.
private struct BoardFooterLabelFit: Layout {
    let preferredInset: CGFloat
    let minimumInset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let available = proposal.width, available.isFinite {
            let label = subviews[0].sizeThatFits(.unspecified)
            let inset = leadingInset(available: available, labelWidth: label.width)
            return CGSize(width: min(available, inset + label.width), height: label.height)
        }
        let minimum = subviews[1].sizeThatFits(.unspecified)
        return CGSize(width: minimumInset + minimum.width, height: minimum.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let label = subviews[0].sizeThatFits(.unspecified)
        let inset = leadingInset(available: bounds.width, labelWidth: label.width)
        subviews[0].place(at: CGPoint(x: bounds.minX + inset, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: max(0, bounds.width - inset), height: bounds.height))
    }

    private func leadingInset(available: CGFloat, labelWidth: CGFloat) -> CGFloat {
        min(preferredInset, max(minimumInset, available - labelWidth))
    }
}

/// One paper colour to choose. The current one carries a check, so colour is never the only sign (DESIGN.md 8.2).
struct Swatch: View {
    @Environment(\.colorScheme) private var scheme
    let index: Int
    let current: Bool
    let diameter: CGFloat

    var body: some View {
        Circle().fill(Theme.paper(index, scheme))
            .overlay(Circle().strokeBorder(Theme.ink(scheme).opacity(Theme.swatchEdge), lineWidth: Theme.swatchEdgeWidth))
            .overlay {
                if current {
                    Image(systemName: "checkmark")
                        .font(.system(size: diameter * Theme.swatchCheck, weight: .bold))
                        .foregroundStyle(Theme.ink(scheme))
                }
            }
            .frame(width: diameter, height: diameter)
    }
}
