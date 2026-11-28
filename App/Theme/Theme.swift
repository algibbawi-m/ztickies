import AppKit
import SwiftUI
import ZtickiesCore

/// Every colour, radius, size and font. Values are DESIGN.md's; section numbers are given per group.
enum Theme {
    // Section 4 — hot zone. The core receives these values instead of owning visual tokens.
    static let hotZoneMetrics = HotZoneMetrics(notchPadding: 20, plainWidth: 220, edgeHeight: 2, stackedHeight: 6)
    static let debugTint = Color.accentColor.opacity(0.3)

    // Section 6 — the peek shelf. It is as wide as its minis need, between its smallest and largest width.
    static let peekPadding: CGFloat = 14
    static let peekHeight: CGFloat = 136
    static let peekRadius: CGFloat = 24
    static let peekGap: CGFloat = 8
    static let peekMinWidth: CGFloat = 280
    static let peekMaxWidth: CGFloat = 720
    static let miniSide: CGFloat = 108
    static let miniRadius: CGFloat = 10
    static let miniPadding: CGFloat = 9
    static let miniGap: CGFloat = 10
    static let miniFont: CGFloat = 11
    static let miniLine: CGFloat = 14
    static let miniFade: CGFloat = 18
    static let miniRise: CGFloat = 6
    static let miniVisibleRise = 8          // only the first 8 minis rise
    static let plusPeek: CGFloat = 40
    static let plusPeekGlyph: CGFloat = 17
    static let plusShelfGap: CGFloat = 12
    // Section 6 — a mini under the pointer; section 9 — the + under the pointer and under a press.
    static let miniHoverRise: CGFloat = 4
    static let miniHoverScale: CGFloat = 1.06
    static let miniHoverShadow: Double = 0.18
    static let miniHoverShadowY: CGFloat = 4
    static let miniHoverShadowBlur: CGFloat = 10
    static let miniHoverRoom: CGFloat = 10       // the strip lets a risen mini show this far above and below
    static let shelfFade: CGFloat = 24           // DESIGN.md 6: the strip fades out at an end that has more stickies
    static let plusHoverScale: CGFloat = 1.08
    static let plusPressScale: CGFloat = 0.94
    static let plusPressDim: Double = 0.7        // Reduce Motion: a press dims the + instead of shrinking it
    static let peekShelfMetrics = PeekShelfMetrics(miniSide: miniSide, miniGap: miniGap, padding: peekPadding,
                                                   plusGap: plusShelfGap, plusDiameter: plusPeek,
                                                   minimumWidth: peekMinWidth, maximumWidth: peekMaxWidth)
    static let peekEmptyFont: CGFloat = 13      // "No stickies yet"
    // The first-run hint: "Click to spread" under the minis, in a panel 18 pt taller, for the first three opens.
    static let peekHintHeight: CGFloat = 18
    static let peekHintFont: CGFloat = 11
    static let peekHintOpens = 3
    static func overlayMetrics(minis: Int, hint: Bool, showsBoard: Bool = false) -> OverlayMetrics {
        var metrics = peekShelfMetrics
        if showsBoard { metrics.plusGap += peekBubble + miniGap }
        return OverlayMetrics(windowWidth: 800, windowDepth: 420, peekWidth: PeekShelf.width(minis: minis, metrics: metrics),
                              peekHeight: peekHeight + (hint ? peekHintHeight : 0),
                              peekGap: peekGap, screenMargin: 160, keepAlivePadding: 16, beadWidth: beadWidth,
                              beadHeight: beadHeight)
    }

    // Sections 4 and 5 — bead and drop.
    static let beadWidth: CGFloat = 36
    static let beadHeight: CGFloat = 4
    static let beadOpacity: Double = 0.55
    static let meniscusWidth: CGFloat = 52
    static let meniscusHeight: CGFloat = 12
    static let bulbDiameter: CGFloat = 26
    static let bulbFall: CGFloat = 76        // bulb centre below T: the panel's centre
    static let bulbRadius: CGFloat = 13
    /// Path A: glass shapes closer than this merge into one body. DESIGN.md: start 28, tune 24–36.
    static let dropMergeSpacing: CGFloat = 28
    // The water drop's outline at each beat (LiquidDrop.swift; owner's brief, Nov 12). Points below the edge.
    /// Dome: the bead first deepens into a smooth dome. The belly is still inside it.
    static let dropDome = Liquid(baseHalf: 20, baseDepth: 9, bulbDrop: 1, bulbRadius: 7, neckHalf: 7, tail: 0)
    // The top's signs for a dictated sticky (owner's pick "Round", Nov 18). Each is one half-ellipse cap of water
    // at the edge: the belly is parked above the edge as numbers only (`dropParkedBelly`, `dropParkedBellyRadius`;
    // bulbDrop + 0.6 × bulbRadius ≤ 0, so nothing is softened, and bulbDrop + bulbRadius > 0, so no tail is drawn).
    // Every sign is a change of shape; opacity only rides along.
    static let dropParkedBelly: CGFloat = -12
    static let dropParkedBellyRadius: CGFloat = 19.5
    /// Bud, 32 × 10: a dictation has started; its drop has just left the top.
    static let dropBud = Liquid(baseHalf: 16, baseDepth: 10, bulbDrop: dropParkedBelly,
                                bulbRadius: dropParkedBellyRadius, neckHalf: 0, tail: 0)
    /// Carry, 40 × 10: a sticky is being carried; this is where it can go.
    static let dropCarry = Liquid(baseHalf: 20, baseDepth: 10, bulbDrop: dropParkedBelly,
                                  bulbRadius: dropParkedBellyRadius, neckHalf: 0, tail: 0)
    /// Gulp, 48 × 28: the top takes a sticky in as it lands, then goes back to rest.
    static let dropGulp = Liquid(baseHalf: 24, baseDepth: 28, bulbDrop: dropParkedBelly,
                                 bulbRadius: dropParkedBellyRadius, neckHalf: 0, tail: 0)
    /// Swollen: the belly has come out of the dome and hangs as one round body. The water has drawn in
    /// toward the middle, so it touches the edge over less width than the bead does.
    static let dropSwollen = Liquid(baseHalf: 17, baseDepth: 6, bulbDrop: 13, bulbRadius: 12, neckHalf: 12, tail: 0)
    /// Away, 44 × 22, the open half-ball: let go now and the top takes the sticky. Also the top opening for a
    /// sticky that goes up by itself.
    static let dropAway = Liquid(baseHalf: 22, baseDepth: 22, bulbDrop: dropParkedBelly,
                                 bulbRadius: dropParkedBellyRadius, neckHalf: 0, tail: 0)
    /// The top leans toward a carried sticky (round 4) as a shear: points sideways per point of depth, so the cap
    /// stays one round cap. It grows with the sticky's angle from the top and never reaches this.
    static let dropLeanMax: CGFloat = 0.4
    /// The least drop under the edge the lean's angle is measured from, so a sticky at the edge stays finite and
    /// the open half-ball swings less for small moves inside the away zone.
    static let dropLeanMinDrop: CGFloat = 90
    /// Sagging: the body has started down and a neck is forming.
    static let dropSagging = Liquid(baseHalf: 16, baseDepth: 6.5, bulbDrop: 23, bulbRadius: 12.5, neckHalf: 6, tail: 0)
    /// Pinched: the neck is a thread, about to break.
    static let dropPinched = Liquid(baseHalf: 15, baseDepth: 7, bulbDrop: 35, bulbRadius: 13, neckHalf: 1.25, tail: 0)
    /// The stub left at the edge the moment the thread breaks; it springs back, and out, to the bead.
    static let dropStub = Liquid(baseHalf: 15, baseDepth: 7, bulbDrop: -dropHiddenBelly, bulbRadius: dropHiddenBelly,
                                 neckHalf: 0, tail: 9)
    /// The edge water as it takes the drop back in, at the end of a retract.
    static let dropSwallow = Liquid(baseHalf: 17, baseDepth: 7, bulbDrop: 9, bulbRadius: 10, neckHalf: 10, tail: 0)
    /// The falling drop is longer than wide; it flattens when it lands.
    static let dropStretch = CGSize(width: 22, height: 32)
    /// At rest, and in the stub, the belly sits wholly above the edge, this large.
    static let dropHiddenBelly: CGFloat = 8
    static let dropSoftness: CGFloat = 3.5      // how far the outline is rounded where the parts meet
    static let dropSoftAfter: CGFloat = 4       // the softening is full once the water hangs this far past rest
    static let dropRoundAfter: CGFloat = 4      // the edge water is an ellipse once it hangs this far past rest
    static let dropNeckTaper: CGFloat = 0.3     // the thread is this much thinner at the bulb than at the edge
    static let dropTailHalf: CGFloat = 3
    static let dropFrame = CGSize(width: 80, height: 72)
    /// A fall at least this long takes the whole fall time; a shorter one takes its share.
    static let dropFullFall: CGFloat = 40

