import Foundation

/// Sync direction supported by the Apple Reminders plugin.
public enum RemindersSyncDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case twoWay
    case importFromReminders
    case exportToReminders

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .twoWay: return "Two-Way Sync"
        case .importFromReminders: return "Reminders → Biseo"
        case .exportToReminders: return "Biseo → Reminders"
        }
    }

    public var detailDescription: String {
        switch self {
        case .twoWay:
            return "Keep tasks synchronized in both Biseo and macOS Reminders."
        case .importFromReminders:
            return "Pull new and updated reminders from Reminders.app into Biseo."
        case .exportToReminders:
            return "Push Biseo tasks and completion updates to Reminders.app."
        }
    }
}

/// Authorization status for accessing macOS Reminders.app via EventKit.
public enum RemindersAuthorizationState: String, Equatable, Sendable {
    case notDetermined
    case fullAccess
    case writeOnly
    case denied
    case restricted

    public var isAuthorized: Bool {
        self == .fullAccess
    }

    public var displayName: String {
        switch self {
        case .notDetermined: return "Not Connected"
        case .fullAccess: return "Connected"
        case .writeOnly: return "Write-Only Access"
        case .denied: return "Access Denied"
        case .restricted: return "Restricted"
        }
    }
}

/// A list (calendar) in macOS Reminders.app.
public struct RemindersList: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let isDefault: Bool

    public init(id: String, title: String, isDefault: Bool = false) {
        self.id = id
        self.title = title
        self.isDefault = isDefault
    }
}

/// A normalized representation of a reminder from Reminders.app.
public struct ReminderRecord: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let listID: String
    public let listTitle: String
    public var title: String
    public var notes: String?
    public var isCompleted: Bool
    /// Optional due date formatted as `YYYY-MM-DD`.
    public var dueDate: String?
    public var lastModifiedDate: Date?

    public init(
        id: String,
        listID: String,
        listTitle: String,
        title: String,
        notes: String? = nil,
        isCompleted: Bool = false,
        dueDate: String? = nil,
        lastModifiedDate: Date? = nil
    ) {
        self.id = id
        self.listID = listID
        self.listTitle = listTitle
        self.title = title
        self.notes = notes
        self.isCompleted = isCompleted
        self.dueDate = dueDate
        self.lastModifiedDate = lastModifiedDate
    }
}

/// Non-secret user preferences for the Apple Reminders plugin.
public struct RemindersConfiguration: Codable, Equatable, Sendable {
    public var syncDirection: RemindersSyncDirection
    /// Specific Reminders list identifier to sync with. `nil` uses the default Reminders list.
    public var selectedListID: String?
    /// When `true` and `selectedListID == nil`, pulls reminders from all lists (pushing new Biseo tasks to the default list).
    public var syncAllLists: Bool
    /// Relative path inside the vault where newly imported reminders are appended (default `Tasks.md`).
    public var targetNotePath: String
    /// When `true`, tasks from all Markdown notes in the vault are synced; when `false`, only `targetNotePath`.
    public var syncAllVaultNotes: Bool
    /// When `true`, already-completed unlinked reminders are also imported on sync.
    public var includeCompletedOnImport: Bool
    /// When `true`, newly imported reminders receive a `#reminders` inline tag.
    public var addRemindersTagOnImport: Bool
    /// Optional periodic background auto-sync while Biseo is open.
    public var autoSyncEnabled: Bool
    public var autoSyncIntervalMinutes: Int

    public init(
        syncDirection: RemindersSyncDirection = .twoWay,
        selectedListID: String? = nil,
        syncAllLists: Bool = false,
        targetNotePath: String = VaultPaths.defaultTasksNote,
        syncAllVaultNotes: Bool = true,
        includeCompletedOnImport: Bool = false,
        addRemindersTagOnImport: Bool = true,
        autoSyncEnabled: Bool = false,
        autoSyncIntervalMinutes: Int = 5
    ) {
        self.syncDirection = syncDirection
        self.selectedListID = selectedListID
        self.syncAllLists = syncAllLists
        self.targetNotePath = targetNotePath
        self.syncAllVaultNotes = syncAllVaultNotes
        self.includeCompletedOnImport = includeCompletedOnImport
        self.addRemindersTagOnImport = addRemindersTagOnImport
        self.autoSyncEnabled = autoSyncEnabled
        self.autoSyncIntervalMinutes = min(max(autoSyncIntervalMinutes, 1), 60)
    }

    public var resolvedTargetNotePath: String {
        let trimmed = targetNotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? VaultPaths.defaultTasksNote : trimmed
    }

    public var clampedAutoSyncIntervalMinutes: Int {
        min(max(autoSyncIntervalMinutes, 1), 60)
    }
}

/// Persisted link between a Biseo Markdown task and an Apple Reminders item.
public struct ReminderSyncLink: Codable, Equatable, Hashable, Sendable {
    public var reminderID: String
    public var listID: String
    public var noteRelativePath: String
    /// Lowercased, stripped task title used for resilient matching even if line numbers shift.
    public var normalizedTitle: String
    public var lastSyncedTitle: String
    public var lastSyncedCompleted: Bool
    public var lastSyncedDueDate: String?
    public var lastSyncedAt: Date

