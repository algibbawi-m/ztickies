#if DEBUG
import AppKit
import SwiftUI

/// The Debug-only Motion Lab (PLAN.md 3.3): every motion number, Replay, quarter speed, card count,
/// surface switch, drop path and the frame meter. It floats above the spread so tuning can continue there.
@MainActor
final class MotionLabWindow {
    static let identifier = NSUserInterfaceItemIdentifier("ZtickiesMotionLab")
    private var panel: NSPanel?
    private weak var coordinator: OverlayCoordinator?

    init(coordinator: OverlayCoordinator) {
        self.coordinator = coordinator
    }

    func show() {
        if let panel { panel.orderFrontRegardless(); panel.makeKey(); return }
        let size = Theme.motionLabSize
        let visible = NSScreen.main?.visibleFrame ?? CGRect(origin: .zero, size: size)
        let frame = CGRect(x: visible.maxX - size.width - Theme.motionLabMargin, y: visible.minY + Theme.motionLabMargin,
                           width: size.width, height: size.height)
        // Non-activating, so the owner's app stays in front while tuning.
        let panel = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Motion Lab"
        panel.identifier = Self.identifier
        panel.isReleasedWhenClosed = false // The controller reopens the same panel.
        panel.hidesOnDeactivate = false // The Lab must stay up while another app is active.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) // Above the spread it tunes.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary] // Usable over full-screen apps too.
        panel.contentView = NSHostingView(rootView: MotionLabView(coordinator: coordinator))
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
    }
}

private struct MotionLabView: View {
    @Bindable private var tuning = MotionTuning.shared
    private let meter = FrameMeter.shared
    weak var coordinator: OverlayCoordinator?

