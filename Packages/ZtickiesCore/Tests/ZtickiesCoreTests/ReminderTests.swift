import Foundation
import Testing
@testable import ZtickiesCore

struct ReminderTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0,
                      calendar: Calendar = .current) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    @Test func firstFutureDateWinsInTextOrderAndItsWordsLeaveTheTitle() throws {
        let now = try date(2030, 1, 1)
        let suggestion = ReminderSuggestion(
            text: "Call the bank December 2, 2031 at 10:00 AM\nAugust 4, 2029 at 9:00 AM\nApril 5, 2030 at 3:00 PM",
            now: now
        )
        #expect(suggestion.title == "Call the bank")
        #expect(suggestion.hasDetectedDate)
        #expect(try suggestion.date == date(2031, 12, 2, hour: 10))
    }

    @Test func pastDatesAreSkippedAndDatesOnOtherLinesLeaveTheTitleAlone() throws {
        let suggestion = try ReminderSuggestion(text: "Book the lab\nAugust 4, 2029 at 9:00 AM\nApril 5, 2030 at 3:00 PM",
                                                now: date(2030, 1, 1))
        #expect(suggestion.title == "Book the lab")
        #expect(suggestion.hasDetectedDate)
        #expect(try suggestion.date == date(2030, 4, 5, hour: 15))
    }

    @Test func noFutureDateDefaultsToTomorrowNineAndAnEmptyTitleUsesReminder() throws {
        let now = try date(2030, 2, 8, hour: 16, minute: 30)
        let plain = ReminderSuggestion(text: "Call the bank\nBring the forms", now: now)
        let emptyTitle = ReminderSuggestion(text: " \nBring the forms", now: now)
        let dateOnly = ReminderSuggestion(text: "December 2, 2031 at 10:00 AM", now: now)
        #expect(plain.title == "Call the bank")
        #expect(!plain.hasDetectedDate)
        #expect(try plain.date == date(2030, 2, 9, hour: 9))
        #expect(emptyTitle.title == "Reminder")
        #expect(dateOnly.title == "Reminder")
    }

    @Test func quickChoicesUseTheConfiguredCalendar() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        calendar.firstWeekday = 2
        let now = try date(2030, 3, 9, hour: 16, minute: 30, calendar: calendar)
        let later = ReminderQuickChoice.laterToday.date(after: now, calendar: calendar)
        #expect(later > now)
        #expect(calendar.isDate(later, inSameDayAs: now))
        #expect(try ReminderQuickChoice.tomorrow.date(after: now, calendar: calendar)
                == date(2030, 3, 10, hour: 9, calendar: calendar))
        #expect(try ReminderQuickChoice.nextWeek.date(after: now, calendar: calendar)
                == date(2030, 3, 11, hour: 9, calendar: calendar))
    }

    @Test func optionalDatesRoundTripWithoutWritingAnEmptyListOrLosingOtherFields() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var details = NoteDetails(id: UUID(), created: now, rank: "V")
        details.unknownFields["future"] = .string("unchanged")
        let older = try details.encodedData()
        #expect(!String(decoding: older, as: UTF8.self).contains("\"reminders\""))
        #expect(try NoteDetails.decode(older).reminders.isEmpty)

        details.reminders = [now, now.addingTimeInterval(3600), now]
        let decoded = try NoteDetails.decode(details.encodedData())
        #expect(decoded == details)
        #expect(decoded.unknownFields["future"] == .string("unchanged"))

        details.reminders = []
        details.unknownFields["reminders"] = .object(["futureFormat": .string("keep me")])
        let future = try NoteDetails.decode(details.encodedData())
        #expect(future.reminders.isEmpty)
        #expect(future.unknownFields["reminders"] == details.unknownFields["reminders"])
    }

    @Test func bellUsesTheSoonestFutureDateOnlyForActiveNotes() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let first = now.addingTimeInterval(10)
        let second = now.addingTimeInterval(20)
        var details = NoteDetails(id: UUID(), created: now, rank: "V")
        details.reminders = [second, now, first, now.addingTimeInterval(-1)]
        #expect(details.nextReminder(after: now) == first)
        #expect(details.nextReminder(after: first) == second)
        #expect(details.nextReminder(after: second) == nil)
        details.doneAt = now
        #expect(details.nextReminder(after: now) == nil)
        details.doneAt = nil
        details.deletedAt = now
        #expect(details.nextReminder(after: now) == nil)
    }

    @Test func undoRecordExpiresAtTheExactBoundary() throws {
        let addedAt = Date(timeIntervalSince1970: 2_000_000_000)
        let due = addedAt.addingTimeInterval(3600)
        let expiresAt = addedAt.addingTimeInterval(4)
        let note = UUID()
        let record = ReminderUndoRecord(identifier: "test-reminder", note: note, date: due, expiresAt: expiresAt)
        #expect(record.isAvailable(at: addedAt))
        #expect(record.isAvailable(at: expiresAt.addingTimeInterval(-0.01)))
        #expect(!record.isAvailable(at: expiresAt))
        #expect(try JSONDecoder().decode(ReminderUndoRecord.self, from: JSONEncoder().encode(record)) == record)
    }
}
