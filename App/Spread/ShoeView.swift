import AppKit
import SwiftUI
import ZtickiesCore

/// The shoe (DESIGN.md 7.2): the peek shelf tightens into it, and every card comes out of it.
struct ShoeView: View {
    let model: SpreadModel
    let fieldCreated: (NSTextField) -> Void
    var newCard: () -> Void = {}
    var searchChanged: (String) -> Void = { _ in }
    var clearSearch: () -> Void = {}
    var find: (FindAction) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var boardCommand: (BoardCommand) -> Void = { _ in }

    var body: some View {
        let shoe = model.shoe
        let final = model.shoeFinal
        ZStack(alignment: .topLeading) {
            // Under Reduce Motion the old shelf cross-fades out while the shoe fades in at its final frame.
            if model.reduced, let shelf = model.shelfFrame {
                Color.clear
                    .frame(width: shelf.width, height: shelf.height)
                    .chromeSurface(RoundedRectangle(cornerRadius: Theme.peekRadius, style: .continuous))
                    .opacity(model.shelfOpacity)
                    .position(x: shelf.midX, y: shelf.midY)
                    .allowsHitTesting(false)
            }
            // The water at the edge, while a drop leaves it or returns to it. It stays mounted, invisible,
            // at other times: a view that is inserted with its new shape has no earlier shape to move from.
            Color.clear
                .frame(width: Theme.dropFrame.width, height: Theme.dropFrame.height)
                .chromeSurface(LiquidShape(liquid: model.liquid, restDepth: model.restDepth, style: .standard))
                .opacity(model.liquidOpacity)
                .position(x: model.screenSize.width / 2, y: model.anchorY + Theme.dropFrame.height / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Color.clear
                .frame(width: shoe.size.width, height: shoe.size.height)
                .chromeSurface(PeekView.outline(PeekModel.GlassShape(center: shoe.center, size: shoe.size, radius: shoe.radius,
                                                                      opacity: shoe.opacity), capsule: false))
                .opacity(shoe.opacity)
                .position(shoe.center)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if let shelf = model.shelfFrame, !model.reduced {
                SquaringDeck(model: model, shelf: shelf, target: final.center)
            }
            controls
                .frame(width: final.size.width, height: final.size.height)
                // The pill moves when the open board changes: each bubble's width and fill, and the shoe with them.
                .animation(model.reduced ? nil : Motion.spring(Motion.boardBubbleMove), value: model.boardMenu?.selected)
                .opacity(model.controlsShown ? 1 : 0)
                .position(final.center)
        }
        .frame(width: model.screenSize.width, height: model.screenSize.height, alignment: .topLeading)
    }

    private var controls: some View {
        HStack(spacing: Theme.shoeControlSpacing) {
            if let board = model.boardMenu {
                BoardBubbleStrip(menu: board, metrics: model.boardStrip, commandHeld: model.commandHeld,
                                 reduced: model.reduced, pulses: model.bubblePulses, action: boardCommand)
            }
            if model.showsDone {
                DonePileBar(count: model.doneCount, reduced: model.reduced, back: { find(.showActive) })
            } else {
                let searchWidth = model.boardMenu == nil ? Theme.searchWidth : Theme.compactSearchWidth
                HStack(spacing: Theme.searchGlyphGap) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: Theme.searchGlyph, weight: .medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    SearchField(opening: ObjectIdentifier(model), placeholder: model.searchPlaceholder,
                                created: fieldCreated, changed: searchChanged)
                    // While a word is typed: the field's own end, inside its width (visual pass block 6).
                    if model.searchTyped { clearButton }
                }
                // The shoe hugs the search at this width, the Done control and the menus (`SpreadModel.shoeWidth`).
                .frame(minWidth: Theme.searchHeight, maxWidth: searchWidth)
                .frame(height: Theme.searchHeight)
                // Where the spacer was: no room of its own, so the gap after the field is the shoe's spacing twice,
                // as the gap before it is (the spacing, the bubbles' divider, the spacing) (visual pass block 6).
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                // Where a card marked Done flies (visual pass block 4). It shows from the first done sticky.
                if model.doneCount > 0 {
                    DoneControl(count: model.doneCount, width: model.doneControlWidth, reduced: model.reduced,
                                pulses: model.donePulses) { find(.showDone) }
                        .transition(DoneControl.transition(reduced: model.reduced))
                }
                arrangeMenu
                if !model.tags.isEmpty { tagMenu }
                PlusButton(diameter: Theme.plusShoe, glyph: Theme.plusShoeGlyph, action: newCard)
            }
            Button(action: openSettings) { menuGlyph(Theme.settingsGlyph, active: false) }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .help("Settings")
        }
        // One end inset to the ink at each end: the gear's target overhangs its inset (visual pass, design review).
        .padding(.leading, Theme.shoeLayout.leadingPadding)
        .padding(.trailing, Theme.shoeLayout.trailingPadding)
    }

