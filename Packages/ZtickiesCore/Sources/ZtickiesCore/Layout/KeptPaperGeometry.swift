import CoreGraphics
import Foundation

/// Visual pass block 5: a board card's picture turning into the floating sticky's paper. Top-left coordinates,
/// y down, as SwiftUI lays out: a positive turn is clockwise on screen.
public enum KeptPaperGeometry {
    /// `point` turned by `degrees` about `anchor`.
    public static func turned(_ point: CGPoint, about anchor: CGPoint, degrees: Double) -> CGPoint {
        let angle = degrees * .pi / 180
        let dx = Double(point.x - anchor.x), dy = Double(point.y - anchor.y)
        return CGPoint(x: Double(anchor.x) + dx * cos(angle) - dy * sin(angle),
                       y: Double(anchor.y) + dx * sin(angle) + dy * cos(angle))
    }

    /// Where the middle of a floating paper is drawn: the paper hangs from the middle of its top edge and turns
    /// about it by its tilt, so a picture turned about its own middle must stand here to cover it exactly.
    public static func hangingCentre(_ frame: CGRect, degrees: Double) -> CGPoint {
        turned(CGPoint(x: frame.midX, y: frame.midY), about: CGPoint(x: frame.midX, y: frame.minY), degrees: degrees)
    }
}

/// Where the question about stickies left out sits at launch: in the listening chip's place (its top where the
/// chip's top is, centred on the screen, under the notch), as wide as it needs but inside the margins. The window
/// reaches the screen's top, so the capsule can drop in from the edge. Global AppKit points (y up), as
/// `ListeningGeometry`.
public struct KeptQuestionLayout: Sendable, Equatable {
    public let capsule: CGRect
    public let window: CGRect

    public init(screenFrame: CGRect, topInset: CGFloat, metrics m: ListeningMetrics, size: CGSize) {
        let top = screenFrame.maxY - topInset - m.dropGap - m.dropSize - m.slipGap
        let width = min(size.width, max(0, screenFrame.width - 2 * m.margin))
        capsule = CGRect(x: screenFrame.midX - width / 2, y: top - size.height, width: width, height: size.height)
        window = CGRect(x: capsule.minX - m.margin, y: capsule.minY - m.margin, width: width + 2 * m.margin,
                        height: screenFrame.maxY - capsule.minY + m.margin)
    }

    /// The capsule in the window's own points, origin at its top-left, as SwiftUI lays out.
    public var local: CGRect {
        CGRect(x: capsule.minX - window.minX, y: window.maxY - capsule.maxY, width: capsule.width, height: capsule.height)
    }
}
