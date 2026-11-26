import SwiftUI

/// The water that hangs from the top edge (owner's brief, Nov 12; DESIGN.md 5, Path B): the bead at rest,
/// the heavy drop as it gathers, the neck as it pinches, and the stub that springs back when the drop lets go.
/// All sizes are points below the edge; the outline is symmetric about the centre line.
nonisolated struct Liquid: Equatable, Sendable {
    /// Half the width of the water where it touches the edge.
    var baseHalf: CGFloat
    /// How far the water at the edge hangs.
    var baseDepth: CGFloat
    /// The bulb's centre below the edge.
    var bulbDrop: CGFloat
    var bulbRadius: CGFloat
    /// Half the width of the thread between the edge and the bulb. 0: none.
    var neckHalf: CGFloat
    /// The pointed remnant under the stub, just after the snap.
    var tail: CGFloat

    @MainActor static func rest(depth: CGFloat) -> Liquid {
        // The belly is there at rest, round, but wholly above the edge. So on the way to and from rest
        // it comes down, or goes up, as a round body: it never shrinks to a small bump under the bead.
        Liquid(baseHalf: Theme.beadWidth / 2, baseDepth: depth, bulbDrop: -Theme.dropHiddenBelly,
               bulbRadius: Theme.dropHiddenBelly, neckHalf: 0, tail: 0)
    }
}

