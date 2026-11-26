import SwiftUI
import ZtickiesCore

/// A SwiftUI spring as DESIGN.md writes it: response (seconds) and damping fraction.
struct SpringToken: Equatable, Sendable {
    var response: Double
    var damping: Double
}

/// Every motion number in DESIGN.md sections 5, 7, 13 and 14. Durations are seconds at Motion = Fluid.
/// The Motion Lab edits a live copy (MotionTuning); these defaults are the design's values, except where a
/// comment says "owner, Nov 12" (the drop made faster at his request; see docs/DECISIONS.md).
struct MotionValues: Equatable, Sendable {
    // Section 5 — the drop.
    var gatherMinimum: Double = 0.10          // below this hover delay the gather is skipped
    // The water drop (owner's brief, Nov 12). The swell and the first of the neck use the hover wait itself,
    // so the drop is already heavy when the wait ends: the release adds no time to the opening.
    var domeShare: Double = 0.3               // of the hover delay: the bead deepens into a dome
    var swellShare: Double = 0.7              // of the hover delay, dome included: the belly comes out; then the neck forms
    var quickSwell: Double = 0.06             // opened with no hover wait: straight to the pinch
    var pinchDuration: Double = 0.05          // the neck thins to a thread and breaks
    var fallDuration: Double = 0.08           // the free drop falls to where the shelf opens
    var landingOverlap: Double = 0.02         // the bloom starts this long before the drop lands
    var gravityDuration: Double = 0.12        // drip; curve is `gravity` below. Owner, Nov 12: design 0.16
    var bloom = SpringToken(response: 0.28, damping: 0.78) // owner, Nov 12: design 0.34 / 0.74
    var bloomLead: Double = 0.03              // width leads height
    var bloomOverlap: Double = 0.05           // bloom starts this long before the drip ends. Owner, Nov 12: design 0.02
    var neckSnapFraction: Double = 0.60       // the stub recoils from here
    var stubRecoil = SpringToken(response: 0.18, damping: 0.60)
    var fillDelay: Double = 0.08              // into the bloom. Owner, Nov 12: design 0.12
    var fillDuration: Double = 0.10           // owner, Nov 12: design 0.14
    var miniStagger: Double = 0.015
    var retractContent: Double = 0.07
    var retract = SpringToken(response: 0.22, damping: 1.00)
    var retractShrink: Double = 0.16
    var retractUp: Double = 0.12

    // Section 7 — the spread.
    var morph = SpringToken(response: 0.30, damping: 0.86)
    var deckSquare: Double = 0.14             // minis fade into the shoe
    var shoeControlsDelay: Double = 0.18
    var shoeControlsFade: Double = 0.14
    var backdropIn: Double = 0.08             // owner, Nov 13: the background is there at once. Design 0.30
    var backdropOut: Double = 0.24
    var washIn: Double = 0.08                 // with the backdrop; it no longer pours down. Design 0.36
    var washOut: Double = 0.20
    var dealFirstDelay: Double = 0.08
    var dealMaximumBeat: Double = 0.040
    var dealBeatBudget: Double = 0.40
    var dealStartScale: Double = 0.28
    var dealStartRotation: Double = 14        // degrees, the clamp for leaning into travel
    var dealX = SpringToken(response: 0.30, damping: 0.90)
    var dealY = SpringToken(response: 0.38, damping: 0.86)
    var dealScale = SpringToken(response: 0.34, damping: 0.84)
    var dealSpin = SpringToken(response: 0.40, damping: 0.80)
    var dealOpacity: Double = 0.06
    var dealSettle: Double = 0.36             // last card leaves + this = deal complete (7.4 totals)
    var collectWindow: Double = 0.12
    var collectDuration: Double = 0.22
    var collectFadeTail: Double = 0.05        // design 0.08; the film showed cards vanishing halfway to the shoe

