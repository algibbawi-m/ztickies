import Foundation
import CoreGraphics

public struct OverlayMetrics: Sendable {
    public var windowWidth, windowDepth, peekWidth, peekHeight, peekGap: CGFloat
    public var screenMargin, keepAlivePadding, beadWidth, beadHeight: CGFloat

    public init(windowWidth: CGFloat, windowDepth: CGFloat, peekWidth: CGFloat, peekHeight: CGFloat,
                peekGap: CGFloat, screenMargin: CGFloat, keepAlivePadding: CGFloat,
                beadWidth: CGFloat, beadHeight: CGFloat) {
        self.windowWidth = windowWidth
        self.windowDepth = windowDepth
        self.peekWidth = peekWidth
        self.peekHeight = peekHeight
        self.peekGap = peekGap
        self.screenMargin = screenMargin
        self.keepAlivePadding = keepAlivePadding
        self.beadWidth = beadWidth
        self.beadHeight = beadHeight
    }
}

/// All rectangles use global AppKit points (y up), including negative screen origins.
public struct OverlayGeometry: Sendable {
    public let windowFrame: CGRect
    public let peekFrame: CGRect
    public let beadFrame: CGRect
    private let padding: CGFloat

    public init(screenFrame: CGRect, topInset: CGFloat, hasNotch: Bool, metrics: OverlayMetrics) {
        windowFrame = CGRect(x: screenFrame.midX - metrics.windowWidth / 2,
                             y: screenFrame.maxY - topInset - metrics.windowDepth,
                             width: metrics.windowWidth, height: topInset + metrics.windowDepth)
        let width = min(metrics.peekWidth, max(0, screenFrame.width - metrics.screenMargin))
        peekFrame = CGRect(x: screenFrame.midX - width / 2,
                           y: screenFrame.maxY - topInset - metrics.peekGap - metrics.peekHeight,
                           width: width, height: metrics.peekHeight)
        let beadTop = hasNotch ? screenFrame.maxY - topInset : screenFrame.maxY + metrics.beadHeight / 2
        beadFrame = CGRect(x: screenFrame.midX - metrics.beadWidth / 2,
                           y: beadTop - metrics.beadHeight, width: metrics.beadWidth, height: metrics.beadHeight)
        padding = metrics.keepAlivePadding
    }

    public func acceptsPeekClick(at point: CGPoint, hotZone: CGRect, isOpen: Bool) -> Bool {
        guard isOpen else { return false }
        return peekFrame.contains(point) || Self.containsIncludingEdges(triggerClickFrame(hotZone: hotZone), point)
    }

    public func triggerClickFrame(hotZone: CGRect) -> CGRect {
        // The owner's hover-then-click path also covers the small gap below the notch/bead.
        CGRect(x: hotZone.minX, y: peekFrame.maxY, width: hotZone.width,
               height: max(0, hotZone.maxY - peekFrame.maxY))
    }

    public func keepsPeekAlive(at point: CGPoint, hotZone: CGRect) -> Bool {
        let expanded = peekFrame.insetBy(dx: -padding, dy: -padding)
        let bridge = CGRect(x: min(hotZone.minX, expanded.minX), y: peekFrame.maxY,
                            width: max(hotZone.maxX, expanded.maxX) - min(hotZone.minX, expanded.minX),
                            height: max(0, hotZone.maxY - peekFrame.maxY))
        return Self.containsIncludingEdges(hotZone, point) || Self.containsIncludingEdges(expanded, point)
            || Self.containsIncludingEdges(bridge, point)
    }

    public static func screenID(at point: CGPoint, frames: [UInt32: CGRect]) -> UInt32? {
        // Prefer a screen's interior at shared boundaries, then accept the physical top edge.
        frames.first(where: { $0.value.contains(point) })?.key
            ?? frames.sorted(by: { $0.key < $1.key }).first(where: { containsIncludingEdges($0.value, point) })?.key
    }

    private static func containsIncludingEdges(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }
}
