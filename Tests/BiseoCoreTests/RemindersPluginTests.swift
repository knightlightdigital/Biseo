import BiseoCore
import Foundation
import Testing

private final class InMemoryRemindersBackend: RemindersBackend, @unchecked Sendable {
    private let lock = NSLock()
    var authState: RemindersAuthorizationState
    var lists: [RemindersList]
    var reminders: [ReminderRecord]
    private var nextID: Int = 1

    init(
        authState: RemindersAuthorizationState = .fullAccess,
        lists: [RemindersList] = [RemindersList(id: "list-default", title: "Reminders", isDefault: true)],
        reminders: [ReminderRecord] = []
    ) {
        self.authState = authState
        self.lists = lists
        self.reminders = reminders
    }

    func authorizationStatus() -> RemindersAuthorizationState {
        lock.withLock { authState }
    }

    func requestAccess() async throws -> Bool {
        try lock.withLock {
            if authState == .denied || authState == .restricted {
                throw RemindersPluginError.accessDenied
            }
            authState = .fullAccess
            return true
        }
    }

    func fetchLists() async throws -> [RemindersList] {
        lock.withLock { lists }
    }

    func fetchReminders(inListIDs: [String]?, includeCompleted: Bool) async throws -> [ReminderRecord] {
        lock.withLock {
            reminders.filter { rec in
                if let inListIDs, !inListIDs.isEmpty, !inListIDs.contains(rec.listID) {
                    return false
                }
                if !includeCompleted && rec.isCompleted {
                    return false
                }
                return true
            }
        }
    }

    func createReminder(
        title: String,
        notes: String?,
        dueDate: String?,
        isCompleted: Bool,
        listID: String?
    ) async throws -> ReminderRecord {
        lock.withLock {
            let targetList = lists.first(where: { $0.id == listID })
                ?? lists.first(where: { $0.isDefault })
                ?? lists.first
                ?? RemindersList(id: "list-default", title: "Reminders", isDefault: true)
            let id = "rem-\(nextID)"
            nextID += 1
            let record = ReminderRecord(
                id: id,
                listID: targetList.id,
                listTitle: targetList.title,
                title: title,
                notes: notes,
                isCompleted: isCompleted,
                dueDate: dueDate,
                lastModifiedDate: Date()
            )
            reminders.append(record)
            return record
        }
    }

    func updateReminder(
        id: String,
        title: String,
        notes: String?,
        dueDate: String?,
        isCompleted: Bool
    ) async throws -> ReminderRecord {
        try lock.withLock {
            guard let idx = reminders.firstIndex(where: { $0.id == id }) else {
                throw RemindersPluginError.reminderNotFound(id)
            }
            reminders[idx].title = title
            if let notes {
                reminders[idx].notes = notes
            }
            reminders[idx].dueDate = dueDate
            reminders[idx].isCompleted = isCompleted
            reminders[idx].lastModifiedDate = Date()
            return reminders[idx]
        }
    }

    func mutateReminder(id: String, _ transform: (inout ReminderRecord) -> Void) {
        lock.withLock {
            guard let idx = reminders.firstIndex(where: { $0.id == id }) else { return }
            transform(&reminders[idx])
        }
    }
}

private final class DummyAPIKeyStorage: APIKeyStorage, @unchecked Sendable {
    func saveAPIKey(_ key: String, for account: String) throws {}
    func loadAPIKey(for account: String) throws -> String? { nil }
    func deleteAPIKey(for account: String) throws {}
}

@Suite("Apple Reminders Plugin & Two-Way Sync Tests")
struct RemindersPluginTests {
    @Test("Two-way sync imports open reminders, exports open Biseo tasks, deduplicates matching titles, and propagates updates both ways")
    @MainActor
    func twoWaySyncEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-reminders-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = VaultStore(vaultURL: tempDir, seedSampleContentIfEmpty: false)
        _ = store.createNote(
            title: "Project Alpha",
            initialBody: """
            # Project Alpha

            - [ ] Ship v1 release @2026-12-31 #launch
            - [ ] Shared task #team
            - [x] Old completed task #done
            """
        )

