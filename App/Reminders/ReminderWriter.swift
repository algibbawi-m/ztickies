import EventKit
import Foundation

@MainActor
protocol ReminderWriting: AnyObject {
    /// Returns nil when Reminders access is unavailable, so the caller can offer sharing.
    func add(title: String, notes: String, due: Date) async throws -> String?
    func remove(_ identifier: String) throws
    func forget(_ identifier: String)
    /// Reminders access has been granted. Read without asking: the bar's privacy line shows until it is.
    var hasAccess: Bool { get }
}

@MainActor
final class EventKitReminderWriter: ReminderWriting {
    private lazy var store = EKEventStore()
    /// Hold only reminders this writer created, for the duration of the Undo offer.
    private var pending: [String: EKReminder] = [:]

    func add(title: String, notes: String, due: Date) async throws -> String? {
        do {
            let authorization = EKEventStore.authorizationStatus(for: .reminder)
            #if DEBUG
            RemindersCheck.recordManual("permission before Add: \(authorization.rawValue)")
            #endif
            switch authorization {
            case .notDetermined:
                guard try await store.requestFullAccessToReminders() else { return nil }
            case .fullAccess:
                break
            default:
                return nil
            }
            guard let list = store.defaultCalendarForNewReminders() else {
                guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return nil }
                throw WriteError.missingDefaultList
            }

            let reminder = EKReminder(eventStore: store)
            reminder.calendar = list
            reminder.title = title
            reminder.notes = notes
            // EventKit requires a Gregorian calendar for a reminder's timed due components.
            let calendar = Calendar(identifier: .gregorian)
            reminder.dueDateComponents = calendar.dateComponents(
                [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
            try store.save(reminder, commit: true)
            let identifier = reminder.calendarItemIdentifier
            pending[identifier] = reminder
            return identifier
        } catch let error as EKError where error.code == .eventStoreNotAuthorized {
            return nil
        }
    }

    func remove(_ identifier: String) throws {
        guard let reminder = pending[identifier] else { throw WriteError.undoUnavailable }
        try store.remove(reminder, commit: true)
        forget(identifier)
    }

    func forget(_ identifier: String) {
        pending.removeValue(forKey: identifier)
    }

    /// The status only: it never asks for access.
    var hasAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    private enum WriteError: LocalizedError {
        case missingDefaultList
        case undoUnavailable

        var errorDescription: String? {
            switch self {
            case .missingDefaultList: "Choose a default list in Reminders and try again."
            case .undoUnavailable: "This reminder can no longer be undone in Ztickies."
            }
        }
    }
}