    // Section 14 — tokens for later milestones, kept here so all numbers live in one file.
    var lift = SpringToken(response: 0.22, damping: 0.78)
    var focus = SpringToken(response: 0.42, damping: 0.82)
    var settle = SpringToken(response: 0.36, damping: 0.85)
    var fadeIn: Double = 0.14
    var fadeOut: Double = 0.08
    // Section 6 — a mini under the pointer; section 9 — the + under the pointer.
    var miniHover = SpringToken(response: 0.20, damping: 0.75)
    var plusHover = SpringToken(response: 0.30, damping: 0.60)
    // Section 7.5 — press, delete, filter; section 8.2 — a colour change.
    var press: Double = 0.08
    var deleteDuration: Double = 0.20
    var filterFade: Double = 0.12
    var colourChange: Double = 0.25
    // Section 8.5 — next or previous sticky: out and in together take this long. Section 13: a cross-fade.
    var stepDuration: Double = 0.22
    var reducedStep: Double = 0.15
    // The tutorial card: it comes up from the corner, ticks a line, and fades away.
    var tutorialAppear = SpringToken(response: 0.40, damping: 0.80)
    var tutorialTick = SpringToken(response: 0.30, damping: 0.70)
    var tutorialLeave: Double = 0.20
    var carrySwing = SpringToken(response: 0.25, damping: 0.60)
    // Section 8.5/13 — missing Focus handoff tokens; existing values remain unchanged.
    var focusScrimIn: Double = 0.20
    var focusScrimOut: Double = 0.16
    var focusCrossfade: Double = 0.08
    var reducedFocus: Double = 0.18
    var ripple: Double = 0.012
    // Sections 7.5 and 8.5 — card actions (M7).
    var formatBarDelay: Double = 0.16         // the format bar appears this long after focus
    var shift = SpringToken(response: 0.40, damping: 0.85) // the rest shift one slot for a new card
    // SPATIAL.md 4.1 — drag to rearrange (M7b). `lift`, `settle`, `carrySwing` and `ripple` above are its
    // springs and its make-room beat. The feel is tuned in M13.
    var swingPerSpeed: Double = 0.012         // degrees of swing per pt/s of horizontal travel
    var swingLimit: Double = 6                // degrees
    var swingRest: Double = 0.08              // placeholder: the swing dies away this long after the last movement,
                                              // and the pointer counts as at rest (its speed drops to zero)
    // SPATIAL.md 4.5 — swap on drop (owner, Nov 17). Fractions are of the card's side.
    var swapMiddle: Double = 0.27             // the middle of a card, each way from its centre: a drop there trades
    var zoneKeep: Double = 0.06               // the board changes its answer this far outside a zone
    var answerSpeed: Double = 350             // pt/s: faster than this the board holds its last answer
    var readyShift: Double = 0.14             // the card ready to trade slides this far toward the carried card's home
    var readyScale: Double = 1.03
    var readyLean: Double = 2.5               // degrees more lean, in the direction it will travel
    var tradeBadge = SpringToken(response: 0.22, damping: 0.78) // the badge comes and goes: `lift`'s values
    var tradeBadgeDropFade: Double = 0.06     // at a trade's drop the badge only fades, linear, before the cards travel far
    var reducedTrade: Double = 0.15          // Reduce Motion: the landing mark fades in, and the two cards cross-fade
    var edgeScrollSpeed: Double = 900         // pt/s at the very edge
    var dropSwingShare: Double = 0.5          // the new tilt takes half the swing at release
    var dropGrabTilt: Double = 1.5            // degrees more for a card held by its edge

    /// The rule that decides between a trade and a slide-in, from the numbers above.
    var dropRule: DropRule { DropRule(middle: swapMiddle, keep: zoneKeep, answerSpeed: answerSpeed) }

    // Section 13 — Reduce Motion (and Motion = Minimal): opacity only.
    var reducedPanelIn: Double = 0.15
    var reducedRetract: Double = 0.12
    var reducedMorph: Double = 0.15
    var reducedBackdrop: Double = 0.20
    var reducedDeal: Double = 0.18
    var reducedCollect: Double = 0.15

