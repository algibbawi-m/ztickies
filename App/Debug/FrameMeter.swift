#if DEBUG
import AppKit
import Observation
import QuartzCore

/// Counts display-link callbacks while an animation runs. It measures this app's frame callbacks on the
/// main thread, not what the screen finally showed; the owner's eyes stay the judge (AGENTS.md, Testing).
@MainActor @Observable
final class FrameMeter: NSObject {
    static let shared = FrameMeter()

    struct Report: Sendable {
        let label: String
        let frames: Int
        let dropped: Int
        let longestMilliseconds: Double
        let longestAtMilliseconds: Double
        let refreshRate: Int
        let seconds: Double
        let firstCallbackMilliseconds: Double
        let longestCallbackMilliseconds: Double
        /// Every gap of more than one frame: when it began, counted from the request, and how long it was.
        var gaps: String = ""

        var text: String {
            let base = String(format: "%@: %d frames in %.2f s at %d Hz, %d dropped, longest gap %.1f ms at +%.0f ms",
                   label, frames, seconds, refreshRate, dropped, longestMilliseconds, longestAtMilliseconds)
            return label.hasPrefix("Focus probe")
                ? base + String(format: "; first callback %.1f ms from request, longest callback-arrival gap %.1f ms",
                                firstCallbackMilliseconds, longestCallbackMilliseconds)
                : base
        }
    }

    private(set) var reports: [Report] = []
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var stamps: [CFTimeInterval] = []
    @ObservationIgnored private var arrivals: [CFTimeInterval] = []
    @ObservationIgnored private var requested: CFTimeInterval = 0
    @ObservationIgnored private var label = ""
    @ObservationIgnored private var refreshRate = 60
    @ObservationIgnored var onReport: ((Report) -> Void)?

    func begin(_ label: String, screen: NSScreen? = NSScreen.main) {
        end(record: false)
        guard let screen else { return }
        self.label = label
        refreshRate = max(1, screen.maximumFramesPerSecond)
        stamps.removeAll(keepingCapacity: true)
        arrivals.removeAll(keepingCapacity: true)
        requested = ProcessInfo.processInfo.systemUptime
        StallTrace.begin()
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(refreshRate) / 2, maximum: Float(refreshRate),
                                                        preferred: Float(refreshRate))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func end(record: Bool = true) {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        guard record, stamps.count > 1 else { return }
        let nominal = 1 / Double(refreshRate)
        var dropped = 0
        var longest = 0.0
        var longestAt = 0.0
        var gaps: [String] = [String(format: "first stamp +%.0f", (stamps[0] - requested) * 1000)]
        for (previous, next) in zip(stamps, stamps.dropFirst()) {
            let gap = next - previous
            if gap > nominal * 1.5 { gaps.append(String(format: "+%.0f:%.0fms", (previous - requested) * 1000, gap * 1000)) }
            if gap > longest { longest = gap; longestAt = previous - stamps[0] }
            // A gap of two frame periods means one frame was missed, and so on.
            dropped += max(0, Int((gap / nominal).rounded()) - 1)
        }
        var report = Report(label: label, frames: stamps.count, dropped: dropped, longestMilliseconds: longest * 1000,
                            longestAtMilliseconds: longestAt * 1000,
                            refreshRate: refreshRate, seconds: stamps.last! - stamps.first!,
                            firstCallbackMilliseconds: ((arrivals.first ?? requested) - requested) * 1000,
                            longestCallbackMilliseconds: zip(arrivals, arrivals.dropFirst()).map { ($0.1 - $0.0) * 1000 }.max() ?? 0)
        report.gaps = gaps.joined(separator: " ")
        reports.insert(report, at: 0)
        if reports.count > 6 { reports.removeLast() }
        onReport?(report)
        StallTrace.dump()
    }

    @objc private func tick(_ link: CADisplayLink) {
        stamps.append(link.timestamp)
        arrivals.append(ProcessInfo.processInfo.systemUptime)
    }
}
#endif