    public init(
        reminderID: String,
        listID: String,
        noteRelativePath: String,
        normalizedTitle: String,
        lastSyncedTitle: String,
        lastSyncedCompleted: Bool,
        lastSyncedDueDate: String?,
        lastSyncedAt: Date = Date()
    ) {
        self.reminderID = reminderID
        self.listID = listID
        self.noteRelativePath = noteRelativePath
        self.normalizedTitle = normalizedTitle
        self.lastSyncedTitle = lastSyncedTitle
        self.lastSyncedCompleted = lastSyncedCompleted
        self.lastSyncedDueDate = lastSyncedDueDate
        self.lastSyncedAt = lastSyncedAt
    }
}

/// Vault-scoped sync state persisted at `.biseo/reminders-sync.json`.
public struct RemindersSyncState: Codable, Equatable, Sendable {
    public static let relativePath = "\(VaultPaths.metadataDirectory)/reminders-sync.json"

    public var schemaVersion: Int
    public var lastSyncDate: Date?
    public var links: [ReminderSyncLink]

    public init(
        schemaVersion: Int = 1,
        lastSyncDate: Date? = nil,
        links: [ReminderSyncLink] = []
    ) {
        self.schemaVersion = schemaVersion
        self.lastSyncDate = lastSyncDate
        self.links = links
    }
}

/// Summary returned after executing a sync pass between Biseo and Reminders.app.
public struct RemindersSyncReport: Equatable, Sendable {
    public let importedToBiseo: Int
    public let exportedToReminders: Int
    public let updatedInBiseo: Int
    public let updatedInReminders: Int
    public let linkedExisting: Int
    public let syncedAt: Date

    public init(
        importedToBiseo: Int = 0,
        exportedToReminders: Int = 0,
        updatedInBiseo: Int = 0,
        updatedInReminders: Int = 0,
        linkedExisting: Int = 0,
        syncedAt: Date = Date()
    ) {
        self.importedToBiseo = importedToBiseo
        self.exportedToReminders = exportedToReminders
        self.updatedInBiseo = updatedInBiseo
        self.updatedInReminders = updatedInReminders
        self.linkedExisting = linkedExisting
        self.syncedAt = syncedAt
    }

    public var totalChanges: Int {
        importedToBiseo + exportedToReminders + updatedInBiseo + updatedInReminders + linkedExisting
    }

    public var summaryText: String {
        if totalChanges == 0 {
            return "Everything is up to date."
        }
        var parts: [String] = []
        if importedToBiseo > 0 { parts.append("\(importedToBiseo) imported") }
        if exportedToReminders > 0 { parts.append("\(exportedToReminders) exported") }
        if updatedInBiseo > 0 { parts.append("\(updatedInBiseo) updated in Biseo") }
        if updatedInReminders > 0 { parts.append("\(updatedInReminders) updated in Reminders") }
        if linkedExisting > 0 { parts.append("\(linkedExisting) linked") }
        return "Reminders synced: " + parts.joined(separator: ", ") + "."
    }
}

public enum RemindersPluginError: LocalizedError, Sendable {
    case accessDenied
    case accessNotGranted
    case listNotFound(String)
    case reminderNotFound(String)
    case emptyTitle
    case eventKitFailure(String)

    public var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "Reminders access was denied. Enable Biseo in System Settings → Privacy & Security → Reminders."
        case .accessNotGranted:
            return "Reminders permission is required. Open Settings (⌘,) → Plugins → Apple Reminders to grant access."
        case .listNotFound(let id):
            return "Selected Reminders list (\(id)) could not be found."
        case .reminderNotFound(let id):
            return "Reminder (\(id)) could not be found in Reminders.app."
        case .emptyTitle:
            return "Please enter a reminder title."
        case .eventKitFailure(let detail):
            return "Apple Reminders error: \(detail)"
        }
    }
}

/// Abstract backend for Reminders.app so unit tests can run deterministically without touching EventKit.
public protocol RemindersBackend: Sendable {
    func authorizationStatus() -> RemindersAuthorizationState
    func requestAccess() async throws -> Bool
    func fetchLists() async throws -> [RemindersList]
    func fetchReminders(inListIDs: [String]?, includeCompleted: Bool) async throws -> [ReminderRecord]
    func createReminder(
        title: String,
        notes: String?,
        dueDate: String?,
        isCompleted: Bool,
        listID: String?
    ) async throws -> ReminderRecord
    func updateReminder(
        id: String,
        title: String,
        notes: String?,
        dueDate: String?,
        isCompleted: Bool
    ) async throws -> ReminderRecord
}

/// Persists `RemindersConfiguration` in `UserDefaults`.
public enum RemindersSettingsStore {
    private static let configKey = "biseo.plugin.reminders.configuration"

    public static func loadConfiguration(from userDefaults: UserDefaults = .standard) -> RemindersConfiguration {
        guard let data = userDefaults.data(forKey: configKey),
              let decoded = try? JSONDecoder().decode(RemindersConfiguration.self, from: data) else {
            return RemindersConfiguration()
        }
        return decoded
    }

    public static func saveConfiguration(_ config: RemindersConfiguration, to userDefaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(config) {
            userDefaults.set(data, forKey: configKey)
        }
    }
}