    // Visual pass block 1: switching workspaces. A board switch at rest: every card on screen gathers into the
    // shoe together (ease-in, to the deal's start state, fading over the tail), then the new board is dealt as an
    // opening deals it. Reduce Motion: the old cards fade out and the new fade in together. The wash cross-fades
    // to the new board's tint (ease-out). A card moved to another board flies into that board's bubble (ease-in,
    // fading over the tail), and the bubble pulses once on the spring. Reduce Motion: the card fades, no pulse.
    var boardGather: Double = 0.16
    var boardGatherFadeTail: Double = 0.08
    var boardSwitchReducedFade: Double = 0.12
    var boardWashFade: Double = 0.30
    var boardWashReducedFade: Double = 0.12
    var boardMoveFlight: Double = 0.22
    var boardMoveFadeTail: Double = 0.08
    var boardMoveReducedFade: Double = 0.12
    var bubblePulse = SpringToken(response: 0.24, damping: 0.6)

    // Section 3.3 — opening on another screen fast-closes the first: its spread fades out, no choreography.
    // An opacity fade, so Reduce Motion keeps it as it is.
    var screenSwitchFade: Double = 0.15
}

/// The Motion setting (DESIGN.md 14). Minimal uses the Reduce Motion table.
enum MotionMode: String, CaseIterable, Identifiable, Sendable {
    case fluid = "Fluid", swift = "Swift", minimal = "Minimal"
    var id: String { rawValue }
    var multiplier: Double { self == .swift ? 0.65 : 1.0 }
}

/// Turns design durations and springs into animations at one pace. `Motion.standard` is the app's pace;
/// `Motion.spread` is slower or faster by the spread speed, for the deal and the collect only.
struct MotionClock {
    /// Multiplies every duration and spring response.
    let scale: Double

    func spring(_ token: SpringToken) -> Animation {
        .spring(response: token.response * scale, dampingFraction: token.damping)
    }

    func seconds(_ value: Double) -> Double { value * scale }

    func gravity(_ duration: Double) -> Animation {
        let c = Motion.gravityCurve
        return .timingCurve(c.0, c.1, c.2, c.3, duration: seconds(duration))
    }

    func easeOut(_ duration: Double) -> Animation { .easeOut(duration: seconds(duration)) }
    func easeIn(_ duration: Double) -> Animation { .easeIn(duration: seconds(duration)) }
    func easeInOut(_ duration: Double) -> Animation { .easeInOut(duration: seconds(duration)) }
    func linear(_ duration: Double) -> Animation { .linear(duration: seconds(duration)) }
}