        let backend = InMemoryRemindersBackend(
            reminders: [
                ReminderRecord(
                    id: "apple-1",
                    listID: "list-default",
                    listTitle: "Reminders",
                    title: "Buy coffee beans",
                    isCompleted: false,
                    dueDate: "2026-12-20"
                ),
                ReminderRecord(
                    id: "apple-2",
                    listID: "list-default",
                    listTitle: "Reminders",
                    title: "shared task",
                    isCompleted: false,
                    dueDate: nil
                ),
                ReminderRecord(
                    id: "apple-old",
                    listID: "list-default",
                    listTitle: "Reminders",
                    title: "Archived chore",
                    isCompleted: true,
                    dueDate: nil
                )
            ]
        )

        let engine = RemindersSyncEngine(backend: backend)
        let config = RemindersConfiguration(
            syncDirection: .twoWay,
            selectedListID: "list-default",
            targetNotePath: VaultPaths.defaultTasksNote,
            syncAllVaultNotes: true,
            includeCompletedOnImport: false,
            addRemindersTagOnImport: true
        )

        // Pass 1: Initial two-way sync
        let firstReport = try await engine.sync(vaultStore: store, configuration: config)
        #expect(firstReport.importedToBiseo == 1)        // "Buy coffee beans"
        #expect(firstReport.exportedToReminders == 1)    // "Ship v1 release" (old completed skipped)
        #expect(firstReport.linkedExisting == 1)         // "Shared task" matched case-insensitively

        // Verify imported reminder appears in Tasks.md with due date and #reminders tag
        let tasksNote = try #require(store.note(at: VaultPaths.defaultTasksNote))
        #expect(tasksNote.rawContent.contains("- [ ] Buy coffee beans @2026-12-20 #reminders"))
        #expect(!tasksNote.rawContent.contains("Archived chore"))

        // Verify exported Biseo task exists in Reminders backend with clean title and due date
        let exportedReminder = try #require(backend.reminders.first { $0.title == "Ship v1 release" })
        #expect(exportedReminder.dueDate == "2026-12-31")
        #expect(!exportedReminder.isCompleted)

        // Pass 2: Complete "Ship v1 release" in Biseo, and complete + reschedule "Buy coffee beans" in Reminders.app
        let shipTask = try #require(store.allTasks.first { $0.text.contains("Ship v1 release") })
        store.toggleTask(shipTask)

        backend.mutateReminder(id: "apple-1") { rec in
            rec.isCompleted = true
            rec.dueDate = "2026-12-22"
            rec.lastModifiedDate = Date()
        }

        let secondReport = try await engine.sync(vaultStore: store, configuration: config)
        #expect(secondReport.updatedInReminders == 1)
        #expect(secondReport.updatedInBiseo == 1)
        #expect(secondReport.importedToBiseo == 0)
        #expect(secondReport.exportedToReminders == 0)

        // Verify Biseo completion propagated to Reminders.app
        let updatedShip = try #require(backend.reminders.first { $0.id == exportedReminder.id })
        #expect(updatedShip.isCompleted == true)

        // Verify Reminders completion + due date propagated to Tasks.md while keeping #reminders tag
        let refreshedTasksNote = try #require(store.note(at: VaultPaths.defaultTasksNote))
        #expect(refreshedTasksNote.rawContent.contains("- [x] Buy coffee beans @2026-12-22 #reminders"))

