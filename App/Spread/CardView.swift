import AppKit
import SwiftUI
import ZtickiesCore

/// A fake paper card for the M3 motion spike. Real notes replace it in M5.
struct FakeCard: Identifiable, Equatable, Sendable {
    let id: Int
    var colorIndex: Int { id % Theme.papers.count }
    var tilt: Double { PaperTilt.degrees(seed: UInt64(id)) }
    var title: String { "Sample sticky \(id + 1)" }
    var body: String { "Placeholder card for the motion test." }
    var accessibilityName: String { "\(Theme.paperNames[colorIndex]) sample sticky \(id + 1)" }

    static func deck(_ count: Int) -> [FakeCard] { (0..<max(0, count)).map(FakeCard.init(id:)) }
}

/// The paper surface of DESIGN.md 8.1, at rest. Drawn once into a bitmap; only bitmaps fly.
struct CardFace: View {
    let card: SpreadCard
    let side: CGFloat
    let scheme: ColorScheme

    var body: some View {
        CardContent(card: card, side: side, scheme: scheme)
            .background(Paper(colorIndex: card.colorIndex, scheme: scheme, radius: Theme.cardRadius(side: side)))
            // A done sticky, in the pile or found by a search (visual pass block 4): a filled tick in the paper's ink,
            // at the bottom-leading corner, as far in as the pin is from its own corner and as strong. The hover
            // footer's paper covers it. VoiceOver hears "done" in the card's sentence.
            .overlay(alignment: .bottomLeading) {
                if card.isDone {
                    Image(systemName: Theme.doneCardGlyph)
                        .font(.system(size: Theme.pinGlyph))
                        .foregroundStyle(Theme.ink(scheme).opacity(Theme.secondaryInk))
                        .padding(Theme.pinInset)
                }
            }
            .padding(Theme.snapshotMargin)
            .environment(\.colorScheme, scheme)
    }
}

/// Bitmaps of each card with its shadow baked in (PLAN.md 5.5), cached per size and appearance.
@MainActor
enum CardSnapshot {
    /// What the picture shows. The lean is left out: it is drawn as a turn and a shift around the picture, never
    /// in it. With the lean in the key every drop made a new picture, and SwiftUI cross-faded the old picture into
    /// the new one inside the drop's animation: the dropped card looked part-transparent while both were half drawn.
    private struct Face: Hashable {
        let id: String
        let title: String
        let text: String
        let lines: [CardLine]
        let colorIndex: Int
        let pinned: Bool
        let done: Bool

        init(_ card: SpreadCard) {
            id = card.id
            title = card.title
            text = card.text
            lines = card.lines
            colorIndex = card.colorIndex
            pinned = card.pinned
            done = card.isDone
        }
    }

    private struct Key: Hashable {
        let card: Face
        let side: CGFloat
        let dark: Bool
        let scale: CGFloat
        /// Increase Contrast changes the edge, the secondary ink and the foot of a long sticky.
        let contrast: Bool
        /// The Text size setting.
        let font: CGFloat
    }
    private static var cache: [Key: NSImage] = [:]

    static func image(_ card: SpreadCard, side: CGFloat, scheme: ColorScheme, scale: CGFloat) -> NSImage {
        let face = Face(card)
        let key = Key(card: face, side: side, dark: scheme == .dark, scale: scale, contrast: Theme.increasedContrast,
                      font: Theme.cardPreviewFont)
        if let cached = cache[key] { return cached }
        // A changed note must not leave its previous text retained in the image cache.
        cache = cache.filter { $0.key.card.id != card.id || $0.key.card == face }
        let renderer = ImageRenderer(content: CardFace(card: card, side: side, scheme: scheme))
        renderer.scale = scale
        // A CGImage is a finished bitmap; drawing happens here, once, not when the card first appears.
        let size = side + 2 * Theme.snapshotMargin
        let image = renderer.cgImage.map { NSImage(cgImage: $0, size: CGSize(width: size, height: size)) } ?? NSImage(size: .zero)
        cache[key] = image
        return image
    }

    private struct ShadowKey: Hashable {
        let side: CGFloat
        let dark: Bool
        let scale: CGFloat
    }
    private static var shadows: [ShadowKey: NSImage] = [:]

    /// The deeper shadow under a card that has come off the board (DESIGN.md 8.1 "Shadow lifted"): hovered or carried.
    /// One picture for each card size; it lies under the card's own picture and fades in and out.
    static func liftShadow(side: CGFloat, scheme: ColorScheme, scale: CGFloat) -> NSImage {
        let key = ShadowKey(side: side, dark: scheme == .dark, scale: scale)
        if let cached = shadows[key] { return cached }
        let shade = Color.black.opacity(Theme.liftedShadow(scheme))
        let renderer = ImageRenderer(content:
            RoundedRectangle(cornerRadius: Theme.cardRadius(side: side), style: .continuous)
                .fill(shade)
                .frame(width: side, height: side)
                .shadow(color: shade, radius: Theme.liftedShadowBlur / 2, y: Theme.liftedShadowY)
                .padding(Theme.liftShadowMargin))
        renderer.scale = scale
        let size = side + 2 * Theme.liftShadowMargin
        let image = renderer.cgImage.map { NSImage(cgImage: $0, size: CGSize(width: size, height: size)) } ?? NSImage(size: .zero)
        shadows[key] = image
        return image
    }

    /// Renders ahead of time, for every screen, so the first deal does not wait for bitmaps.
    static func prewarmForCurrentSettings() {
        #if DEBUG
        let count = MotionTuning.shared.cardCount
        prewarm(FakeCard.deck(count).map { SpreadCard(sample: $0) })
        #endif
    }

    static func prewarm(_ cards: [SpreadCard]) {
        trim(to: cards)
        let scheme: ColorScheme = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        for (screen, layout) in layouts(for: cards.count) {
            for card in cards.prefix(layout.firstViewportCount) {
                _ = image(card, side: layout.side, scheme: scheme, scale: screen.backingScaleFactor)
            }
        }
    }

    /// The stickies are away. Keeps only the pictures the next opening shows first, on any screen; a card
    /// further down is drawn again when a scroll reaches it. Without this every card ever scrolled past
    /// kept its picture for as long as the app ran (M15: tens of MB with 500 stickies).
    static func trim(to cards: [SpreadCard]) {
        var first: Set<String> = []
        for (_, layout) in layouts(for: cards.count) { first.formUnion(cards.prefix(layout.firstViewportCount).map(\.id)) }
        cache = cache.filter { first.contains($0.key.card.id) }
    }

    private static func layouts(for count: Int) -> [(NSScreen, SpreadLayout)] {
        NSScreen.screens.map { screen in
            (screen, SpreadLayout(count: count, screenSize: screen.frame.size, topInset: ScreenResolver.topInset(of: screen),
                                  metrics: Theme.spreadMetrics))
        }
    }

    #if DEBUG
    static var checkCount: Int { cache.count }
    #endif
}
