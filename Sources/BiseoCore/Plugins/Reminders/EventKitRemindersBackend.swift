import EventKit
import Foundation

/// Live macOS EventKit implementation of `RemindersBackend` that communicates directly with Reminders.app.
public final class EventKitRemindersBackend: RemindersBackend, @unchecked Sendable {
    private let eventStore: EKEventStore
    private let lock = NSLock()

    public init(eventStore: EKEventStore = EKEventStore()) {
        self.eventStore = eventStore
    }

    public func authorizationStatus() -> RemindersAuthorizationState {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .notDetermined:
            return .notDetermined
        case .fullAccess:
            return .fullAccess
        case .writeOnly:
            return .writeOnly
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }

    public func requestAccess() async throws -> Bool {
        let current = authorizationStatus()
        if current == .fullAccess {
            return true
        }
        if current == .denied || current == .restricted {
            throw RemindersPluginError.accessDenied
        }
        do {
            let granted = try await eventStore.requestFullAccessToReminders()
            if granted {
                lock.withLock {
                    eventStore.reset()
                }
            }
            return granted
        } catch {
            throw RemindersPluginError.eventKitFailure(error.localizedDescription)
        }
    }

    public func fetchLists() async throws -> [RemindersList] {
        try ensureAuthorized()
        return lock.withLock {
            let defaultID = eventStore.defaultCalendarForNewReminders()?.calendarIdentifier
            let calendars = eventStore.calendars(for: .reminder)
            return calendars
                .map { cal in
                    RemindersList(
                        id: cal.calendarIdentifier,
                        title: cal.title,
                        isDefault: cal.calendarIdentifier == defaultID
                    )
                }
                .sorted { lhs, rhs in
                    if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
        }
    }

    public func fetchReminders(inListIDs: [String]?, includeCompleted: Bool) async throws -> [ReminderRecord] {
        try ensureAuthorized()

        let predicate: NSPredicate = lock.withLock {
            let calendars: [EKCalendar]?
            if let inListIDs, !inListIDs.isEmpty {
                let idSet = Set(inListIDs)
                calendars = eventStore.calendars(for: .reminder).filter { idSet.contains($0.calendarIdentifier) }
            } else {
                calendars = nil
            }
            if includeCompleted {
                return eventStore.predicateForReminders(in: calendars)
            } else {
                return eventStore.predicateForIncompleteReminders(
                    withDueDateStarting: nil,
                    ending: nil,
                    calendars: calendars
                )
            }
        }

        let mapped: [ReminderRecord] = await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { items in
                let records = (items ?? []).map(Self.mapReminder)
                continuation.resume(returning: records)
            }
        }

        return mapped
    }

    public func createReminder(
        title: String,
        notes: String?,
        dueDate: String?,
        isCompleted: Bool,
        listID: String?
    ) async throws -> ReminderRecord {
        try ensureAuthorized()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw RemindersPluginError.emptyTitle
        }

        return try lock.withLock {
            let reminder = EKReminder(eventStore: eventStore)
            reminder.title = trimmedTitle
            reminder.notes = notes
            reminder.isCompleted = isCompleted
            if isCompleted {
                reminder.completionDate = Date()
            }
            reminder.dueDateComponents = Self.dateComponents(from: dueDate)

            if let listID {
                guard let calendar = eventStore.calendars(for: .reminder).first(where: { $0.calendarIdentifier == listID }) else {
                    throw RemindersPluginError.listNotFound(listID)
                }
                reminder.calendar = calendar
            } else if let defaultCalendar = eventStore.defaultCalendarForNewReminders() {
                reminder.calendar = defaultCalendar
            } else if let firstCalendar = eventStore.calendars(for: .reminder).first {
                reminder.calendar = firstCalendar
            }

            do {
                try eventStore.save(reminder, commit: true)
                return Self.mapReminder(reminder)
            } catch {
                throw RemindersPluginError.eventKitFailure(error.localizedDescription)
            }
        }
    }

    public func updateReminder(
        id: String,
        title: String,
        notes: String?,
        dueDate: String?,
        isCompleted: Bool
    ) async throws -> ReminderRecord {
        try ensureAuthorized()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw RemindersPluginError.emptyTitle
        }

        return try lock.withLock {
            guard let reminder = eventStore.calendarItem(withIdentifier: id) as? EKReminder else {
                throw RemindersPluginError.reminderNotFound(id)
            }

            reminder.title = trimmedTitle
            if let notes {
                reminder.notes = notes
            }
            reminder.isCompleted = isCompleted
            reminder.completionDate = isCompleted ? (reminder.completionDate ?? Date()) : nil
            reminder.dueDateComponents = Self.dateComponents(from: dueDate)

            do {
                try eventStore.save(reminder, commit: true)
                return Self.mapReminder(reminder)
            } catch {
                throw RemindersPluginError.eventKitFailure(error.localizedDescription)
            }
        }
    }

    // MARK: - Helpers

    private func ensureAuthorized() throws {
        let state = authorizationStatus()
        switch state {
        case .fullAccess:
            return
        case .denied, .restricted:
            throw RemindersPluginError.accessDenied
        case .notDetermined, .writeOnly:
            throw RemindersPluginError.accessNotGranted
        }
    }

    private static func mapReminder(_ reminder: EKReminder) -> ReminderRecord {
        ReminderRecord(
            id: reminder.calendarItemIdentifier,
            listID: reminder.calendar?.calendarIdentifier ?? "",
            listTitle: reminder.calendar?.title ?? "Reminders",
            title: reminder.title ?? "",
            notes: reminder.notes,
            isCompleted: reminder.isCompleted,
            dueDate: formatDueDate(from: reminder.dueDateComponents),
            lastModifiedDate: reminder.lastModifiedDate
        )
    }

    public static func formatDueDate(from components: DateComponents?) -> String? {
        guard let components,
              let year = components.year,
              let month = components.month,
              let day = components.day else {
            return nil
        }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func dateComponents(from dueDateString: String?) -> DateComponents? {
        guard let raw = dueDateString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        let parts = raw.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var components = DateComponents()
        components.calendar = Calendar.current
        components.year = year
        components.month = month
        components.day = day
        return components
    }
}