enum Motion {
    /// The hover delay is a setting of its own, never multiplied by the Motion setting (DESIGN.md 14).
    static var hoverDelay: TimeInterval { Preferences.hoverDelay }
    /// A fast arrival on a stacked screen is looked at again after this rest, whatever the hover delay.
    static let restRecheck: TimeInterval = 0.25
    static let maximumStackedPointerSpeed: Double = 200
    /// The double-tap of Control (owner, Nov 17): each press is shorter than this, never scaled by the Motion setting.
    static let controlTapMaximumPress: TimeInterval = 0.3
    /// The second press starts this soon after the first one started.
    static let controlTapMaximumGap: TimeInterval = 0.4
    /// Dictation: a tap of the selected modifier, then a second press held this long, starts it. Never
    /// shorter than `controlTapMaximumPress` (the gesture rule raises it), so no press is both a tap and a hold.
    static let dictationHoldDelay: TimeInterval = 0.3
    /// While dictating, how often the other-input count is read to see a key, click or scroll.
    static let dictationInputPoll: TimeInterval = 0.05
    /// After the keys are let go, the microphone stays open this long, so the last word is not cut.
    static let dictationTail: TimeInterval = 0.25
    /// How long the engine may take for its last words once the microphone is closed.
    static let dictationConfirmWait: TimeInterval = 0.6
    /// A session ends by itself after five minutes; the last 30 seconds are counted down.
    static let dictationLimit: TimeInterval = 300
    static let dictationLimitWarning: TimeInterval = 30
    /// How long a dictation chip stays under the drop.
    static let dictationChip: TimeInterval = 4
    /// The listening bars follow the voice: they rise and fall with these time constants.
    static let dictationLoudnessRise: TimeInterval = 0.05
    static let dictationLoudnessFall: TimeInterval = 0.25
    /// From the end of a session until the listening drop is hidden: the draw-up (0.22) then the drop's
    /// retract (0.12). The listening window's animation splits it.
    static let dictationLeave: TimeInterval = 0.34
    /// The listening drop arrives from this scale to 1, with a fade, on the `lift` spring (INTEGRATIONS 2.3).
    static let dictationArriveScale: Double = 0.4
    /// The listening drop falls this far out of the top edge as it arrives, and goes back up as far when it leaves.
    static let dictationFall: Double = 10
    /// Drawn up, the slip shrinks to this share of its size on its way into the drop.
    static let dictationDrawUpScale: Double = 0.14
    /// Drawn up, the slip stays whole until the last of its travel, then is gone in this: it is taken in, not faded.
    static let dictationDrawUpFade: TimeInterval = 0.06
    /// The slip grows to a new line, and the drop's glyph gives way to the bars, over this.
    static let dictationSlipGrow: TimeInterval = 0.12
    /// The countdown ring moves to each new second over this, so it empties evenly.
    static let dictationRingStep: TimeInterval = 1
    /// Breathing: the drop's scale goes from 1.00 at silence to this at full loudness. Not under Reduce Motion.
    static let dictationBreathe: Double = 1.10
    /// A saved session: the slip is drawn up into the drop (ease-in), then the drop retracts.
    static let dictationDrawUp: TimeInterval = 0.22
    static let dictationRetract: TimeInterval = 0.12
    /// Processing (visual pass block 3): a bar goes up, or comes back, in this long; each bar starts this long
    /// after the one before it. Reduce Motion: a bar dims and comes back at the slower beat.
    static let dictationWaveBeat: TimeInterval = 0.42
    static let dictationWaveStagger: TimeInterval = 0.14
    static let dictationWaveReducedBeat: TimeInterval = 0.6
    /// At the change from listening to processing each bar's height goes from its last live height into the wave's
    /// first height over this, ease-out; the wave starts from there. Reduce Motion: the bars settle to the still
    /// half height over the same time, then dim in turn. One set of bars throughout, no cross-fade.
    static let dictationWaveSettle: TimeInterval = 0.12   // visual pass, design review
    /// Reduce Motion: the drop and slip fade in and out over this, with no scale or travel.
    static let dictationReducedFade: TimeInterval = 0.15
    /// A saved slip stays this long after the save, then is drawn up (orchestrator's ruling 10; Claude's start
    /// value until the owner answers).
    static let dictationKeep: TimeInterval = 6
    static let outAdditionUndo: TimeInterval = 6
    /// ...and never sooner than this after the pointer was last over the slip or the drop.
    static let dictationKeepGrace: TimeInterval = 1

