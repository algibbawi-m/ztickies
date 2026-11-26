#if DEBUG
import AppKit
import QuartzCore
import SwiftUI

/// Debug-only: records, frame by frame, where Focus draws the paper, the card's writing on it and the live
/// text, as SwiftUI computes them during the opening. It runs with `-ZtickiesEditorCheck focusbench` and prints,
/// per frame, how far the live text's first line is from the writing's first line on the paper. While the live
/// text shows, a gap there is text that has arrived before its paper (the owner's report, Nov 17). Once the
/// writing has faded out its last place is kept, so after a jump to the end the gap reads a few points.
/// `-ZtickiesFocusStall <ms>` adds a busy wait to the editor's set-up, as a heavier sticky would.
@MainActor
enum FocusTrace {
    struct Sample { let time: CFTimeInterval; let name: String; let rect: CGRect; let value: Double }
    private(set) static var recording = false
    private static var origin: CFTimeInterval = 0
    private static var samples: [Sample] = []
    private static var notes: [String] = []

    private static var link: CADisplayLink?
    private static var target = LinkTarget()
    @MainActor private final class LinkTarget: NSObject {
        @objc func tick(_ link: CADisplayLink) { FocusTrace.sampleNative() }
    }
    static weak var textView: NSView?
    private static var lastNative = ""
    private static var lastAnimations = ""

    static func begin(screen: NSScreen?) {
        recording = true
        origin = CACurrentMediaTime()
        samples = []
        notes = []
        lastNative = ""
        lastAnimations = ""
        link?.invalidate()
        guard let screen else { return }
        let link = screen.displayLink(target: target, selector: #selector(LinkTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Per display frame: what Core Animation holds for the live text (its opacity through every layer above
    /// it), and which layers carry Core Animation animations. Those would keep moving while the main thread
    /// is busy, unlike SwiftUI's own interpolation. Each is noted when it changes.
    static func sampleNative() {
        guard recording, let text = textView as? NSTextView, let window = text.window else { return }
        var opacity = 1.0
        var view: NSView? = text
        while let current = view {
            if current.isHidden { opacity = 0 }
            if let layer = current.layer { opacity *= Double(layer.isHidden ? 0 : layer.opacity) }
            view = current.superview
        }
        let native = String(format: "live text layer opacity %.2f", opacity)
        if native != lastNative { lastNative = native; note(native) }
        let animations = layerAnimations(in: window)
        if animations != lastAnimations { lastAnimations = animations; note(animations) }
    }

    static func record(_ name: String, rect: CGRect, value: Double) {
        guard recording else { return }
        samples.append(Sample(time: CACurrentMediaTime(), name: name, rect: rect, value: value))
    }

    /// `-ZtickiesFocusStall <ms>`: holds the main thread this long when the editor is first set up in its window,
    /// as a heavier sticky or a slower Mac would. It shows whether anything runs on a clock other than the paper's.
    static func injectStall() {
        let milliseconds = UserDefaults.standard.double(forKey: "ZtickiesFocusStall")
        guard milliseconds > 0 else { return }
        let end = CACurrentMediaTime() + milliseconds / 1000
        while CACurrentMediaTime() < end {}
        note(String(format: "injected stall %.0f ms", milliseconds))
    }

    static func note(_ text: String) {
        guard recording else { return }
        notes.append(String(format: "+%.1f %@", (CACurrentMediaTime() - origin) * 1000, text))
    }

    private static func layerAnimations(in window: NSWindow) -> String {
        guard let root = window.contentView?.layer else { return "no layers" }
        var layers = 0
        var keys: [String: Int] = [:]
        func walk(_ layer: CALayer) {
            layers += 1
            for name in layer.animationKeys() ?? [] {
                let path = (layer.animation(forKey: name) as? CAPropertyAnimation)?.keyPath ?? "?"
                let frame = layer.convert(layer.bounds, to: root)
                keys["\(path) on \(type(of: layer)) \(Int(frame.width))x\(Int(frame.height))", default: 0] += 1
            }
            layer.sublayers?.forEach(walk)
        }
        walk(root)
        return "Core Animation animations in \(layers) layers: "
            + (keys.isEmpty ? "none" : keys.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: ", "))
    }

    /// One line per sample of the paper, then the largest distance between the live text and the writing
    /// while the live text is at least partly shown.
    static func end(report: (String) -> Void) {
        guard recording else { return }
        recording = false
        link?.invalidate()
        link = nil
        for line in notes { report("TRACE \(line)") }
        var writing: Sample?, live: Sample?
        var worst = 0.0, worstAt = 0.0, worstOpacity = 0.0
        var first: CFTimeInterval?
        var firstShown: String?
        var paperStart: CGRect?
        for sample in samples {
            switch sample.name {
            case "writing": writing = sample
            case "live": live = sample
            default: break
            }
            guard sample.name == "paper" else { continue }
            if paperStart == nil { paperStart = sample.rect }
            if first == nil, let paperStart, sample.rect != paperStart { first = sample.time }
            let opacity = live?.value ?? 0
            var lead = 0.0
            if let writing, let live {
                // The writing's first line: the paper's corner plus the writing's animated offset.
                let written = CGPoint(x: sample.rect.minX + writing.rect.minX, y: sample.rect.minY + writing.rect.minY)
                // The live text's first line: the editor's corner plus its margin and first-line drop,
                // which is where the writing lands when the paper has arrived.
                let shown = CGPoint(x: live.rect.minX + writing.rect.width, y: live.rect.minY + writing.rect.height)
                lead = hypot(shown.x - written.x, shown.y - written.y)
                if opacity > 0.01, lead > worst { worst = lead; worstAt = sample.time; worstOpacity = opacity }
                if opacity > 0.01, firstShown == nil, let paperStart {
                    let progress = (sample.rect.width - paperStart.width) / max(1, live.rect.width - paperStart.width)
                    firstShown = String(format: "live text first shown at +%.1f ms: paper %.1f%% of the way, live-vs-writing %.1f pt",
                                        (sample.time - origin) * 1000, progress * 100, lead)
                }
            }
            report(String(format: "TRACE +%.1f paper %.1f,%.1f %.1fx%.1f writing scale %.3f live opacity %.2f live-vs-writing %.1f pt",
                          (sample.time - origin) * 1000, sample.rect.minX, sample.rect.minY, sample.rect.width,
                          sample.rect.height, writing?.value ?? 0, opacity, lead))
        }
        report("TRACE " + (firstShown ?? "live text never shown"))
        report(String(format: "TRACE paper first moved +%.1f ms; worst live-vs-writing gap while live text shows %.1f pt at +%.1f ms (live opacity %.2f)",
                      ((first ?? origin) - origin) * 1000, worst, (worstAt - origin) * 1000, worstOpacity))
        samples = []
    }
}

/// Reports its animated value each time SwiftUI computes a frame of it. A geometry effect is asked for its
/// transform on every frame of an animation; it changes nothing here.
struct FocusTraceProbe: GeometryEffect {
    let name: String
    var rect: CGRect
    var value: Double
    let extra: CGSize

    var animatableData: AnimatablePair<CGRect.AnimatableData, Double> {
        get { AnimatablePair(rect.animatableData, value) }
        set { rect.animatableData = newValue.first; value = newValue.second }
    }

    nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
        let rect = CGRect(origin: rect.origin, size: extra == .zero ? rect.size : extra)
        let name = name, value = value
        MainActor.assumeIsolated { FocusTrace.record(name, rect: rect, value: value) }
        return ProjectionTransform()
    }
}
#endif
