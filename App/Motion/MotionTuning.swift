import AppKit
import Observation

/// The drop styles of DESIGN.md 5. B is the app's drop since M13: one outline that changes shape as it falls.
/// A and C stay in the Debug Motion Lab as fallbacks (see docs/DECISIONS.md).
enum DropPath: String, CaseIterable, Identifiable, Sendable {
    case liquid = "B — water drop"
    case merge = "A — merging glass"
    case grow = "C — grow, no drip"
    var id: String { rawValue }
}

enum SurfaceOverride: String, CaseIterable, Identifiable, Sendable {
    case automatic = "Auto", glass = "Glass", plain = "Plain"
    var id: String { rawValue }
}

/// Live motion values. Release builds keep the design defaults; the Debug Motion Lab edits them.
@MainActor @Observable
final class MotionTuning {
    static let shared = MotionTuning()

    var values = MotionValues()
    var mode: MotionMode = .fluid
    var quarterSpeed = false
    /// The deal and collect only; above 0 (Lab slider).
    var spreadSpeed: Double = Motion.spreadSpeed
    /// The drop, the shelf and the rise only; above 0 (Lab slider). The owner's "two speeds" (Nov 12).
    var peekSpeed: Double = Motion.peekSpeed
    /// The farthest card leaves the shoe first (owner's idea, Nov 12). Off: the nearest first, row by row.
    var dealFarFirst = Motion.dealFarFirst
    /// nil follows System Settings. Debug only.
    var reduceMotionOverride: Bool?
    var surface: SurfaceOverride = .automatic
    var dropPath: DropPath = .liquid
    /// Fake cards in M3; real notes replace this in M5.
    var cardCount = 12
    /// Path A merge distance; a size, but tuned with the motion (DESIGN.md 5: start 28, tune 24–36).
    var dropMergeSpacing: CGFloat = Theme.dropMergeSpacing

    /// The Debug motion film slows every motion by this, the hover swell included. Always 1 otherwise.
    var filmSlowdown: Double = 1

    var timeScale: Double {
        mode.multiplier * (quarterSpeed ? Motion.quarterSpeedFactor : 1) * filmSlowdown
    }

    func resetToDesign() {
        values = MotionValues()
        spreadSpeed = Motion.spreadSpeed
        peekSpeed = Motion.peekSpeed
        dealFarFirst = Motion.dealFarFirst
        dropMergeSpacing = Theme.dropMergeSpacing
    }
}