    // Out sticky (docs/plans/2026-11-17-dictated-sticky-stays.md, 5.5). A fresh out sticky goes up by
    // `dictationKeep` and `dictationKeepGrace` above, and by "back to work" here.
    /// "Back to work" counts a key, click or scroll only this long after the save...
    static let dictationBackToWorkAfter: TimeInterval = 2
    /// ...and the sticky goes up this long after it.
    static let dictationBackToWork: TimeInterval = 1
    /// The drop's flight down from the bead (`values.dealX`, `values.dealY`, scale from `dictationArriveScale` on
    /// `values.lift`) lands within this. The film measures the landing against it.
    static let dictationLand: TimeInterval = 0.3
    /// When a carry starts, the top swells from rest into the carry shape over this, ease-out.
    static let dictationCarryBead: TimeInterval = 0.16
    /// A sticky that goes up by itself: as its flight starts, the top opens from rest into the half-ball over
    /// this, ease-out (design 5.5's 0.16).
    static let dictationAwayOpen: TimeInterval = 0.16
    /// The top's lean follows a carried sticky on this spring (round 4).
    static let dictationLean = SpringToken(response: 0.22, damping: 0.85)
    // Reused as they are: the paper shows on `values.fadeIn`, a new line and the tick on `dictationSlipGrow`;
    // pointed at and pick up on `values.lift`; the swing on `values.carrySwing`,
    // `swingPerSpeed`, `swingLimit`, `swingRest`; fresh to staying, the drop on `dictationRetract` ease-in and the
    // shadow on `values.settle`; put down and the slide back inside on `values.settle`; going up on `dictationDrawUp`,
    // `dictationDrawUpScale` and `dictationDrawUpFade`, then the bead on `dictationRetract`; a cancel on
    // `dictationRetract`; Reduce Motion on `dictationReducedFade`; "Deleted · Undo" for `undoToast`.
    // A delete moves as a card's (DESIGN.md 7.5): the paper, with a fresh sticky's drop, drops `Theme.deleteDrop`,
    // scales to `Theme.deleteScale` and fades over `values.deleteDuration`, ease-in. "Deleted · Undo" fades in on
    // `values.fadeIn` after `outDeleteToastAfter` of it. At Undo the toast goes on `fadeOut` and the paper comes back
    // in place on `fadeIn`. Reduce Motion: the paper out, then the toast in, each over `dictationReducedFade`.
    // A press on the paper: `Theme.pressScale` on `values.press`, back on `values.settle` (Reduce Motion: none).
    // The hint comes on `values.fadeIn` and goes on `values.fadeOut`: a note beside the sticky, not part of it.
    // The tilt turns from the slip's to the note's at the save on `values.settle`, as a put-down card settles.
    // The top's signs (owner's pick "Round"; shapes in Theme: `dropBud`, `dropCarry`, `dropAway`, `dropGulp`):
    // - a dictation starts, as its drop leaves the top: rest to bud on `values.quickSwell`, ease-out, then back to
    //   rest on the `values.stubRecoil` spring;
    // - a carry starts: rest to carry on `dictationCarryBead`, ease-out; into the away zone: carry to the open
    //   half-ball on the `values.lift` spring; out of it: back to carry on `values.retract`; put down outside it:
    //   carry to rest on `values.retract`;
    // - released in the zone, the top stays open for the flight (`dictationDrawUp`); a sticky that goes up by
    //   itself opens the top as its flight starts (`dictationAwayOpen`); the kept slip does not open it;
    // - at each landing: to the gulp on `values.quickSwell`, ease-out, then to rest on `values.retract`, the
    //   opacity with it;
    // - the lean (a shear toward the sticky, `Theme.dropLeanMax`): while carried it follows the paper's centre on
    //   `dictationLean`; put down outside the zone it goes to 0 on `values.retract` with the shape; released in the
    //   zone it goes to 0 ease-in-out over `dictationDrawUp`; going up by itself it leans as the top opens (on
    //   `dictationAwayOpen`), holds for half the flight and straightens ease-in-out over the other half. The gulp
    //   is always straight. The bud, the kept slip and the peek never lean.
    // A spring taken over mid-way starts from where the water is. Reduce Motion: no lean; the same shapes, stepped
    // to with no motion (the opacity may fade along over `dictationReducedFade`); the bud and the kept slip's answer hold
    // their step `dictationReducedFade`. The other fades above are `dictationReducedFade`.
    /// "Deleted · Undo" comes in after this share of `values.deleteDuration`: once the paper has gone, so the
    /// two never show together.
    static let outDeleteToastAfter: Double = 1.0