    // Section 7.1 — backdrop.
    static let defaultBackdropFrosting = 0.5
    private static let backdropLightOpacity = 0.26
    private static let backdropDarkOpacity = 0.40
    private static let backdropFrostedOpacity = 0.95
    private static let backdropPlainTintOpacity = 0.25

    static func backdropTint(_ scheme: ColorScheme, tint: UInt32? = Preferences.backdropTint) -> Color {
        if let tint { return hex(tint) }
        return scheme == .dark ? .black : hex(0x1A1C24)
    }

    // AppKit offers a fixed material. Below the midpoint fade it into clear glass. Above it add an
    // increasingly opaque fill behind the tint so the last setting still shows the colour picked.
    static func backdropBlurOpacity(_ appearance: BoardBackdropAppearance = .saved) -> Double {
        min(1, appearance.frosting / defaultBackdropFrosting)
    }

    static func backdrop(_ scheme: ColorScheme, appearance: BoardBackdropAppearance) -> Color {
        let opacity = scheme == .dark ? backdropDarkOpacity : backdropLightOpacity
        return backdropTint(scheme, tint: appearance.tint).opacity(opacity * backdropBlurOpacity(appearance))
    }

    static func backdropFrosted(_ scheme: ColorScheme, appearance: BoardBackdropAppearance = .saved) -> Color {
        let strength = max(0, (appearance.frosting - defaultBackdropFrosting) / (1 - defaultBackdropFrosting))
        return backdropPaper(scheme).opacity(backdropFrostedOpacity * strength)
    }