    /// Clears the typed word, as Escape does. It never takes the keyboard: typing stays in the field.
    private var clearButton: some View {
        Button(action: clearSearch) {
            Image(systemName: Theme.searchClearGlyph)
                .font(.system(size: Theme.searchClearFont))
                .foregroundStyle(.secondary)
                .frame(width: Theme.searchClearTarget, height: Theme.searchClearTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Its target reaches into the gap after the field, so its ink ends as far from the next control's ink as the
        // bubbles' ink is from the magnifier's.
        .padding(.trailing, -Theme.searchClearShift)
        .focusable(false)
        .accessibilityLabel("Clear search")
        .help("Clear search")
    }
}

extension ShoeView {
    /// My order, the four date views, and the two commands (SPATIAL.md 4.2). Placeholder look.
    private var arrangeMenu: some View {
        Menu {
            ForEach(NoteArrangement.allCases, id: \.self) { arrangement in
                Button { find(.arrange(arrangement)) } label: {
                    // The order in use carries a check.
                    if arrangement == model.arrangement { Label(arrangement.title, systemImage: "checkmark") }
                    else { Text(arrangement.title) }
                }
            }
            Divider()
            if model.boardMenu?.selected != nil || model.boardMenu == nil {
                Button("Arrange by Date") { find(.arrangeByDate) }
                Button("Straighten All") { find(.straighten) }
            }
        } label: {
            menuGlyph("arrow.up.arrow.down", active: model.arrangement.isDateView)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Arrange: \(model.arrangement.title)")
        .help("Arrange")
    }

    /// Every tag in the stickies, with how many stickies carry it. The chip row of the design is M13's.
    private var tagMenu: some View {
        Menu {
            Button { find(.tag(nil)) } label: {
                if model.tag == nil { Label("All Stickies", systemImage: "checkmark") } else { Text("All Stickies") }
            }
            Divider()
            ForEach(model.tags, id: \.key) { tag in
                Button { find(.tag(tag.key)) } label: {
                    if tag.key == model.tag { Label("#\(tag.name)  (\(tag.count))", systemImage: "checkmark") }
                    else { Text("#\(tag.name)  (\(tag.count))") }
                }
            }
        } label: {
            menuGlyph("number", active: model.tag != nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(model.tags.first { $0.key == model.tag }.map { "Tag: \($0.name)" } ?? "Tags")
        .help("Tags")
    }

    /// A filter or a date view in use shows as a filled glyph background, never by colour alone:
    /// the accessibility label names it too.
    private func menuGlyph(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: Theme.shoeGlyph))
            .foregroundStyle(active ? .primary : .secondary)
            .frame(width: Theme.shoeMenuTarget, height: Theme.shoeMenuTarget)
            .background(RoundedRectangle(cornerRadius: Theme.formatBarActiveRadius, style: .continuous)
                .fill(Color.primary.opacity(active ? Theme.editorHighlightOpacity : 0)))
            .contentShape(Rectangle())
    }
}

extension NoteArrangement {
    var title: String {
        switch self {
        case .myOrder: "My Order"
        case .createdNewest: "Created, Newest First"
        case .createdOldest: "Created, Oldest First"
        case .editedNewest: "Edited, Newest First"
        case .editedOldest: "Edited, Oldest First"
        }
    }
}

/// The shelf's minis shrink and slide into the shoe's centre while fading out: squaring the deck.
private struct SquaringDeck: View {
    let model: SpreadModel
    let shelf: CGRect
    let target: CGPoint

    var body: some View {
        let squared = model.minisSquared
        let v = Motion.values
        ZStack(alignment: .topLeading) {
            // The minis the peek was showing, where it showed them.
            let showsBoard = model.boardMenu?.showsPeekBubbles == true
            let strip = ShelfLayout.strip(in: shelf, showsBoard: showsBoard)
            let shown = PeekShelf.visible(count: model.shelfCards.count, stripWidth: strip.width,
                                          scroll: model.shelfScroll, metrics: Theme.peekShelfMetrics)
            ForEach(Array(shown), id: \.self) { index in
                MiniView(card: model.shelfCards[index])
                    .scaleEffect(squared ? Theme.shoeDeckScale : 1)
                    .position(squared ? target : ShelfLayout.miniCenter(index, in: shelf, scroll: model.shelfScroll,
                                                                        showsBoard: showsBoard))
                    .animation(Motion.spread.spring(v.morph), value: squared)
            }
            // The same + as the peek's, glyph included, so nothing changes at the hand-over.
            PlusButton(diameter: Theme.plusPeek, glyph: Theme.plusPeekGlyph) {}
                .scaleEffect(squared ? Theme.shoeDeckScale : 1)
                .position(squared ? target : ShelfLayout.plusCenter(in: shelf))
                .animation(Motion.spread.spring(v.morph), value: squared)
        }
        .opacity(squared ? 0 : 1)
        .animation(Motion.spread.easeOut(v.deckSquare), value: squared)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The shoe's search field. It holds the keyboard whenever no sticky is open, so typing filters at once.
/// Its text is never saved.
struct SearchField: NSViewRepresentable {
    /// Each opening of the spread (and each invisible first draw) has its own model, so this differs for each one.
    /// SwiftUI does not count a new closure of the same code as a change: without this value, an opening that
    /// follows a closing, with no first draw between, got no `updateNSView`, and the window never learnt its field.
    /// The model of the last opening is still held by the window when the next one is made, so the two never
    /// share an address.
    let opening: ObjectIdentifier
    /// "Search all" when there is more than one place to look, else "Search" (visual pass block 6).
    let placeholder: String
    let created: (NSTextField) -> Void
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: "")
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: Theme.searchFont)
        field.setAccessibilityLabel("Search")
        field.usesSingleLineMode = true
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        created(field)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        // The spread's window and views are reused from one opening to the next (and from the invisible
        // first draw), so the field is reported on every update, not only when it is made.
        context.coordinator.changed = changed
        if nsView.placeholderString != placeholder { nsView.placeholderString = placeholder }
        created(nsView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var changed: (String) -> Void
        init(changed: @escaping (String) -> Void) { self.changed = changed }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            changed(field.stringValue)
        }
    }
}