    // Dictation on the open board (docs/plans/2026-11-18-open-board-pointer.md 6; plan section 8). Start values
    // for the look pass. Reused as they are: the drop arrives on `values.lift` from `dictationArriveScale`; on the
    // glass it flies from the toolbar on `values.dealX` and `values.dealY` within `dictationLand`; the bars become a
    // tick; the paper slides into its slot on `values.shift`; the drop shrinks away on `dictationRetract`, ease-in;
    // Reduce Motion on `dictationReducedFade`;
    // a failed save keeps the words for `dictationKeep`; the toast stays `undoToast`.
    /// On a card, the text cross-fades to the end of its note over this as the hold starts...
    static let boardDictationToEnd: TimeInterval = 0.15
    /// ...and back to the top over this, once the hold after the save is over.
    static let boardDictationBackToTop: TimeInterval = 0.20
    /// After the save, on a card, in the toolbar and at the caret: the tick stays this long before the drop leaves.
    static let boardDictationHold: TimeInterval = 1.2
    /// On the glass: the tick shows this long where the person is looking, then the paper slides into its place.
    static let boardDictationTickHold: TimeInterval = 0.45
    /// The paper's type cross-fades to the card's own as it becomes a card.
    static let boardDictationMorphFade: TimeInterval = 0.15
    /// A cancelled or unheard card from the toolbar flies back into it, ease-in.
    static let boardDictationFlyBack: TimeInterval = 0.22
    /// A cancel on a card or at the caret: the added words fade over this.
    static let boardDictationCancelFade: TimeInterval = 0.12