    static func backdropPlainTint(_ scheme: ColorScheme, appearance: BoardBackdropAppearance) -> Color {
        guard let tint = appearance.tint else { return .clear }
        return backdropTint(scheme, tint: tint).opacity(backdropPlainTintOpacity)
    }
    static let washLight: Double = 0.10
    static let washDark: Double = 0.12
    static let washRadiusFactor: CGFloat = 0.9
    static let backdropMaterial: NSVisualEffectView.Material = .fullScreenUI
    // Section 13 — Reduce Transparency backdrop: a flat fill at 96 %, no blur.
    static func backdropPaper(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0x1C1C1E : 0xDCDDE2) }
    static func plainBackdrop(_ scheme: ColorScheme) -> Color { backdropPaper(scheme).opacity(0.96) }

    /// At lower frosting or with a custom tint, the colours behind bare text can vary with the desktop.
    static func needsBackdropTextProtection(_ appearance: BoardBackdropAppearance) -> Bool {
        backdropBlurOpacity(appearance) < 1 || appearance.tint != nil
    }
    static let backdropTextHorizontalPadding: CGFloat = 10
    static let backdropTextVerticalPadding: CGFloat = 5
    // Visual pass block 1: switching workspaces. With more than one board, the open board's colour tints the
    // glass in place of the system accent: its glass tint at these opacities at the source point, fading to 0.
    // Reduce Transparency draws the same wash at half strength over the plain backdrop. Stone has no tint.
    static let boardWashLight: Double = 0.22
    static let boardWashDark: Double = 0.24
    static let plainBoardWashLight: Double = 0.11
    static let plainBoardWashDark: Double = 0.12
    /// One glass tint per board colour, the same in light and dark. Nil: no wash.
    static func boardTint(_ color: NoteColor) -> Color? {
        switch color {
        case .butter: hex(0xF2B705)
        case .peach: hex(0xF5822A)
        case .rose: hex(0xF0507A)
        case .lilac: hex(0x8B6CF0)
        case .sky: hex(0x2F97F0)
        case .mint: hex(0x22B880)
        case .stone: nil
        }
    }

    // Section 7.2 — shoe.
    static let shoeHeight: CGFloat = 44
    static let compactSearchWidth: CGFloat = 132
    static let boardsEditorWidth: CGFloat = 440
    static let boardsEditorHeight: CGFloat = 320
    static let shoeGap: CGFloat = 14
    static let shoeDeckScale: CGFloat = 0.3   // minis shrink to this as the deck squares
    static let searchWidth: CGFloat = 220
    static let searchHeight: CGFloat = 28
    static let searchGlyph: CGFloat = 13
    static let searchGlyphGap: CGFloat = 6
    static let plusShoe: CGFloat = 32
    static let plusShoeGlyph: CGFloat = 14
    static let shoeGlyph: CGFloat = 15
    /// Visual pass, design review: from the toolbar capsule's edge to the ink of its first and of its last control.
    /// The toolbar hugs its controls: no floor, no spare room, the same at both ends, on the board and in the pile.
    static let shoeEndInset: CGFloat = 13
    /// The toolbar's last control, Settings. Its ink is narrower than its 28 pt target, so the target overhangs the
    /// inset (visual pass, design review).
    static let settingsGlyph = "gearshape"
    /// The gear's ink at the toolbar's glyph size, measured once (visual pass, design review): about 17 pt in its
    /// 19 pt frame, centred.
    static let shoeGearInk: CGFloat = symbolInk(settingsGlyph, size: shoeGlyph).width
    /// The toolbar's width rule (visual pass, design review). Its first control is a bubble (a board's, or the pile's
    /// Back) or the magnifier: each one's ink fills its frame. Its last is the gear in its menu target.
    static let shoeLayout = ToolbarLayout(endInset: shoeEndInset, gap: shoeControlSpacing,
                                          leading: .init(target: bubble, ink: bubble),
                                          trailing: .init(target: shoeMenuTarget, ink: shoeGearInk))

    // Visual pass block 1: workspace bubbles. One bubble per board in the shoe (room for 6) and on the peek
    // (room for 4); the open board is a pill with its name in the shoe.
    static let bubbleShoeCapacity = 6
    static let bubblePeekCapacity = 4
    static let bubble: CGFloat = 22
    static let bubbleGap: CGFloat = 6
    static let bubbleLetterFont: CGFloat = 11
    static let bubbleGlyphFont: CGFloat = 10
    static let bubblePillPadding: CGFloat = 9
    static let bubblePillFont: CGFloat = 12
    static let bubblePillNameMax: CGFloat = 84
    static let bubbleAllStroke: Double = 0.28
    static let bubbleStrokeWidth: CGFloat = 1
    static let bubbleContrastStroke: Double = 0.50
    static let bubblePressScale: CGFloat = 0.94
    static let bubblePressDim: Double = 0.7      // Reduce Motion: a press dims a bubble instead of shrinking it
    /// Fills of `Color.primary`: a plain bubble, the pill (and a plain bubble under the pointer), the pill under
    /// the pointer. Increase Contrast raises each one.
    static var bubbleFill: Double { increasedContrast ? 0.18 : 0.10 }
    static var bubbleStrongFill: Double { increasedContrast ? 0.28 : 0.16 }
    static var bubbleStrongestFill: Double { increasedContrast ? 0.34 : 0.22 }
    static let bubbleDividerWidth: CGFloat = 0.5
    static let bubbleDividerHeight: CGFloat = 18
    static let bubbleDividerOpacity: Double = 0.15
    /// The space between the strip, the divider and the search field: the shoe's own control spacing.
    static let shoeControlSpacing: CGFloat = 10
    static let peekBubble: CGFloat = 18
    static let peekBubbleGap: CGFloat = 4
    static let peekBubbleLetterFont: CGFloat = 10
    static let peekBubbleGlyphFont: CGFloat = 10
    /// Four small squares read as "every board". A stack of squares read as a bin at this size.
    static let bubbleAllGlyph = "square.grid.2x2"
    /// The New Board bubble: a plus in a dashed ring, an empty place for one more board.
    static let bubbleAddGlyph = "plus"
    static let bubbleAddDash: [CGFloat] = [2.5, 2.5]
    /// The open board on the peek has no name beside it, so its fill carries the whole signal.
    static var peekBubbleOpenFill: Double { increasedContrast ? 0.46 : 0.34 }
    // Visual pass block 1: switching workspaces. A card moved to another board shrinks to this share of its size
    // on its way into that board's bubble; the bubble then pulses to this scale and back.
    static let boardMoveScale: CGFloat = 0.10
    static let bubblePulseScale: CGFloat = 1.18
    // Visual pass block 1: making and editing boards. New Board asks for the name in a glass capsule under the
    // shoe: a plain bubble with the typed name's first letter, the field, and a round accent button with a check.
    static let boardNameBarWidth: CGFloat = 260
    static let boardNameBarHeight: CGFloat = 40
    static let boardNameBarGap: CGFloat = 8          // under the shoe
    static let boardNameBarInset: CGFloat = 9        // at each end
    static let boardNameBarSpacing: CGFloat = 8      // bubble, field and button
    static let boardNameFont: CGFloat = 13
    static let boardNameButton: CGFloat = 28
    static let boardNameButtonGlyph: CGFloat = 12
    static let boardNameAppearScale: CGFloat = 0.92  // grows to full size from its top-leading corner
    // Visual pass block 2: Reminders. Remind Me… opens a glass bar centred under the sticky, in the format bar's
    // place: a bell, the title as plain text and the name bar's round button with a check; the chosen time in words;
    // a row of time chips; under "Other…" a graphical date picker; and, until Reminders access is granted, one line
    // on privacy. The chosen chip is filled like the open board's pill and carries a tick; the others are quiet.
    static let reminderBarRadius: CGFloat = 14
    static let reminderBarMinWidth: CGFloat = 320
    static let reminderBarGap: CGFloat = 10            // under (or over) the sticky, as the format bar is
    static let reminderBarMargin: CGFloat = 16         // never closer than this to the screen's edges
    static let reminderBarInset: CGFloat = 12          // inside the glass, all round
    static let reminderBarLineGap: CGFloat = 6         // between its lines
    static let reminderBarSpacing: CGFloat = 8         // bell, title and button
    static let reminderBarGlyph = "bell"
    static let reminderBarGlyphFont: CGFloat = 13
    static let reminderBarTitleFont: CGFloat = 13
    static let reminderBarTimeFont: CGFloat = 11
    static let reminderBarPrivacyFont: CGFloat = 11
    static let reminderBarButton: CGFloat = 28
    static let reminderBarButtonGlyph: CGFloat = 12
    static let reminderBarAppearScale: CGFloat = 0.92  // grows to full size from the edge next to the sticky
    static let reminderBarAddingOpacity: Double = 0.5  // dimmed while the add is in flight
    /// The bar shrinks to this share of its size on its way into the card's bell.
    static let reminderPickerGap: CGFloat = 16      // between the month and the time under "Other…"
    static let reminderBarShrinkScale: CGFloat = 0.06
    static let reminderChipHeight: CGFloat = 24
    static let reminderChipFont: CGFloat = 11
    static let reminderChipPadding: CGFloat = 9        // at each end of a chip's words
    static let reminderChipGap: CGFloat = 6
    static let reminderChipSlack: CGFloat = 2          // added to each chip's measured words when the bar is sized
    static let reminderChipTick = "checkmark"
    static let reminderChipTickFont: CGFloat = 9
    static let reminderChipTickGap: CGFloat = 4
    /// Fills of `Color.primary`, as the bubbles': a quiet chip as a plain bubble, the chosen one as the open pill
    /// under the pointer. Increase Contrast raises both and gives every chip the bubbles' edge.
    static var reminderChipFill: Double { bubbleFill }
    /// The words of a quiet chip ("Leave on board", "Cancel", "Clear…", an unchosen time) and the privacy line:
    /// `Color.primary` at this strength. The system's secondary read near 3.8:1 on light glass (visual pass, design
    /// review). Increase Contrast: full primary.
    static var quietChipLabel: Double { increasedContrast ? 1 : 0.85 }
    static var reminderChipChosenFill: Double { bubbleStrongestFill }
    /// The card's bell: as heavy as the pin beside it, in the paper's ink. It pulses once when a reminder arrives.
    static let reminderCardGlyph = "bell.fill"
    static let reminderBellPulseScale: CGFloat = 1.25
    // Visual pass block 4: Done pile. Mark Done is a circled tick, so it reads as "finished", not "confirm"; on Mark
    // Done from a card's foot it fills and pops once, then the card flies into the toolbar's Done control.
    static let doneFilledGlyph = "checkmark.circle.fill"
    static let doneTickPopScale: CGFloat = 1.25
    /// The toolbar's Done control: a capsule in the bubbles' language, holding the tick and the count.
    static let doneControlGlyphFont: CGFloat = 11     // the tick, medium, secondary, as the count
    static let doneControlFont: CGFloat = 11          // the count, medium, secondary
    static let doneControlPadding: CGFloat = 8        // at each end of the capsule
    static let doneControlGap: CGFloat = 4            // between the tick and the count
    static let doneControlAppearScale: CGFloat = 0.6  // the first done sticky: the control grows in from this
    /// Fills of `Color.primary`: the control as a plain bubble, and under the pointer.
    static var doneControlFill: Double { bubbleFill }
    static var doneControlHoverFill: Double { bubbleStrongFill }
    /// Inside the pile: a round Back bubble, the title and its count, and the quiet "Clear…" chip.
    static let donePileBackGlyph = "chevron.backward"
    static let donePileBackGlyphFont: CGFloat = 10    // medium, secondary, as the bubbles' glyphs
    static let donePileTitleFont: CGFloat = 13        // semibold; the count after it in secondary
    static let donePileTitleGap: CGFloat = 5          // between "Done" and its count
    /// A card in the pile, and a done match in search: a filled tick at the bottom-leading corner, as far in as the
    /// pin is from its corner, at the pin's size and strength (`pinGlyph`, `secondaryInk`).
    static let doneCardGlyph = "checkmark.circle.fill"
    static let doneCardNameGap: CGFloat = 5           // a done match's board tag starts this far after the tick
    /// The Delete now confirmation: a glass capsule under the shoe's far edge, as the New Board name bar is under its near
    /// one. Its line, then a quiet "Cancel" chip and a filled "Move" chip (the reminder chips' fills and height).
    static let clearDoneBarHeight: CGFloat = 40
    static let clearDoneBarGap: CGFloat = 8           // under the shoe
    static let clearDoneBarInset: CGFloat = 16        // before the line
    static let clearDoneBarEndInset: CGFloat = 8      // after the last chip: the chips are rounder than the line
    static let clearDoneBarSpacing: CGFloat = 12      // between the line and the chips
    static let clearDoneBarFont: CGFloat = 13
    static let clearDoneBarAppearScale: CGFloat = 0.92 // grows to full size from its top-trailing corner
    // The Edit Boards rows: each board's bubble, then a row of round glass-tint swatches. Stone, which has no
    // tint, is a hollow circle; the chosen swatch carries a ring just outside it.
    static let boardSwatch: CGFloat = 14
    static let boardSwatchGap: CGFloat = 6
    static let boardSwatchStoneStroke: CGFloat = 1
    static let boardSwatchStoneOpacity: Double = 0.28
    static let boardSwatchRingWidth: CGFloat = 1.5
    static let boardSwatchRingOffset: CGFloat = 2
    static let boardSwatchRingOpacity: Double = 0.60
    static let boardDeleteGlyph: CGFloat = 12

    // Section 7.3 — grid.
    static let spreadMetrics = SpreadMetrics(sizes: [264, 232, 204, 180, 160], fallbackSize: 204, gap: 24,
                                             sideMargin: 64, bottomMargin: 48,
                                             gridTopOffset: shoeGap + shoeHeight + 28, opticalCentre: 0.38)

    // Section 8 — paper.
    static func cardRadius(side: CGFloat) -> CGFloat { min(18, max(10, 0.065 * side)) }
    static func cardPadding(side: CGFloat) -> CGFloat { side >= 204 ? 16 : 12 }
    static let topLightDepth: CGFloat = 0.45
    static func topLight(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.05 : 0.10 }
    static func paperEdge(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white.opacity(0.08) : .black.opacity(0.06)
    }
    static let paperEdgeWidth: CGFloat = 0.5
    // A paper that hangs under the pointer while it listens reads apart from a sticky of its own colour under it
    // (the owner's note of Nov 18): a fine ink line, on top of the lifted shadow. Increase Contrast keeps its own
    // stronger edge.
    static let hangingEdge: Double = 0.22
    static let hangingEdgeWidth: CGFloat = 0.75
    static func contactShadow(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.30 : 0.12 }
    static func ambientShadow(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.40 : 0.16 }
    static let contactShadowY: CGFloat = 1
    static let contactShadowBlur: CGFloat = 2
    static let ambientShadowY: CGFloat = 10
    static let ambientShadowBlur: CGFloat = 22
    // A carried card (SPATIAL.md 4.1, DESIGN.md 8.1 "Shadow lifted" and 8.4 "Carried").
    static let dragThreshold: CGFloat = 4
    static func tearOffMargin(cardWidth: CGFloat) -> CGFloat { cardWidth }
    static let carriedScale: CGFloat = 1.05
    static let carriedZ: Double = 50
    // Swap on drop (SPATIAL.md 4.5, DESIGN.md 8.4 "Ready to trade" and "Landing mark").
    static let readyZ: Double = 10               // the card ready to trade, and on its way home at the drop
    static let pointedZ: Double = 5              // the card the pointer is on, in front of the stickies that cover it
    static let landingMarkPaper: Double = 0.50   // the ghost: the landing card's paper at 50 % (design review, Nov 17)
    static let landingMarkPaperDark: Double = 0.55
    static let landingMarkEdge: Double = 0.22    // a 1 pt edge in ink at 22 % (Increase Contrast: ink 40 %)
    static let landingMarkEdgeWidth: CGFloat = 1
    static let tradeGlyph = "arrow.left.arrow.right"
    static let tradeGlyphShare: CGFloat = 0.11   // of the card's side, semibold
    static let tradeGlyphMinimum: CGFloat = 18
    /// The glyph's ink: 80 %, and 85 % with Increase Contrast.
    static var tradeGlyphInk: Double { increasedContrast ? 0.85 : 0.80 }
    // The trade badge: on the carried card's top edge while a trade is ready, so the cue is where the eye is.
    static let tradeBadgeSize: CGFloat = 26      // a circle, centred on the carried card's top edge, in the accent colour
    static let tradeBadgeGlyph: CGFloat = 12     // `tradeGlyph`, white, semibold
    static let tradeBadgeShadowShare: CGFloat = 1.0 / 3  // the lifted-card shadow at a third of its strength
    static let tradeBadgeStartScale: CGFloat = 0.6       // it comes and goes from this scale, and transparent
    static let tradeBadgePlace: CGFloat = 0.5    // along the top edge from the leading corner: the centre (owner, Nov 17)
    static func liftedShadow(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.46 : 0.20 }
    static let liftedShadowY: CGFloat = 16
    static let liftedShadowBlur: CGFloat = 32
    /// Within this distance of the shoe or the bottom, the board scrolls under a carried card.
    static let edgeScrollZone: CGFloat = 56
    /// Room around the lifted shadow's picture: it reaches further than the shadow at rest.
    static let liftShadowMargin: CGFloat = 64
    /// Room around a card bitmap so its baked shadow is not clipped.
    static let snapshotMargin: CGFloat = 36
    static let cardTitleFontDelta: CGFloat = 2  // preview size = editor size − 2
    /// The Text size setting: 13, 15 or 17.
    static var editorFont: CGFloat { Preferences.textSize.points }
    static var cardPreviewFont: CGFloat { max(12, editorFont - cardTitleFontDelta) }
    static let cardOverflowFade: CGFloat = 28
    // Section 8.3 — type on paper.
    static let tickedInk: Double = 0.55          // a ticked line: struck through, ink 55 %
    static let checkGlyphInk: Double = 0.70      // the checklist circle
    static let checkGlyphScale: CGFloat = 1.05   // 1.05 em
    static let checkColumn: CGFloat = 1.6        // em: the circle and the gap before the words
    static let tagScale: CGFloat = 0.85          // a tag: 0.85 em, medium weight, in a capsule
    static let tagFill: Double = 0.10
    static let tagReach: CGFloat = 3             // the capsule reaches this far past the tag's letters
    static let highlightRadius: CGFloat = 2
    // Section 7.5 — a card under the pointer.
    static let hoverScale: CGFloat = 1.03
    static let hoverRise: CGFloat = 3
    static let pressScale: CGFloat = 0.98
    static let footerHeight: CGFloat = 32
    static let footerFade: CGFloat = 12          // the writing fades out over this, above the footer
    static let footerFont: CGFloat = 11
    static let footerGlyph: CGFloat = 12
    static let doneGlyph = "checkmark.circle"    // visual pass block 4: "finished", not "confirm"
    static let restoreDoneGlyph = "arrow.uturn.backward"
    static let reminderGlyph = "bell"
    static let footerTarget: CGFloat = 28        // section 13: every target is at least 28 pt
    static let stickyButtonTextInset: CGFloat = outFootGlyphGap
    static let stickyButtonHighlightInset: CGFloat = (footerHeight - footerTarget) / 2
    static let stickyArrowLabelShift: CGFloat = 0.5

    /// Optical offsets in left-to-right layout. Mirror the horizontal component with the system symbol.
    static func stickyGlyphOffset(_ symbol: String) -> CGSize {
        switch symbol {
        case "arrow.down": CGSize(width: 0, height: -0.5)
        case "arrow.up", "pin", "pin.fill": CGSize(width: 0, height: 0.5)
        case "arrow.uturn.backward": CGSize(width: -0.5, height: -0.5)
        case "chevron.backward": CGSize(width: 0.75, height: 0)
        default: .zero
        }
    }
    /// The last glyph's own margin inside its target, taken off the trailing padding. Measured at 12 pt medium
    /// (visual pass block 4): the circled tick's ink is 7.5 pt in from its target's edge, so at 6.5 its ink sits 1 pt
    /// inside the padding, as the leading words' first letter does ("D" and "2" start about 1 pt in). At 8 the
    /// circle sat 0.5 pt nearer the edge than the padding.
    static let footerTrailingPull: CGFloat = 6.5
    static let footerSwatch: CGFloat = 18
    static let swatchEdge: Double = 0.22
    static let swatchEdgeWidth: CGFloat = 1
    static let settingsSwatch: CGFloat = 12       // the swatch beside each paper's name in Settings, Sticky colours
    static let swatchCheck: CGFloat = 0.5        // the check's size, as a share of the swatch
    static let reducedHoverEdge: Double = 0.30   // section 13: with Reduce Motion the edge darkens instead of a lift
    static let reducedHoverEdgeWidth: CGFloat = 1
    // Section 7.5 — a deleted card drops, shrinks and fades.
    static let deleteDrop: CGFloat = 24
    static let deleteScale: CGFloat = 0.8
    // Section 7.5 — the keyboard's selection ring: a 3 pt accent stroke, 3 pt outside the card.
    static let selectionRingWidth: CGFloat = 3
    static let selectionRingGap: CGFloat = 3
    static let selectionRevealMargin: CGFloat = 16  // a card chosen by key is scrolled this clear of the shoe and the bottom
    // Section 8.5 — Ctrl-Tab: the open sticky slides this far as it goes, and the next comes in from as far.
    static let stepSlide: CGFloat = 40
    // The first-launch tutorial: a sticky in the corner of the screen whose checklist ticks itself.
    static let tutorialWidth: CGFloat = 280
    static let tutorialPadding: CGFloat = 16
    static let tutorialMargin: CGFloat = 24      // from the screen's corner; also the room its shadow needs
    // The card grows upwards inside this window. The tallest card is a replay's last page with the Mac's refusal
    // of the login item under the switch: 626 pt, and the margin under it (the `tutorial` pictures print each
    // card's height). A taller card is not cut off: it scrolls (`TutorialController`).
    static let tutorialHeightRoom: CGFloat = 652
    static let tutorialTitle: CGFloat = 15
    static let tutorialText: CGFloat = 13
    static let tutorialHint: CGFloat = 11
    static let tutorialButton: CGFloat = 12
    static let tutorialButtonInset: CGFloat = 10
    static let tutorialTitleGap: CGFloat = 12
    static let tutorialRowGap: CGFloat = 9
    static let tutorialGlyphGap: CGFloat = 8
    static let tutorialHintGap: CGFloat = 2
    static let tutorialSwitchGap: CGFloat = 6    // between a step's words and the switch that belongs to it
    static let tutorialSwitchInk: Double = 0.62  // the switch is drawn in the paper's ink, not the system's blue
    static let tutorialSwitchOffInk: Double = 0.22
    static let tutorialSwitchWidth: CGFloat = 28
    static let tutorialSwitchHeight: CGFloat = 16
    static let tutorialSwitchInset: CGFloat = 2
    static let tutorialFooterGap: CGFloat = 6
    static let tutorialLoginGap: CGFloat = 14    // above the last page's switch: it is set apart from the ticked steps
    static let tutorialLaterInk: Double = 0.40   // the circle of a step that is not yet the owner's
    static let tutorialRise: CGFloat = 12        // it comes up this far as it appears
    // Visual pass block 7: the tutorial's More to try. Under the steps (folded into "The basics" once they are
    // done), a hint-style line and four rows, set apart from the steps as the login switch is.
    static let tutorialMoreGap: CGFloat = 14
    static let pinClearance: CGFloat = 12        // the title stops short of the pin
    static let miniPinGlyph: CGFloat = 9
    static let miniPinInset: CGFloat = 5
    static let miniPinClearance: CGFloat = 8
    /// What to add between lines so that baselines sit `lineHeight` apart.
    @MainActor static func lineExtra(size: CGFloat, lineHeight: CGFloat) -> CGFloat {
        max(0, lineHeight - naturalLineHeight(size))
    }
    @MainActor private static var naturalHeights: [CGFloat: CGFloat] = [:]
    @MainActor static func naturalLineHeight(_ size: CGFloat) -> CGFloat {
        if let known = naturalHeights[size] { return known }
        let height = NSLayoutManager().defaultLineHeight(for: NSFont.systemFont(ofSize: size))
        naturalHeights[size] = height
        return height
    }
    @MainActor private static var markerWidths: [String: CGFloat] = [:]
    /// How wide the column of a list marker is. A wrapped line starts under the words, not under the marker.
    @MainActor static func markerWidth(_ marker: ListMarker, size: CGFloat) -> CGFloat {
        if marker.kind == .checkbox { return ceil(checkColumn * size) }
        let key = "\(size) \(marker.text)"
        if let known = markerWidths[key] { return known }
        let width = ceil((marker.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width)
        markerWidths[key] = width
        return width
    }
    /// The column a numbered list's words start at: as wide as its widest number with its dot and space, so the
    /// words after "1.", "2." and "10." line up. The checklist's column is one width for the same reason.
    @MainActor static func numberColumn(_ numbers: [Int], size: CGFloat) -> CGFloat {
        numbers.reduce(0) { max($0, markerWidth(.number($1), size: size)) }
    }
    /// How wide a list line's marker column is shown. A numbered line takes its whole list's column.
    @MainActor static func listColumn(_ marker: ListMarker, numbers: [Int]?, size: CGFloat) -> CGFloat {
        if marker.kind == .number, let numbers { return numberColumn(numbers, size: size) }
        return markerWidth(marker, size: size)
    }

    // Section 8.5 — Focus placeholders, exact design sizes; Fable owns visual tuning at M13.
    static let focusMetrics = FocusMetrics(widthFraction: 0.34, minimumWidth: 400, maximumWidth: 560,
                                          minimumHeightRatio: 0.82, maximumHeightFraction: 0.72, verticalOffset: 20)
    static let focusRadius: CGFloat = 18
    static let focusPadding: CGFloat = 22
    /// The editor sets its first line this far lower than a card does: its taller lines keep their extra room on top.
    static var editorFirstLineDrop: CGFloat { editorLineHeight * editorFont - naturalLineHeight(editorFont) }
    static let focusScrimLight: Double = 0.22
    static let focusScrimDark: Double = 0.34
    static let editorLineHeight: CGFloat = 1.35
    static let editorHighlightOpacity: CGFloat = 0.14
    // Section 10 — the settings window.
    static let settingsWidth: CGFloat = 520
    static let settingsCommandGap: CGFloat = 16      // "What you can say": between the words to say and what they give
    static let settingsCommandRowGap: CGFloat = 4    // between its rows
    static let settingsPadding: CGFloat = 16
    static let sampleHeight: CGFloat = 200       // the live sample at the top of the Appearance tab
    static let sampleSide: CGFloat = 148
    static let sampleTilt: Double = 2.5
    static let sampleDesktop = [Color(red: 0.36, green: 0.52, blue: 0.78), Color(red: 0.70, green: 0.50, blue: 0.72),
                                Color(red: 0.95, green: 0.70, blue: 0.52)]
    // The sample's desktop has two windows, as shares of its width and height. The backdrop's blur softens them,
    // so the frosting slider's two ends look different in Settings.
    static let sampleWindows = [CGRect(x: 0.05, y: 0.14, width: 0.34, height: 0.58),
                                CGRect(x: 0.66, y: 0.30, width: 0.29, height: 0.56)]
    static let sampleWindowRadius: CGFloat = 8
    static let sampleWindowOpacity = 0.55
    static let sampleBlur: CGFloat = 12          // at the original frosting and above; none at "Clear"
    static let checkboxSlop: CGFloat = 6          // placeholder: the click target reaches this far around a checkbox
    static func editorInk(dark: Bool) -> NSColor { NSColor(ink(dark ? .dark : .light)) }
    static func editorAttributes(dark: Bool) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .natural
        paragraph.baseWritingDirection = .natural
        // Every line is 1.35 em tall, whatever is on it: a tag's smaller letters must not pull lines together.
        paragraph.minimumLineHeight = editorLineHeight * editorFont
        paragraph.maximumLineHeight = editorLineHeight * editorFont
        return [.font: NSFont.systemFont(ofSize: editorFont), .foregroundColor: editorInk(dark: dark),
                .paragraphStyle: paragraph]
    }

    // Sections 7.5, 8.4 and 8.5 — card actions (M7). Sizes DESIGN.md gives are exact; the ones marked
    // "placeholder" are not in the design yet and wait for the M13 design pass.
    static let pinGlyph: CGFloat = 11             // 8.4: pin.fill, 11 pt, ink 68 %, top-trailing
    static let pinSymbol = "pin.fill"
    /// Visual pass, design review: the ink between neighbouring marks in a card's top-trailing corner (the pin, the
    /// bell, the out mark). Was 2.5 pt. The title's own room beside the pin stays `pinClearance`.
    static let cornerMarkGap: CGFloat = 4
    /// Each corner mark's trailing padding past the pin's inset: the pin's, the bell's and the out mark's, each
    /// `cornerMarkGap` of ink past the mark before it, for the marks this card shows (visual pass, design review).
    @MainActor static func cornerMarkOffsets(pinned: Bool, bell: Bool) -> (bell: CGFloat, out: CGFloat) {
        var marks: [CornerMarks.Mark] = []
        if pinned { marks.append(cornerMark(pinSymbol)) }
        if bell { marks.append(cornerMark(reminderCardGlyph)) }
        marks.append(cornerMark(outMarkGlyph))
        let offsets = CornerMarks.offsets(marks, gap: cornerMarkGap)
        let bellOffset = pinned && bell ? offsets[1] : 0
        // Without a pin and a bell the out mark is first and sits in the corner, as the pin does.
        return (bellOffset, offsets.last ?? 0)
    }
    @MainActor private static var cornerMarks: [String: CornerMarks.Mark] = [:]
    @MainActor private static func cornerMark(_ symbol: String) -> CornerMarks.Mark {
        if let known = cornerMarks[symbol] { return known }
        let ink = symbolInk(symbol, size: pinGlyph)
        let mark = CornerMarks.Mark(frame: ink.frame, inkLeading: ink.leading, inkTrailing: ink.frame - ink.leading - ink.width)
        cornerMarks[symbol] = mark
        return mark
    }
    /// A symbol's frame width as SwiftUI lays it out, and where its ink is in it: drawn once into a bitmap at 4x and
    /// read back, because a symbol's frame has margins of its own (visual pass, design review).
    static func symbolInk(_ symbol: String, size: CGFloat, weight: NSFont.Weight = .regular)
        -> (frame: CGFloat, leading: CGFloat, width: CGFloat) {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight)) else {
            return (size, 0, size)
        }
        let scale = symbolInkScale
        let wide = Int(ceil(image.size.width * scale)), high = Int(ceil(image.size.height * scale))
        guard wide > 0, high > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else {
            return (image.size.width, 0, image.size.width)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: wide, height: high))
        NSGraphicsContext.restoreGraphicsState()
        var first = wide, last = -1
        for x in 0..<wide {
            for y in 0..<high where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > symbolInkAlpha {
                first = min(first, x)
                last = max(last, x)
                break
            }
        }
        guard last >= first else { return (image.size.width, 0, image.size.width) }
        return (image.size.width, CGFloat(first) / scale, CGFloat(last + 1 - first) / scale)
    }
    private static let symbolInkScale: CGFloat = 4     // the bitmap a symbol's ink is read from, per point
    private static let symbolInkAlpha: CGFloat = 0.3   // a pixel at least this opaque is ink
    static let pinInset: CGFloat = 8              // placeholder
    static let formatBarHeight: CGFloat = 40      // 8.5
    static let formatBarOffset: CGFloat = 10      // 8.5: 10 pt under the editor
    /// Room around a floating sticky's bar inside its own panel, for the bar's shadow. The shadow fades out about
    /// its whole blur past its drop (measured in the `formatbar` pictures: half the blur left a cut line).
    static let formatBarRoom: CGFloat = plainChromeShadowBlur + plainChromeShadowY
    static let formatBarRise: CGFloat = 6         // 8.5: rises 6 pt as it fades in
    static let formatBarTarget: CGFloat = 28      // 8.5: 28 pt targets
    static let formatBarGap: CGFloat = 4          // 8.5: 4 pt apart
    static let formatBarGlyph: CGFloat = 13       // placeholder
    static let formatBarInset: CGFloat = 8        // placeholder
    static let formatBarActiveRadius: CGFloat = 6 // placeholder
    static let formatBarDot: CGFloat = 16         // the colour dot
    static let formatBarSwatch: CGFloat = 22      // 8.5: seven 22 pt swatches
    static let formatBarRule: CGFloat = 16        // placeholder: height of the group dividers
    static let toastHeight: CGFloat = 40          // placeholder
    static let shoeMenuTarget: CGFloat = 28       // the arrange and tag menus' click targets
    static let toastInset: CGFloat = 16           // placeholder
    static let toastBottom: CGFloat = 48          // placeholder: same as the grid's bottom margin

    /// The seven papers of DESIGN.md 8.2: (light, dark).
    static let papers: [(light: Color, dark: Color)] = [
        (hex(0xFBE48A), hex(0x574219)),   // Butter. Dark was #4E4318, which read olive; warmed at M13 as the design allows.
        (hex(0xFFD1A8), hex(0x602F20)),   // Peach
        (hex(0xFFC4CE), hex(0x572C36)),   // Rose
        (hex(0xDDCEFF), hex(0x3D3463)),   // Lilac
        (hex(0xBFE0FF), hex(0x20405F)),   // Sky
        (hex(0xBEEBD1), hex(0x1F4B37)),   // Mint
        (hex(0xECE9E3), hex(0x3A3937))    // Stone
    ]
    static let paperNames = ["Butter", "Peach", "Rose", "Lilac", "Sky", "Mint", "Stone"]
    static func paper(_ index: Int, _ scheme: ColorScheme) -> Color {
        let pair = papers[index % papers.count]
        return scheme == .dark ? pair.dark : pair.light
    }

    static func ink(_ scheme: ColorScheme) -> Color { scheme == .dark ? hex(0xF3EFE6) : hex(0x1D1B16) }
    /// Dates, glyphs and placeholders. Section 13: with Increase Contrast it rises from 68 % to 85 %.
    static var secondaryInk: Double { increasedContrast ? 0.85 : 0.68 }
    // Section 13 — Increase Contrast.
    static var increasedContrast: Bool {
        #if DEBUG
        // For the still pictures: the look can be photographed without changing the Mac's own setting.
        if UserDefaults.standard.bool(forKey: "ZtickiesFilmContrast") { return true }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    static let contrastEdge: Double = 0.40           // stickies: a 1 pt ink stroke at 40 %
    static let contrastEdgeWidth: CGFloat = 1
    static let contrastChromeEdgeWidth: CGFloat = 1  // glass: a 1 pt label-colour stroke
    static let moreGlyph: CGFloat = 12               // the "more" glyph that replaces the fade on a long sticky

    // Section 9 — + glyph is ink when the accent is light (luminance above 0.6), else white.
    static let plusInkLuminance: Double = 0.6

    // Sections 6 and 13 — chrome under Reduce Transparency or with the plain surface.
    static let plainChromeFill = Color(nsColor: .windowBackgroundColor)
    static let plainChromeStroke = Color(nsColor: .separatorColor)
    static let plainChromeStrokeWidth: CGFloat = 1
    static let plainChromeShadow = Color.black.opacity(0.22)
    static let plainChromeShadowY: CGFloat = 12
    static let plainChromeShadowBlur: CGFloat = 36

    // M2 keyboard probe, now the shoe's search field.
    static let placeholderSurface = Color(nsColor: .windowBackgroundColor)
    static let placeholderInk = Color.primary
    static let placeholderFont: CGFloat = 13

    // Debug Motion Lab window.
    static let motionLabSize = CGSize(width: 380, height: 640)
    static let motionLabMargin: CGFloat = 24

    // Dictation, Ztickies closed (INTEGRATIONS 2.3 "Closed", 2.6, 2.7): a glass drop, and under it a slip of
    // sticky paper in the colour the new sticky will have. Sizes marked "ours" are not in the design.
    static let listeningDrop: CGFloat = 44           // the drop, its top `listeningDropGap` under T
    static let listeningDropGap: CGFloat = 8
    static let listeningBarWidth: CGFloat = 3        // three bars
    static let listeningBarGap: CGFloat = 3          // ours
    /// Each bar at silence. Uneven and taller than wide, so three quiet bars never read as "•••".
    static let listeningBarRest: [CGFloat] = [6, 8, 7] // ours; the design's 4 pt bars at rest looked like three dots
    static let listeningBarHigh: CGFloat = 16        // height at full loudness
    static let listeningBarShares: [CGFloat] = [0.62, 1.0, 0.78] // ours: each bar's share of the loudness; uneven, as a voice is
    static let listeningGlyph = "mic.fill"           // before any sound
    static let listeningGlyphSize: CGFloat = 16      // ours
    // Visual pass block 3: one dictation indicator. Processing is the bars moving by themselves (`ListeningBars`).
    static let listeningWaveReach: CGFloat = 0.85    // how far up a bar goes, as a share of full loudness
    static let listeningWaveDim: Double = 0.35       // Reduce Motion: a bar dims to this and comes back
    static let listeningKeptGlyph = "checkmark"      // ours: in place of the bars while a saved slip is kept; semibold, as heavy as the bars
    /// Loudness (0 to 1, smoothed) at which the drop counts as having heard a sound: the glyph gives way to the bars.
    static let listeningSoundFloor: Double = 0.04    // ours
    // The last 30 s: a ring round the bars that empties (INTEGRATIONS 2.4). The bars stay: they say it can hear you.
    static let listeningRingInset: CGFloat = 3       // ours: from the drop's edge
    static let listeningRingWidth: CGFloat = 2       // ours
    static let listeningRingTrack: Double = 0.16     // ours: the emptied part of the ring, as a share of the ink
    static let listeningSlipWidth: CGFloat = 320
    static let listeningSlipRadius: CGFloat = 14
    /// A short slip takes a smaller radius, as paper does in DESIGN 8.1, or one line would be a pill:
    /// this share of its height, never under `listeningSlipRadiusLow`, never over `listeningSlipRadius`.
    static let listeningSlipRadiusShare: CGFloat = 0.25 // ours
    static let listeningSlipRadiusLow: CGFloat = 10
    static let listeningSlipGap: CGFloat = 8         // under the drop
    static let listeningSlipLines = 6                // then the top lines scroll away
    static let listeningSlipFont: CGFloat = 13       // ours
    static let listeningSlipLine: CGFloat = 18       // ours: baseline to baseline
    static let listeningSlipPadding: CGFloat = 12    // ours
    /// Words that may still change: the app's secondary ink (68 %, more under Increase Contrast).
    static var listeningProvisionalInk: Double { secondaryInk }
    /// The slip hangs a little askew, like the loose paper in the grid: degrees at "A little", none when Off.
    static let listeningSlipTilt: Double = -0.7
    static let listeningChipHeight: CGFloat = 36     // ours: in the slip's place, as wide as the slip
    static let listeningChipRadius: CGFloat = 18     // ours: half the height, a pill, to go with the round drop
    static let listeningChipFont: CGFloat = 12       // ours
    static let listeningChipPadding: CGFloat = 16    // ours
    static let listeningChipMinimumScale: CGFloat = 0.9 // ours: a long chip line shrinks this far before it is cut
    static let listeningChipButtonWidth: CGFloat = 136 // ours: the button's place at the chip's trailing end
    static let listeningMargin: CGFloat = 36         // room in the window around the slip, for its tilt and its whole shadow
    /// On the glass: the bars, the glyph, the countdown and a chip's words.
    static let listeningInk = Color.primary
    static var listeningSlipMaxHeight: CGFloat {
        CGFloat(listeningSlipLines) * listeningSlipLine + 2 * listeningSlipPadding
    }
    static var listeningMetrics: ListeningMetrics {
        ListeningMetrics(dropSize: listeningDrop, dropGap: listeningDropGap, slipWidth: listeningSlipWidth,
                         slipGap: listeningSlipGap, slipMaxHeight: listeningSlipMaxHeight,
                         chipHeight: listeningChipHeight, chipButtonWidth: listeningChipButtonWidth,
                         margin: listeningMargin)
    }

    // Out sticky (docs/plans/2026-11-17-dictated-sticky-stays.md): a dictated sticky that stays out over the
    // other apps after the save (design 5.1). Values the design gives none for are marked placeholders.
    static let outWidth: CGFloat = 264
    static let outPadding: CGFloat = 12
    static let outFont: CGFloat = 13                 // the slip's size
    static let outFontWeight: Font.Weight = .semibold
    static let outPreviewFont = NSFont.systemFont(ofSize: outFont, weight: .semibold)
    static let outLine: CGFloat = 18                 // the slip's line, baseline to baseline
    static let outLines = 13                         // then the oldest lines leave under a one-line fade at the top
    static var outMinHeight: CGFloat { outLine + 2 * outPadding }                        // 42
    static var outMaxHeight: CGFloat { CGFloat(outLines) * outLine + 2 * outPadding }   // 258
    static let outRadiusShare: CGFloat = 0.25        // a quarter of the height...
    static let outRadiusLow: CGFloat = 10            // ...never under 10...
    static let outRadiusHigh: CGFloat = 17           // ...never over 17
    static let outDrop: CGFloat = 28                 // a glass circle centred on the paper's top edge
    static let outDropGap: CGFloat = 18              // the drop's top under the pointer's tip
    static let outBarWidth: CGFloat = 3
    /// Each bar at silence. Uneven, as in the 44 pt drop, so three quiet bars never read as "•••".
    static let outBarRest: [CGFloat] = [4, 6, 5]
    static let outBarHigh: CGFloat = 11              // at full loudness
    static let outBarGap: CGFloat = 2                // the 44 pt drop's 3 is too wide for three bars in 28 pt
    // Each bar's share is the listening drop's (`listeningBarShares`).
    // The countdown ring, scaled down with the drop: closer to its edge and thinner than the 44 pt drop's.
    static let outRingInset: CGFloat = 2
    static let outRingWidth: CGFloat = 1.5
    static let outGlyphSize: CGFloat = 11            // the microphone, the tick and the up arrow
    static let outGlyphWeight: Font.Weight = .semibold
    static let outGoUpGlyph = "arrow.up"             // the tick is `listeningKeptGlyph`, the microphone `listeningGlyph`
    static let outMargin: CGFloat = 16               // from the left, right and bottom of the visible area
    static let outTopGap: CGFloat = 8                // the drop's top never above T + 8
    static let outAboveGap: CGFloat = 12             // no room below: the paper's bottom this far above the tip
    static let outFootHeight: CGFloat = 28           // a line at the bottom of the paper, inside it; the paper grows this much
    static let outFootTarget: CGFloat = 28           // each target at least this high
    static let outFootFont: CGFloat = 11             // ink at `secondaryInk`
    static let outFootFontWeight: Font.Weight = .medium
    static let outFootPutAwayGlyph = "arrow.up"
    static let boardFootPinGlyph = "arrow.down"
    static let boardFootMinimumTitleScale: CGFloat = 0.85
    static let boardFootMinimumLeadingInset = stickyButtonHighlightInset
    static let outFootGlyphSize: CGFloat = footerGlyph // a card's foot glyph size; weight `outFootFontWeight`
    static let outFootGlyphGap: CGFloat = 5          // between the arrow and "Put away", so they read as one item
    /// Visual pass block 4: Done is the circled tick (`doneGlyph`) and the word, `outFootGlyphGap` apart, as far in
    /// from the trailing edge as "Put away" is from the leading one. Measured once, for the foot's targets.
    static let outFootDoneWidth: CGFloat = {
        let glyph = NSImage(systemSymbolName: doneGlyph, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: outFootGlyphSize, weight: .medium))?
            .size.width ?? outFootGlyphSize
        let word = ("Done" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: outFootFont, weight: .medium)])
        return ceil(glyph + outFootGlyphGap + word.width)
    }()
    static let outHintWidth: CGFloat = 264
    static let outHintGap: CGFloat = 8               // under the paper
    static let outHintFont: CGFloat = 12
    static let outHintTimes = 3                      // the first three fresh stickies only (`Preferences.dictationHints`)
    static let outHintLine: CGFloat = 16             // line height for the 12 pt words
    static let outHintPadding: CGFloat = 7           // top and bottom; leading and trailing are `outPadding`
    /// Two lines on a small sheet of glass: one sentence per line.
    static var outHintHeight: CGFloat { 2 * outHintLine + 2 * outHintPadding } // 46
    static let outHintText = "Leave it and it goes back up.\nClick it to keep it here."
    static let outAwayHalfWidth: CGFloat = 110       // the away zone: this far left or right of A...
    static let outAwayDepth: CGFloat = 72            // ...and the pointer above T + 72
    static let outAwayDrop: CGFloat = 44             // the bead opened in the away zone
    static let outReadyScale: CGFloat = 0.92         // the sticky while it is ready to go up
    // Pointed at, carried and the drag threshold are a card's: `hoverScale`, `hoverRise`, `carriedScale`,
    // `dragThreshold`. The top's carry shape is `dropCarry`; the flight's panel reaches it (`outBeadWidth` by
    // `outBeadHeight`, the core's `beadWidth` and `beadHeight`).
    static var outBeadWidth: CGFloat { 2 * dropCarry.baseHalf }   // 40
    static var outBeadHeight: CGFloat { dropCarry.baseDepth }     // 10
    static let outRoom: CGFloat = liftShadowMargin   // ours: room around the paper in its panel, for the shadow and the swing
    static var outStickyMetrics: OutStickyMetrics {
        OutStickyMetrics(width: outWidth, padding: outPadding, line: outLine, lines: outLines, dropSize: outDrop,
                         dropGap: outDropGap, aboveGap: outAboveGap, margin: outMargin, topGap: outTopGap,
                         footHeight: outFootHeight, hintGap: outHintGap, hintHeight: outHintHeight,
                         awayHalfWidth: outAwayHalfWidth, awayDepth: outAwayDepth, room: outRoom,
                         radiusShare: outRadiusShare, radiusLow: outRadiusLow, radiusHigh: outRadiusHigh,
                         beadWidth: outBeadWidth, beadHeight: outBeadHeight)
    }

    // Dictation on the open board (docs/plans/2026-11-18-open-board-pointer.md 2 and 3; plan section 8). Start
    // values for the look pass. The hanging paper's type, padding, radius and shadow are the out sticky's above
    // (`outFont`, `outFontWeight`, `outLine`, `outPadding`, `outRadiusShare`, `outRadiusLow`, `outRadiusHigh`).
    // On the glass the drop's top is 18 pt under the tip: `boardPaperBelowGap` less half of `boardDrop`.
    static let boardDrop: CGFloat = 28               // on a card, the editor or the hanging paper's top edge
    static let boardPaperBelowGap: CGFloat = 32      // the paper's top edge under the pointer's tip
    static let boardPaperAboveGap: CGFloat = 12      // no room below: the paper's bottom edge this far above the tip
    static let boardPaperMargin: CGFloat = 16        // from the board's left, right, top and bottom edges
    static let boardPaperToolbarGap: CGFloat = 8     // under the toolbar, where the paper overlaps its width
    static let boardPaperLeastHeight: CGFloat = 42   // one line; it grows to the card side
    /// The new words on a card take a card's body type: the card's size and line, at this weight (`StickyText`'s
    /// lines after the title).
    static let boardCardWordsWeight: Font.Weight = .regular
    static var boardPaperMetrics: BoardPaperMetrics {
        BoardPaperMetrics(dropSize: boardDrop, belowGap: boardPaperBelowGap, aboveGap: boardPaperAboveGap,
                          margin: boardPaperMargin, toolbarGap: boardPaperToolbarGap,
                          leastHeight: boardPaperLeastHeight)
    }

    // Visual pass block 5: tear-off and Keep on Screen. The "out" glyph: a sticky that has left for the screen.
    static let outMarkGlyph = "arrow.up.forward.square"
    /// The tear-off hint: the trade badge's family, a capsule of its height, accent and shadow, at the centre of the
    /// carried card's top edge, upright: the out glyph and the words in white.
    static let tearBadgeText = "Keep on Screen"
    static let tearBadgeFont: CGFloat = 11            // semibold, white
    static let tearBadgeGlyphFont: CGFloat = 11       // `outMarkGlyph`, semibold, white
    static let tearBadgeGap: CGFloat = 5              // between the glyph and the words
    static let tearBadgePadding: CGFloat = 10         // at each end of the capsule
    static let tearBadgeScreenMargin: CGFloat = 8     // never closer to the screen's edges than this
    static let tearBadgeWidth: CGFloat = {
        let words = (tearBadgeText as NSString)
            .size(withAttributes: [.font: NSFont.systemFont(ofSize: tearBadgeFont, weight: .semibold)]).width
        let glyph = NSImage(systemSymbolName: outMarkGlyph, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: tearBadgeGlyphFont, weight: .semibold))?
            .size.width ?? tearBadgeGlyphFont
        return ceil(2 * tearBadgePadding + glyph + tearBadgeGap + words)
    }()
    /// While the hint shows the carried card rises a little more: this over the carry's scale, and a second lifted
    /// shadow at this strength under the first.
    static let tearOffLiftScale: CGFloat = 1.03
    static let tearOffShadowBoost: Double = 0.5
    /// A card whose sticky is on screen is a ghost of itself, as the trade's landing mark: its paper and writing at
    /// this strength, a 1 pt ink edge, no lifted shadow, and the out glyph in its top-trailing corner (the pin's size
    /// and inset, ink at `secondaryInk`). Increase Contrast: paper at 70 %, edge at 40 % (`contrastEdge`).
    /// Visual pass, design review: raised from 55 % (dark 60 %) in 0.05 steps until the writing reads at least 4.9:1
    /// on the ghost's own paper for the worst paper (Rose in light 5.09:1, Butter in dark 5.35:1), both laid at this
    /// strength over the plain backdrop. Increase Contrast keeps its 70 %.
    static var outGhostPaper: Double { 0.70 }
    static var outGhostPaperDark: Double { 0.70 }
    static var outGhostEdge: Double { increasedContrast ? contrastEdge : 0.22 }
    static let outGhostEdgeWidth: CGFloat = 1
    /// The question at launch about stickies that were out: a glass capsule in the listening chip's place and
    /// language (its height, 12 pt line in `listeningInk`, leading padding; a true capsule), then two chips as the Clear
    /// Done question's: a quiet "Leave on board" and a filled accent "Bring back" with white words.
    static var keptQuestionHeight: CGFloat { listeningChipHeight }
    static var keptQuestionFont: CGFloat { listeningChipFont }
    static var keptQuestionInset: CGFloat { listeningChipPadding }   // before the line
    static let keptQuestionEndInset: CGFloat = 6      // after the last chip: the chips are rounder than the line
    static let keptQuestionSpacing: CGFloat = 12      // between the line and the chips

    // Visual pass block 6: search marks. A match from another board carries a tag in the bubbles' language, drawn in
    // ink on the paper: a circle with the board's first letter, then the name, at the card's bottom-leading corner.
    // Its circle sits on the centre line of the hover foot's row, so nothing moves when the foot appears; the foot's
    // leading words then give way to it. A done match's tag follows the tick, on the tick's centre line.
    static let boardTagBadge: CGFloat = 14            // the circle
    static let boardTagFill: Double = 0.10            // ink, on light paper
    static let boardTagFillDark: Double = 0.14        // ink, on dark paper
    static let boardTagLetterFont: CGFloat = 9        // semibold, ink at `secondaryInk`
    static let boardTagGap: CGFloat = 5               // between the circle and the name
    static var boardTagFont: CGFloat { footerFont }   // the name: the foot's size, ink at `secondaryInk`
    static let boardTagShare: CGFloat = 0.60          // the whole tag is never wider than this share of the card's side
    /// Increase Contrast: the circle gets a 1 pt ink edge at `contrastEdge`, and the name is in full ink.
    static var boardTagNameInk: Double { increasedContrast ? 1 : secondaryInk }
    static let boardTagEdgeWidth: CGFloat = 1
    /// The search field's clear button, shown while a word is typed: `xmark.circle.fill`, secondary, in a 22 pt target.
    static let searchClearGlyph = "xmark.circle.fill"
    static let searchClearFont: CGFloat = 13
    static let searchClearTarget: CGFloat = 22
    /// The clear button sits this far into the gap after the field: its glyph is narrower than its target, and the next
    /// control's glyph narrower than its own, so without it the gap after the field's end read 7.5 pt wider than the
    /// gap before the magnifier (measured on the 2x stills).
    static let searchClearShift: CGFloat = 7.5
    /// The field's typed words and its placeholder: the toolbar's size, as the pile's "Done" title.
    static var searchFont: CGFloat { donePileTitleFont }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }
}
