import Foundation

/// How long a completed sticky stays in the Done pile.
public enum DoneRetention: String, CaseIterable, Sendable {
    case sevenDays, thirtyDays, ninetyDays, never

    public var title: String {
        if let days { return "\(days) days" }
        return "Never"
    }

    public func cutoff(asOf now: Date) -> Date? {
        days.map { now.addingTimeInterval(-TimeInterval($0) * 86_400) }
    }

    var days: Int? {
        switch self {
        case .sevenDays: 7
        case .thirtyDays: 30
        case .ninetyDays: 90
        case .never: nil
        }
    }
}
