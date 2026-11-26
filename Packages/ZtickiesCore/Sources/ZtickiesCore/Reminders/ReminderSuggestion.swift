import Foundation

public struct ReminderSuggestion: Equatable, Sendable {
    public let title: String
    public let date: Date
    public let hasDetectedDate: Bool

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    public init(text: String, now: Date = Date(), calendar: Calendar = .current) {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let match = Self.detector?.matches(in: text, range: range).first { match in
            match.date.map { $0 > now } ?? false
        }
        date = match?.date ?? ReminderQuickChoice.tomorrow.date(after: now, calendar: calendar)
        hasDetectedDate = match != nil

        let firstLine = String(text.prefix { !$0.isNewline })
        let lineRange = NSRange(location: 0, length: firstLine.utf16.count)
        let overlap = match.map { NSIntersectionRange(lineRange, $0.range) }
        let words: String
        if let overlap, overlap.length > 0 {
            // The detector reports UTF-16 offsets. Remove only the part of the match on the title line.
            let remainder = (firstLine as NSString).replacingCharacters(in: overlap, with: " ")
            let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",.;:·-–—"))
            words = remainder.trimmingCharacters(in: separators).split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        } else {
            words = firstLine.trimmingCharacters(in: .whitespaces)
        }
        title = words.isEmpty ? "Reminder" : words
    }
}

public enum ReminderQuickChoice: String, CaseIterable, Sendable {
    case laterToday, tomorrow, nextWeek

    public var title: String {
        switch self {
        case .laterToday: "Later today"
        case .tomorrow: "Tomorrow"
        case .nextWeek: "Next week"
        }
    }

    public func date(after now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .laterToday:
            let inAnHour = now.addingTimeInterval(3600)
            guard let end = calendar.dateInterval(of: .day, for: now)?.end, inAnHour >= end else { return inAnHour }
            let lastSecond = end.addingTimeInterval(-1)
            return lastSecond > now ? lastSecond : now.addingTimeInterval(end.timeIntervalSince(now) / 2)
        case .tomorrow:
            let day = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
            return nineAM(on: day, calendar: calendar)
        case .nextWeek:
            let day = calendar.dateInterval(of: .weekOfYear, for: now)?.end ?? now.addingTimeInterval(604_800)
            return nineAM(on: day, calendar: calendar)
        }
    }

    private func nineAM(on day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }
}
