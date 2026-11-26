#if DEBUG
import AppKit
import os

/// Debug-only measuring run, started with the launch option `-ZtickiesBench <cards>`.
/// It replays the deal and the drop and writes each frame-meter report to the system log,
/// so frame numbers can be read without anyone at the screen.
@MainActor
enum MotionBench {
    private static let log = Logger(subsystem: "org.ztickies.app.dev", category: "bench")

    static func runIfRequested(_ coordinator: OverlayCoordinator) {
        let cards = UserDefaults.standard.integer(forKey: "ZtickiesBench")
        guard cards > 0 else { return }
        MotionTuning.shared.cardCount = cards
        // `-ZtickiesBenchSurface plain` measures without glass and blur, to separate their cost from the cards'.
        if UserDefaults.standard.string(forKey: "ZtickiesBenchSurface") == "plain" { MotionTuning.shared.surface = .plain }
        CardSnapshot.prewarmForCurrentSettings()
        coordinator.prewarmSpread()
        FrameMeter.shared.onReport = { report in log.notice("ZtickiesBench \(report.text, privacy: .public)") }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if let screen = NSScreen.main {
                log.notice("ZtickiesBench screen \(Int(screen.frame.width))x\(Int(screen.frame.height)) pt at \(Int(screen.backingScaleFactor))x, \(screen.maximumFramesPerSecond) Hz max")
            }
            for _ in 0..<5 {
                coordinator.replayDeal()
                try? await Task.sleep(for: .seconds(1.6))
                coordinator.collectNow()
                try? await Task.sleep(for: .seconds(1.0))
            }
            for _ in 0..<3 {
                coordinator.replayDrop()
                try? await Task.sleep(for: .seconds(1.2))
                coordinator.close()
                try? await Task.sleep(for: .seconds(0.6))
            }
            log.notice("ZtickiesBench done")
        }
    }
}
#endif
