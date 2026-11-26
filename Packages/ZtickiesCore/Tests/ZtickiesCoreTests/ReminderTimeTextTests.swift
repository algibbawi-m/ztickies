import Foundation
import Testing
@testable import ZtickiesCore

/// Visual pass block 2: a reminder's time in plain words, for the toast, the bar and the card. Fixed locales and
/// time zones, so the readings do not depend on the Mac that runs the tests.
struct ReminderTimeTextTests {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let london = TimeZone(identifier: "Europe/London")!

    private func date(_ hour: Int, _ minute: Int, in zone: TimeZone) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // Friday, November 27, 2026.
        return try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: hour, minute: minute)))
    }

    @Test func shortReadingDropsZeroMinutesOnATwelveHourClock() throws {
        let us = Locale(identifier: "en_US")
        #expect(ReminderTimeText.short(try date(10, 0, in: newYork), locale: us, timeZone: newYork) == "Fri 10 AM")
        #expect(ReminderTimeText.short(try date(10, 30, in: newYork), locale: us, timeZone: newYork) == "Fri 10:30 AM")
    }

    @Test func shortReadingKeepsMinutesOnATwentyFourHourClock() throws {
        let gb = Locale(identifier: "en_GB")
        #expect(ReminderTimeText.short(try date(10, 0, in: london), locale: gb, timeZone: london) == "Fri 10:00")
    }

    @Test func longReadingAddsTheDate() throws {
        let us = Locale(identifier: "en_US")
        #expect(ReminderTimeText.long(try date(10, 0, in: newYork), locale: us, timeZone: newYork) == "Fri, Nov 27 · 10 AM")
        #expect(ReminderTimeText.long(try date(10, 30, in: newYork), locale: us, timeZone: newYork)
                == "Fri, Nov 27 · 10:30 AM")
    }

    @Test func readingFollowsTheTimeZone() throws {
        let us = Locale(identifier: "en_US")
        // 10 AM in New York is 3 PM in London.
        #expect(ReminderTimeText.short(try date(10, 0, in: newYork), locale: us, timeZone: london) == "Fri 3 PM")
    }
}