/// One outline for the whole body of water. The edge is the rect's top; the centre line is its middle.
/// Where the parts meet (edge water, thread, bulb) the outline is softened, as surface tension would.
nonisolated struct LiquidShape: InsettableShape {
    /// The outline's fixed numbers, read from Theme where the shape is made (a shape is drawn off the main actor).
    struct Style: Equatable, Sendable {
        var softness: CGFloat
        var softAfter: CGFloat
        var roundAfter: CGFloat
        var neckTaper: CGFloat
        var tailHalf: CGFloat

        @MainActor static var standard: Style {
            Style(softness: Theme.dropSoftness, softAfter: Theme.dropSoftAfter, roundAfter: Theme.dropRoundAfter,
                  neckTaper: Theme.dropNeckTaper, tailHalf: Theme.dropTailHalf)
        }
    }

    var liquid: Liquid
    /// Points sideways per point of depth, positive to the right: a shear, so a round cap stays one round cap.
    var lean: CGFloat
    /// The bead's depth at rest. At rest the outline is exact; the softening grows with the hang.
    let restDepth: CGFloat
    let style: Style

    init(liquid: Liquid, lean: CGFloat = 0, restDepth: CGFloat, style: Style) {
        self.liquid = liquid
        self.lean = lean
        self.restDepth = restDepth
        self.style = style
    }

    typealias Pair = AnimatablePair<CGFloat, CGFloat>
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<Pair, AnimatablePair<Pair, Pair>>> {
        get {
            AnimatablePair(lean, AnimatablePair(Pair(liquid.baseHalf, liquid.baseDepth),
                                                AnimatablePair(Pair(liquid.bulbDrop, liquid.bulbRadius),
                                                               Pair(liquid.neckHalf, liquid.tail))))
        }
        set {
            lean = newValue.first
            let shape = newValue.second
            liquid = Liquid(baseHalf: shape.first.first, baseDepth: shape.first.second,
                            bulbDrop: shape.second.first.first, bulbRadius: shape.second.first.second,
                            neckHalf: shape.second.second.first, tail: shape.second.second.second)
        }
    }

    func inset(by amount: CGFloat) -> LiquidShape { self }

    func path(in rect: CGRect) -> Path {
        let profile = Self.profile(liquid, restDepth: restDepth, style: style)
        var path = Path()
        guard let first = profile.first else { return path }
        // Each row shifts by `lean` × its depth; the base at the edge does not move.
        path.move(to: CGPoint(x: rect.midX - first.half + lean * first.y, y: rect.minY + first.y))
        for point in profile.dropFirst() {
            path.addLine(to: CGPoint(x: rect.midX - point.half + lean * point.y, y: rect.minY + point.y))
        }
        for point in profile.reversed() {
            path.addLine(to: CGPoint(x: rect.midX + point.half + lean * point.y, y: rect.minY + point.y))
        }
        path.closeSubpath()
        return path
    }

    /// Half-widths from the edge down to the lowest point, closer together toward the bottom, where the outline closes.
    static func profile(_ l: Liquid, restDepth: CGFloat, style: Style) -> [(y: CGFloat, half: CGFloat)] {
        let depth = max(l.baseDepth, 0.1)
        let hasBulb = l.bulbRadius > 0.05 && l.bulbDrop + l.bulbRadius > 0.05
        let hang = max(depth + max(0, l.tail), hasBulb ? l.bulbDrop + l.bulbRadius : 0)
        let softness = style.softness * min(1, max(0, (hang - restDepth) / style.softAfter))
        let bottom = hasBulb ? hang : hang + 2 * softness
        // How round the edge water is: a capsule's end at rest, an ellipse once it hangs.
        let round = min(1, max(0, (depth - restDepth) / style.roundAfter))
        let tailHalf = min(style.tailHalf, l.tail / 2)

        func raw(_ y: CGFloat) -> CGFloat {
            var half: CGFloat = 0
            if y <= depth {
                let capsule = max(l.baseHalf - depth, 0) + (depth * depth - y * y).squareRoot()
                let ellipse = l.baseHalf * (1 - (y / depth) * (y / depth)).squareRoot()
                half = capsule + (ellipse - capsule) * round
            }
            if hasBulb {
                let dy = y - l.bulbDrop
                if abs(dy) <= l.bulbRadius { half = max(half, (l.bulbRadius * l.bulbRadius - dy * dy).squareRoot()) }
                // The thread is thinner toward the bulb: that is where it will break.
                if y <= l.bulbDrop { half = max(half, l.neckHalf * (1 - style.neckTaper * y / max(l.bulbDrop, 0.1))) }
            }
            if l.tail > 0, y <= depth + l.tail {
                let along = max(0, (y - depth) / l.tail)
                half = max(half, tailHalf * pow(1 - along, 1.5))
            }
            return half
        }

        // The softened outline: the raw one averaged along its length, twice, on an even grid.
        let grid: CGFloat = 0.5
        var soft: [CGFloat] = []
        if softness > 0.05 {
            let count = Int((bottom / grid).rounded(.up)) + 1
            soft = (0..<count).map { raw(CGFloat($0) * grid) }
            let reach = max(1, Int((softness / grid).rounded()))
            for _ in 0..<2 {
                var next = soft
                for index in soft.indices {
                    var sum: CGFloat = 0
                    for offset in -reach...reach {
                        let other = index + offset
                        sum += other < 0 ? soft[0] : (other >= count ? 0 : soft[other])
                    }
                    next[index] = sum / CGFloat(2 * reach + 1)
                }
                soft = next
            }
        }
        func softened(_ y: CGFloat) -> CGFloat {
            let position = y / grid
            let index = min(max(Int(position), 0), soft.count - 1)
            let nextIndex = min(index + 1, soft.count - 1)
            return soft[index] + (soft[nextIndex] - soft[index]) * (position - CGFloat(index))
        }

        let steps = 96
        return (0...steps).map { step in
            let along = CGFloat(step) / CGFloat(steps)
            let y = bottom * (1 - (1 - along) * (1 - along))
            guard !soft.isEmpty else { return (y, raw(y)) }
            // The bulb's bottom stays a true circle; the softening fades out below its middle.
            var share: CGFloat = 1
            if hasBulb {
                let from = l.bulbDrop + l.bulbRadius * 0.2, to = l.bulbDrop + l.bulbRadius * 0.6
                let t = min(1, max(0, (y - from) / max(to - from, 0.1)))
                share = 1 - t * t * (3 - 2 * t)
            }
            return (y, raw(y) + (softened(y) - raw(y)) * share)
        }
    }
}