    // Visual pass block 1: workspace bubbles. When the open board changes, the pill moves: each bubble's width
    // and fill on this spring. Under Reduce Motion the strip cross-fades over `boardBubbleFade` instead. Holding
    // Command cross-fades the letters to numbers over the same time.
    static let boardBubbleMove = SpringToken(response: 0.30, damping: 0.86)
    static let boardBubbleFade: TimeInterval = 0.12
    // Visual pass block 1: making and editing boards. The New Board name bar grows in from its top-leading corner
    // with a fade (ease-out), and fades out. Reduce Motion: the same fades, no growth.
    static let boardNameAppear: TimeInterval = 0.14
    static let boardNameDisappear: TimeInterval = 0.10
    // Visual pass block 2: Reminders. The Remind Me bar grows in from the edge next to the sticky with a fade
    // (ease-out). "Other…" grows it on the spring to show the date picker. The chosen time cross-fades when the choice
    // changes. After Add the bar shrinks into the card's bell and fades (ease-out); the bell then fades in and pulses
    // once on its spring. A cancel is a plain fade. Reduce Motion: fades only (the bar out, the bell in, together).
    static let reminderBarAppear: TimeInterval = 0.14
    static let reminderBarCancel: TimeInterval = 0.10
    static let reminderBarShrink: TimeInterval = 0.22
    static let reminderBarReducedFade: TimeInterval = 0.12
    static let reminderGrow = SpringToken(response: 0.30, damping: 0.86)
    static let reminderGrowReducedFade: TimeInterval = 0.12
    static let reminderTimeFade: TimeInterval = 0.12
    static let reminderBellFade: TimeInterval = 0.14
    static let reminderBellPulse = SpringToken(response: 0.24, damping: 0.6)
    // Visual pass block 4: Done pile. Mark Done from a card's foot: the tick fills and pops once to
    // `Theme.doneTickPopScale` and back on `doneTickPop`; after `doneTickHold` the card flies into the toolbar's Done
    // control as a card moved to another board flies into its bubble (`values.boardMoveFlight`, its fade tail and
    // scale), and the control pulses once (`values.bubblePulse`). A first done sticky's control fades and grows in
    // over `doneControlAppear`, before the card arrives. Restore from the pile flies the same way into the open
    // board's bubble. Clear Done: the question bar grows in from its top-trailing corner and fades out as the name bar
    // does; on Move each card in the pile drops and fades as a deleted card. Reduce Motion: the tick fills with no
    // pop, the card fades out where it is (`values.boardMoveReducedFade`), no flight, no pulse; the control and the
    // bar only fade.
    static let doneTickPop = SpringToken(response: 0.18, damping: 0.55)
    static let doneTickHold: TimeInterval = 0.18
    static let doneControlAppear: TimeInterval = 0.14
    /// The other cards close the gap only when the marked card lifts off to fly (after the tick's hold, the flight's
    /// own `hold`). Reduce Motion: they cross-fade to their new places (`values.reducedTrade`, DESIGN.md 13's
    /// reflow) starting this long after the marked card's fade begins.
    static let doneReflowReducedDelay: TimeInterval = 0.12   // visual pass, design review
    static let clearDoneAppear: TimeInterval = 0.14
    static let clearDoneDisappear: TimeInterval = 0.10
    // Visual pass block 5: tear-off and Keep on Screen. The tear-off hint comes and goes as the trade badge
    // (`values.tradeBadge`; at the drop only `values.tradeBadgeDropFade`). While it shows the carried card rises on
    // `tearOffLift`. On the release the card's picture stays under the pointer, straightens out of its swing and
    // changes size and corner radius into the floating sticky's paper on `keptPaperTear`; from the card's menu it
    // lifts from its place and flies there on `keptPaperMenu`. The card's own face fades out over `keptPaperFaceOut`,
    // then the paper's fades in over `keptPaperFaceIn` (`keptPaperMenuFaceOut`, `keptPaperMenuFaceIn`). The picture then stands in for the floating paper, which is under the
    // board, until the board closes: it fades with the backdrop. A put-away sticky's ghost card comes back to full
    // paper over `outGhostFade`. The launch question drops in from the top on `values.lift`, and fades out over
    // `keptQuestionLeave` after an answer. Reduce Motion: the card does not rise; the picture fades out where it
    // was while the paper fades in at its place, over `keptPaperReducedFade`; the question fades in over
    // `keptQuestionReducedFade`.
    // Visual pass block 7: the tutorial's More to try. When the six steps are done their rows fade out over
    // `tutorialFoldOut`; then "The basics", the header and the four rows fade in on `values.tutorialTick`, so the
    // old and the new words never sit on top of each other. Reduce Motion: the rows are simply replaced.
    static let tutorialFoldOut: TimeInterval = 0.10
    static let tearOffLift = SpringToken(response: 0.22, damping: 0.78)
    static let keptPaperTear = SpringToken(response: 0.20, damping: 0.86)
    static let keptPaperMenu = SpringToken(response: 0.26, damping: 0.86)
    // The face change in two halves that never overlap: the card's words fade out, then the paper's fade in, over
    // the paper alone. Tear-off 0.07 + 0.07 (was one 0.14 cross-fade); from the menu 0.09 + 0.09 (was 0.18).
    static let keptPaperFaceOut: TimeInterval = 0.07       // visual pass, design review
    static let keptPaperFaceIn: TimeInterval = 0.07        // visual pass, design review
    static let keptPaperMenuFaceOut: TimeInterval = 0.09   // visual pass, design review
    static let keptPaperMenuFaceIn: TimeInterval = 0.09    // visual pass, design review
    /// At a tear-off's release the "Keep on Screen" badge fades out where it was over this, linear, apart from the
    /// paper's flight. The same fade under Reduce Motion: it is opacity only.
    static let tearBadgeReleaseFade: TimeInterval = 0.08   // visual pass, design review
    static let keptPaperReducedFade: TimeInterval = 0.15
    static let outGhostFade: TimeInterval = 0.14
    static let keptQuestionLeave: TimeInterval = 0.10
    static let keptQuestionReducedFade: TimeInterval = 0.15

