import SwiftUI
import ZtickiesCore

/// What the pointer adds to a card (DESIGN.md 7.5): a footer with when the sticky was last written in, and
/// pin, colour and Done. In the pile: when it was done, then Restore and Delete now. With Reduce Motion the card does not lift; its edge darkens instead (section 13).
struct CardHover: View {
    @Environment(\.colorScheme) private var scheme
    let model: SpreadModel
    let card: SpreadCard
    let hovered: Bool
    let edited: (String) -> Date?
    let act: (CardAction) -> Void
    /// A dictation writes onto this card (plan R9): no footer, and under Reduce Motion the edge stroke in place of
    /// the lift, as on hover.
    var targeted = false
    @State private var choosingColour = false

    var body: some View {
        let side = model.layout.side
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
        .onChange(of: hovered) { if !hovered { choosingColour = false } }
    }

    private func footer(side: CGFloat) -> some View {
        let ink = Theme.ink(scheme)
        let paper = Theme.paper(card.colorIndex, scheme)
        // A search match from another board: its board tag stays in the corner over the foot, and the leading words
        // give way to it (visual pass block 6). They are only made clear, so VoiceOver still reads them.
        let leadingInk = card.boardName == nil ? Theme.secondaryInk : 0
        return Group {
            if choosingColour && model.colourPicking {
                HStack(spacing: 0) {
                    ForEach(Array(NoteColor.allCases.enumerated()), id: \.offset) { index, color in
                        Button {
                            choosingColour = false
                            if index != card.colorIndex { act(.color(color)) }
                        } label: {
                            Swatch(index: index, current: index == card.colorIndex, diameter: Theme.footerSwatch)
                                .frame(maxWidth: .infinity, minHeight: Theme.footerTarget)
                                .contentShape(Rectangle())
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
                        // When it was marked Done, as the active cards say when they were written in.
                        Text(doneWords)
                            .font(.system(size: Theme.footerFont))
                            .foregroundStyle(ink.opacity(leadingInk))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else if let date = edited(card.id) {
                        Text(Self.relative(date))
                            .font(.system(size: Theme.footerFont))
                            .foregroundStyle(ink.opacity(leadingInk))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .accessibilityLabel("Edited \(Self.relative(date))")
                    }
                    Spacer(minLength: 2)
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
        .padding(.leading, Theme.cardPadding(side: side))
        .padding(.trailing, Theme.cardPadding(side: side) - Theme.footerTrailingPull)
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

    /// "Done yesterday", "Done 2 hours ago"; "Done" when the time is not known.
    private var doneWords: String { card.doneAt.map { "Done \(Self.relative($0))" } ?? "Done" }

    /// The tick in the foot (visual pass block 4): the model keeps what the foot shows, so the card's flying picture
    /// carries the same foot with the tick filled and popping, then the sticky is marked Done at once.
    private func markDone() {
        var glyphs = [card.pinned ? "pin.fill" : "pin"]
        if model.colourPicking { glyphs.append("paintpalette") }
        glyphs.append(Theme.doneGlyph)
        model.footerTick = (card.id, FlyingFooter(leading: edited(card.id).map { Self.relative($0) }, glyphs: glyphs))
        act(.markDone)
        if model.footerTick?.id == card.id { model.footerTick = nil }
    }

    private func glyph(_ symbol: String, _ label: String, _ ink: Color, help: String? = nil,
                       _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.footerGlyph, weight: .medium))
                .foregroundStyle(ink.opacity(Theme.secondaryInk))
                .frame(width: Theme.footerTarget, height: Theme.footerTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(help ?? label)
    }

    /// "now", "2 hours ago", "yesterday", "last week".
    static func relative(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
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
