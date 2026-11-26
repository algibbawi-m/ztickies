import Foundation
import CoreGraphics

public struct FocusMetrics: Equatable, Sendable {
    public var widthFraction: CGFloat
    public var minimumWidth: CGFloat
    public var maximumWidth: CGFloat
    public var minimumHeightRatio: CGFloat
    public var maximumHeightFraction: CGFloat
    public var verticalOffset: CGFloat

    public init(widthFraction: CGFloat, minimumWidth: CGFloat, maximumWidth: CGFloat,
                minimumHeightRatio: CGFloat, maximumHeightFraction: CGFloat, verticalOffset: CGFloat) {
        self.widthFraction = widthFraction
        self.minimumWidth = minimumWidth
        self.maximumWidth = maximumWidth
        self.minimumHeightRatio = minimumHeightRatio
        self.maximumHeightFraction = maximumHeightFraction
        self.verticalOffset = verticalOffset
    }
}

public enum FocusLayout {
    public static func frame(screenSize: CGSize, visibleArea: CGRect, contentHeight: CGFloat,
                             metrics: FocusMetrics) -> CGRect {
        let width = min(metrics.maximumWidth, max(metrics.minimumWidth, metrics.widthFraction * screenSize.width))
        let height = min(screenSize.height * metrics.maximumHeightFraction,
                         max(width * metrics.minimumHeightRatio, contentHeight))
        return CGRect(x: screenSize.width / 2 - width / 2,
                      y: visibleArea.midY - metrics.verticalOffset - height / 2, width: width, height: height)
    }
}