    static let peekLeaveGrace: TimeInterval = 0.18
    /// `gravity` in DESIGN.md 14: cubic-bezier(0.5, 0, 0.9, 0.5).
    static let gravityCurve = (0.5, 0.0, 0.9, 0.5)
    /// Debug quarter speed: every duration and response is multiplied by this.
    static let quarterSpeedFactor: Double = 4
    /// The deal and collect play at this speed (owner, Nov 12: "about a third longer"). 1 is DESIGN.md's pace.
    static let spreadSpeed: Double = 0.75
    /// The drop, the shelf and the rise play at this speed. 1 is the pace of the values in MotionValues.
    static let peekSpeed: Double = 1.0
    /// The farthest card leaves the shoe first (owner's idea, Nov 12; chosen from the film at M13: the
    /// screen fills from the outside in and no card flies over one that has landed).
    static let dealFarFirst = true
    /// "Deleted · Undo" stays this long (DESIGN.md 7.5). A reading time, so the Motion setting does not scale it.
    static let undoToast: TimeInterval = 4
    /// How often a carried card's surroundings are looked at again (edge scrolling, the swing dying away).
    static let dragTick: TimeInterval = 1.0 / 120
    /// How often the window the spread left on another screen is made more transparent while it fades.
    static let windowFadeTick: TimeInterval = 1.0 / 120
    /// The carried card's speed is lightly smoothed: each new measurement counts for this share. Not a visible
    /// motion; it keeps one jerky event from making the board answer or hold.
    static let carrySpeedShare: Double = 0.5
    /// How long the invisible first draw of the spread stays ordered in. Not a visible motion.
    static let spreadPrewarm: TimeInterval = 0.3
    /// Focus: the paper leaves when the editor is set up in its window, or after this wait if it never says so.
    /// A guard, not a visible motion: the set-up normally takes one to four frames.
    static let focusEditorWait: TimeInterval = 0.2

    @MainActor static var values: MotionValues { MotionTuning.shared.values }
    /// Mode multiplier times the Debug slow-motion factor. Never applied to the hover delay.
    @MainActor static var timeScale: Double { MotionTuning.shared.timeScale }

    /// The app's pace: the drop, the rise and everything outside the spread.
    @MainActor static var standard: MotionClock { MotionClock(scale: timeScale) }
    /// The top opening's pace: the drop, the shelf and the rise.
    @MainActor static var peek: MotionClock { MotionClock(scale: timeScale / MotionTuning.shared.peekSpeed) }
    /// The spread's pace: the deal and the collect, at the spread speed.
    @MainActor static var spread: MotionClock { MotionClock(scale: timeScale / MotionTuning.shared.spreadSpeed) }

    @MainActor static func spring(_ token: SpringToken) -> Animation { standard.spring(token) }
    @MainActor static func seconds(_ value: Double) -> Double { standard.seconds(value) }
    @MainActor static func gravity(_ duration: Double) -> Animation { standard.gravity(duration) }
    @MainActor static func easeOut(_ duration: Double) -> Animation { standard.easeOut(duration) }
    @MainActor static func easeIn(_ duration: Double) -> Animation { standard.easeIn(duration) }
    @MainActor static func linear(_ duration: Double) -> Animation { standard.linear(duration) }

    @MainActor static var dealTiming: DealTiming {
        let v = values
        return DealTiming(firstDelay: v.dealFirstDelay, maximumBeat: v.dealMaximumBeat, beatBudget: v.dealBeatBudget,
                          maximumStartRotation: v.dealStartRotation, collectWindow: v.collectWindow)
    }

    /// Whether to use the opacity-only path: the system setting, Motion = Minimal, or a Debug override.
    @MainActor static func isReduced(system: Bool) -> Bool {
        let tuning = MotionTuning.shared
        if tuning.mode == .minimal { return true }
        return tuning.reduceMotionOverride ?? system
    }
}