        // Pass 3: Idempotent sync produces zero changes
        let thirdReport = try await engine.sync(vaultStore: store, configuration: config)
        #expect(thirdReport.totalChanges == 0)
    }

    @Test("One-way sync directions only push or pull in the configured direction")
    @MainActor
    func oneWaySyncDirections() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-reminders-oneway-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = VaultStore(vaultURL: tempDir, seedSampleContentIfEmpty: false)
        store.createTask(text: "Local only task", inNoteRelativePath: VaultPaths.defaultTasksNote)

        let backend = InMemoryRemindersBackend(
            reminders: [
                ReminderRecord(
                    id: "apple-only",
                    listID: "list-default",
                    listTitle: "Reminders",
                    title: "Apple only reminder",
                    isCompleted: false
                )
            ]
        )

        let engine = RemindersSyncEngine(backend: backend)

        // Import-only: pulls Apple reminder into Biseo, does NOT export Local only task
        let importConfig = RemindersConfiguration(syncDirection: .importFromReminders)
        let importReport = try await engine.sync(vaultStore: store, configuration: importConfig)
        #expect(importReport.importedToBiseo == 1)
        #expect(importReport.exportedToReminders == 0)
        #expect(backend.reminders.count == 1)

        // Export-only: pushes Local only task to Reminders
        let exportConfig = RemindersConfiguration(syncDirection: .exportToReminders)
        let exportReport = try await engine.sync(vaultStore: store, configuration: exportConfig)
        #expect(exportReport.importedToBiseo == 0)
        #expect(exportReport.exportedToReminders == 1)
        #expect(backend.reminders.contains { $0.title == "Local only task" })
    }

    @Test("RemindersBiseoPlugin registers slash and palette commands and executes /remind and /reminders")
    func remindersPluginCommandsEndToEnd() async throws {
        let backend = InMemoryRemindersBackend(
            reminders: [
                ReminderRecord(
                    id: "r1",
                    listID: "list-default",
                    listTitle: "Reminders",
                    title: "Call dentist",
                    isCompleted: false,
                    dueDate: "2026-12-28"
                )
            ]
        )

        let plugin = RemindersBiseoPlugin(
            backend: backend,
            configurationProvider: { RemindersConfiguration(selectedListID: "list-default") }
        )

        let manager = BiseoPluginManager.makeDefault(includeAI: false)
        #expect(!manager.isRegistered(pluginID: RemindersBiseoPlugin.pluginID))

        manager.register(plugin)
        #expect(manager.isRegistered(pluginID: RemindersBiseoPlugin.pluginID))
        #expect(manager.slashCommands(forPluginID: RemindersBiseoPlugin.pluginID).count == 2)
        #expect(manager.paletteCommands(forPluginID: RemindersBiseoPlugin.pluginID).count == 3)

        let aiClient = AIAgentClient(keyStorage: DummyAPIKeyStorage())
        let remindCmd = try #require(manager.slashCommands.command(forTrigger: "remind"))
        let remindCtx = SlashCommandContext(
            noteTitle: "Daily",
            noteBody: "",
            noteRelativePath: "Daily.md",
            arguments: "Renew passport @2027-01-15 #travel",
            aiConfiguration: AIAgentConfiguration(),
            aiClient: aiClient,
            saveAttachment: { _, _, _ in "attachments/unused.png" }
        )

        let remindResult = try await remindCmd.handler(remindCtx)
        #expect(remindResult == .insertMarkdown("- [ ] Renew passport @2027-01-15 #travel #reminders"))
        #expect(backend.reminders.contains { $0.title == "Renew passport" && $0.dueDate == "2027-01-15" })

        let listCmd = try #require(manager.slashCommands.command(forTrigger: "reminders"))
        let listResult = try await listCmd.handler(remindCtx)
        if case .insertMarkdown(let md) = listResult {
            #expect(md.contains("### Apple Reminders"))
            #expect(md.contains("- [ ] Call dentist @2026-12-28 #reminders"))
            #expect(md.contains("- [ ] Renew passport @2027-01-15 #reminders"))
        } else {
            Issue.record("Expected insertMarkdown from /reminders")
        }

        manager.unregister(pluginID: RemindersBiseoPlugin.pluginID)
        #expect(manager.slashCommands.command(forTrigger: "remind") == nil)
        #expect(manager.paletteCommands(forPluginID: RemindersBiseoPlugin.pluginID).isEmpty)
    }

    @Test("RemindersSettingsStore persists configuration and EventKit date helpers round-trip YYYY-MM-DD")
    func settingsPersistenceAndDateRoundTrip() throws {
        let suiteName = "biseo.test.reminders.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = RemindersConfiguration(
            syncDirection: .importFromReminders,
            selectedListID: "work-list",
            syncAllLists: true,
            targetNotePath: "Inbox/Reminders.md",
            syncAllVaultNotes: false,
            includeCompletedOnImport: true,
            addRemindersTagOnImport: false,
            autoSyncEnabled: true,
            autoSyncIntervalMinutes: 15
        )
        RemindersSettingsStore.saveConfiguration(config, to: defaults)
        let loaded = RemindersSettingsStore.loadConfiguration(from: defaults)
        #expect(loaded == config)

        let comps = EventKitRemindersBackend.dateComponents(from: "2026-12-31")
        #expect(EventKitRemindersBackend.formatDueDate(from: comps) == "2026-12-31")
        #expect(EventKitRemindersBackend.dateComponents(from: "invalid") == nil)
    }
}
