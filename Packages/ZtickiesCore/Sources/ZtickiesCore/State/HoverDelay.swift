import Foundation

/// The hover delay setting (DESIGN.md 4): 0.00 to 1.00 s in steps of 0.05, 0.25 s unless changed.
public enum HoverDelay {
    public static let standard: TimeInterval = 0.25
    public static let range: ClosedRange<TimeInterval> = 0...1
    public static let step: TimeInterval = 0.05

    /// The nearest allowed value.
    public static func snapped(_ value: TimeInterval) -> TimeInterval {
        let limited = min(range.upperBound, max(range.lowerBound, value))
        let steps = (1 / step).rounded()
        return (limited * steps).rounded() / steps
    }

    /// As the settings window shows it: "0.25 s".
    public static func label(_ value: TimeInterval) -> String {
        String(format: "%.2f s", snapped(value))
    }
}
