import Foundation

/// A reminder's time in plain words (visual pass block 2: Reminders). Short, for the toast, a chip and the card:
/// "Fri 10 AM", "Fri 10:30 AM", or "Fri 10:00" on a 24-hour clock. Long, for the bar: "Fri, Nov 27 · 10 AM".
/// Minutes are left out only at :00 and only on a 12-hour clock.
public enum ReminderTimeText {
    public static func short(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        "\(format(date, "EEE", locale, timeZone)) \(time(date, locale: locale, timeZone: timeZone))"
    }

    public static func long(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        "\(format(date, "EEEMMMd", locale, timeZone)) · \(time(date, locale: locale, timeZone: timeZone))"
    }

    private static func time(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let onTheHour = calendar.component(.minute, from: date) == 0
        let twelveHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") ?? false
        let template = twelveHour ? (onTheHour ? "ha" : "hmma") : "HHmm"
        return format(date, template, locale, timeZone)
    }

    private static func format(_ date: Date, _ template: String, _ locale: Locale, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        var calendar = locale.calendar
        calendar.timeZone = timeZone
        formatter.calendar = calendar
        formatter.setLocalizedDateFormatFromTemplate(template)
        // The formatter puts a narrow no-break space before AM and PM; the readings use a plain one.
        return formatter.string(from: date)
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}