    init(coordinator: OverlayCoordinator?) {
        self.coordinator = coordinator
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Button("Replay deal") { coordinator?.replayDeal() }
                    Button("Replay drop") { coordinator?.replayDrop() }
                    Button("Collect") { coordinator?.collectNow() }
                }
                Toggle("Quarter speed", isOn: $tuning.quarterSpeed)
                // The deal and collect only; the drop and rise keep their own pace.
                LabeledContent(String(format: "Spread speed: %.2f×", tuning.spreadSpeed)) {
                    Slider(value: $tuning.spreadSpeed, in: 0.4...1.5, step: 0.05).accessibilityLabel("Spread speed")
                }
                .help("How fast the deal and the collect play. 1.00 is the design's pace; 0.75 makes them a third longer. The drop and the rise do not change.")
                // The owner's "two speeds" (Nov 12): the small opening at the top has its own pace.
                LabeledContent(String(format: "Top opening speed: %.2f×", tuning.peekSpeed)) {
                    Slider(value: $tuning.peekSpeed, in: 0.5...2, step: 0.05).accessibilityLabel("Top opening speed")
                }
                .help("How fast the drop, the shelf and the rise play. The deal and the collect do not change.")
                Toggle("Deal the farthest card first", isOn: $tuning.dealFarFirst)
                    .help("Off: cards leave row by row, the nearest first. On: the farthest card leaves first and the row under the toolbar lands last.")
                Picker("Motion", selection: $tuning.mode) {
                    ForEach(MotionMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Surface", selection: $tuning.surface) {
                    ForEach(SurfaceOverride.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Drop", selection: $tuning.dropPath) {
                    ForEach(DropPath.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Reduce Motion", selection: reduceMotion) {
                    Text("Follow system").tag(0)
                    Text("On").tag(1)
                    Text("Off").tag(2)
                }
                LabeledContent("Cards: \(tuning.cardCount)") {
                    Slider(value: cardCount, in: 1...90, step: 1) { editing in
                        if !editing {
                            CardSnapshot.prewarmForCurrentSettings()
                            coordinator?.prewarmSpread()
                        }
                    }
                    .accessibilityLabel("Card count")
                }
                // Plain words for the glass merge distance (DESIGN.md 5, Path A), at the owner's request.
                LabeledContent(String(format: "Drop stays joined to the bead within: %.0f pt", tuning.dropMergeSpacing)) {
                    Slider(value: $tuning.dropMergeSpacing, in: 16...44, step: 1)
                        .accessibilityLabel("Drop stays joined to the bead within")
                }
                .help("Glass only, drop style A. While the falling drop is closer than this to the bead, the glass draws them as one shape. Larger: a longer neck before it snaps.")
            }
            Section("Frame meter") {
                if meter.reports.isEmpty { Text("Replay to measure.").foregroundStyle(.secondary) }
                ForEach(Array(meter.reports.enumerated()), id: \.offset) { _, report in
                    Text(report.text).font(.caption.monospacedDigit()).textSelection(.enabled)
                }
            }
            Section("Drop") {
                row("Neck breaks after", \.pinchDuration, 0.02...0.4)
                row("Fall", \.fallDuration, 0.02...0.4)
                row("Drip (styles A, C)", \.gravityDuration, 0.05...0.6)
                spring("Bloom", \.bloom)
                row("Width leads height", \.bloomLead, 0...0.12)
                row("Neck snaps at", \.neckSnapFraction, 0.2...1)
                spring("Stub recoil", \.stubRecoil)
                row("Fill delay", \.fillDelay, 0...0.4)
                row("Fill", \.fillDuration, 0.02...0.5)
                spring("Retract", \.retract)
            }
            Section("Shoe and backdrop") {
                spring("Morph", \.morph)
                row("Backdrop in", \.backdropIn, 0.05...0.8)
                row("Backdrop out", \.backdropOut, 0.05...0.8)
                row("Wash in", \.washIn, 0.05...0.8)
                row("Controls delay", \.shoeControlsDelay, 0...0.5)
            }
            Section("Deal") {
                row("First card", \.dealFirstDelay, 0...0.3)
                row("Longest beat", \.dealMaximumBeat, 0.005...0.12)
                row("Beat budget", \.dealBeatBudget, 0.1...1)
                row("Start scale", \.dealStartScale, 0.05...1)
                row("Lean (degrees)", \.dealStartRotation, 0...30)
                spring("x", \.dealX)
                spring("y", \.dealY)
                spring("Scale", \.dealScale)
                spring("Spin", \.dealSpin)
            }
            Section("Collect") {
                row("Launch window", \.collectWindow, 0...0.4)
                row("Flight", \.collectDuration, 0.05...0.6)
            }
            // SPATIAL.md 4.5: a drop on a card's middle trades, a drop in a gap slides in.
            Section("Drag: trade or slide in") {
                row("Middle of a card (share of side, each way)", \.swapMiddle, 0.1...0.45)
                row("Keep the answer until outside by (share of side)", \.zoneKeep, 0...0.2)
                row("Board answers below (pt/s)", \.answerSpeed, 50...1500)
                row("Ready card slides toward home (share of side)", \.readyShift, 0...0.3)
                row("Ready card scale", \.readyScale, 1...1.1)
                row("Ready card leans further (degrees)", \.readyLean, 0...8)
                spring("Trade badge", \.tradeBadge)
                row("Trade badge fades at the drop", \.tradeBadgeDropFade, 0.02...0.3)
                row("Reduce Motion fades", \.reducedTrade, 0.05...0.4)
            }
            Section {
                Button("Reset to design values") { tuning.resetToDesign() }
            }
        }
        .formStyle(.grouped)
        .controlSize(.small)
    }

    private var cardCount: Binding<Double> {
        Binding(get: { Double(tuning.cardCount) }, set: { tuning.cardCount = Int($0) })
    }

    private var reduceMotion: Binding<Int> {
        Binding(get: { tuning.reduceMotionOverride.map { $0 ? 1 : 2 } ?? 0 },
                set: { tuning.reduceMotionOverride = $0 == 0 ? nil : $0 == 1 })
    }

    private func row(_ title: String, _ key: WritableKeyPath<MotionValues, Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(String(format: "%@: %.3f", title, tuning.values[keyPath: key])) {
            Slider(value: Binding(get: { tuning.values[keyPath: key] }, set: { tuning.values[keyPath: key] = $0 }), in: range)
                .accessibilityLabel(title)
        }
    }

    private func spring(_ title: String, _ key: WritableKeyPath<MotionValues, SpringToken>) -> some View {
        Group {
            row("\(title) response", key.appending(path: \.response), 0.05...1.2)
            row("\(title) damping", key.appending(path: \.damping), 0.2...1.0)
        }
    }
}
#endif
