import CoreGraphics

public struct ScreenGeometry: Sendable {
    public let id: UInt32
    public let frame: CGRect
    public let notchInset: CGFloat
    public let notchWidth: CGFloat

    public init(id: UInt32, frame: CGRect, notchInset: CGFloat = 0, notchWidth: CGFloat = 0) {
        self.id = id
        self.frame = frame
        self.notchInset = notchInset
        self.notchWidth = notchWidth
    }
}

// The app supplies DESIGN.md's dimensions from Theme; the core has no visual tokens.
public struct HotZoneMetrics: Sendable {
    public let notchPadding: CGFloat
    public let plainWidth: CGFloat
    public let edgeHeight: CGFloat
    public let stackedHeight: CGFloat

    public init(notchPadding: CGFloat, plainWidth: CGFloat, edgeHeight: CGFloat, stackedHeight: CGFloat) {
        self.notchPadding = notchPadding
        self.plainWidth = plainWidth
        self.edgeHeight = edgeHeight
        self.stackedHeight = stackedHeight
    }
}

public struct HotZone: Sendable {
    public let screenID: UInt32
    public let rect: CGRect
    public let requiresSlowPointer: Bool

    public init(screenID: UInt32, rect: CGRect, requiresSlowPointer: Bool) {
        self.screenID = screenID
        self.rect = rect
        self.requiresSlowPointer = requiresSlowPointer
    }

    public func contains(_ point: CGPoint) -> Bool {
        // CGRect.contains excludes maxY, but macOS can report the exact top edge.
        point.x >= rect.minX && point.x < rect.maxX && isInTopBand(point.y)
    }

    public func isInTopBand(_ y: CGFloat) -> Bool {
        y >= rect.minY && y <= rect.maxY
    }
}

public enum HotZoneGeometry {
    public static func zones(for screens: [ScreenGeometry], metrics: HotZoneMetrics) -> [HotZone] {
        screens.map { screen in
            let hasNotch = screen.notchInset > 0
            let width = hasNotch ? screen.notchWidth + 2 * metrics.notchPadding : metrics.plainWidth
            let minX = screen.frame.midX - width / 2
            let hasDisplayAbove = screens.contains { other in
                other.id != screen.id && other.frame.minY == screen.frame.maxY &&
                other.frame.minX < minX + width && other.frame.maxX > minX
            }
            let height = hasNotch ? screen.notchInset
                : (hasDisplayAbove ? metrics.stackedHeight : metrics.edgeHeight)
            // A pointer on its way to a screen above crosses the zone, notch or not; only a slow one means a hover.
            return HotZone(screenID: screen.id,
                           rect: CGRect(x: minX, y: screen.frame.maxY - height, width: width, height: height),
                           requiresSlowPointer: hasDisplayAbove)
        }
    }
}
