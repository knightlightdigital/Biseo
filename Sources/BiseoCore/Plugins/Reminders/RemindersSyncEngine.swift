import Foundation

/// Two-way synchronization engine between Biseo Markdown tasks and macOS Reminders.app.
///
/// Tracks task-to-reminder links in `.biseo/reminders-sync.json` so Markdown notes stay clean
/// and readable while supporting bidirectional creation, completion toggling, title edits, and due dates.
public final class RemindersSyncEngine: Sendable {
    public let backend: any RemindersBackend

    private static let dueDateTokenRegex = try! NSRegularExpression(pattern: #"(?:^|\s)(?:@|due:)(\d{4}-\d{2}-\d{2})\b"#)
    private static let inlineTagTokenRegex = try! NSRegularExpression(pattern: #"(?:^|\s)#[A-Za-z][A-Za-z0-9_/-]*"#)
    private static let taskPrefixRegex = try! NSRegularExpression(pattern: #"^(\s*[-*+]\s+\[)([ xX])(\]\s+)(.*)$"#)

    public init(backend: any RemindersBackend = EventKitRemindersBackend()) {
        self.backend = backend
    }

    // MARK: - Sync Entrypoint

    /// Executes a sync pass between the given `VaultStore` and `backend` using `configuration`.
    @MainActor
    public func sync(
        vaultStore: VaultStore,
        configuration: RemindersConfiguration
    ) async throws -> RemindersSyncReport {
        // Ensure permission (requests access if not yet determined)
        let status = backend.authorizationStatus()
        if !status.isAuthorized {
            let granted = try await backend.requestAccess()
            guard granted else {
                throw RemindersPluginError.accessNotGranted
            }
        }

        // Refresh vault before reading so we have the latest disk state
        vaultStore.refreshAll()

        let fileSystem = vaultStore.fileSystem
        var state = loadSyncState(from: fileSystem)

        // Resolve target list(s)
        let lists = try await backend.fetchLists()
        let defaultListID = lists.first(where: { $0.isDefault })?.id ?? lists.first?.id
        let pushListID = configuration.selectedListID ?? defaultListID
        let queryListIDs: [String]?
        if let selected = configuration.selectedListID, !selected.isEmpty {
            queryListIDs = [selected]
        } else if configuration.syncAllLists {
            queryListIDs = nil
        } else if let defaultListID {
            queryListIDs = [defaultListID]
        } else {
            queryListIDs = nil
        }

        // Fetch all reminders (including completed) so completion updates on linked reminders propagate back to Biseo.
        let reminders = try await backend.fetchReminders(inListIDs: queryListIDs, includeCompleted: true)
        var remindersByID: [String: ReminderRecord] = Dictionary(uniqueKeysWithValues: reminders.map { ($0.id, $0) })

        // Gather Biseo tasks in scope
        let targetNotePath = configuration.resolvedTargetNotePath
        let notesInScope: [NoteDocument] = configuration.syncAllVaultNotes
            ? vaultStore.notes
            : vaultStore.notes.filter { $0.relativePath == targetNotePath }
        let noteModifiedByPath: [String: Date] = Dictionary(uniqueKeysWithValues: notesInScope.map { ($0.relativePath, $0.modifiedAt) })
        let biseoTasks: [TaskItem] = notesInScope.flatMap(\.tasks)

        // Track in-place edits by note path -> [lineIndex: updatedLine]
        var lineEditsByNote: [String: [Int: String]] = [:]
        var linesToAppendToTarget: [String] = []

        var matchedTaskIDs = Set<String>()
        var matchedReminderIDs = Set<String>()
        var updatedLinks: [ReminderSyncLink] = []

        var importedCount = 0
        var exportedCount = 0
        var updatedInBiseoCount = 0
        var updatedInRemindersCount = 0
        var linkedExistingCount = 0
        let now = Date()

        // Step 1: Reconcile existing links
        for var link in state.links {
            let matchingReminder = remindersByID[link.reminderID]
            let matchingTask = findMatchingTask(for: link, in: biseoTasks, excluding: matchedTaskIDs)

            switch (matchingTask, matchingReminder) {
            case let (task?, reminder?):
                matchedTaskIDs.insert(task.id)
                matchedReminderIDs.insert(reminder.id)

                let biseoTitle = Self.cleanTitle(from: task.text)
                let biseoDue = task.dueDate
                let biseoCompleted = task.isCompleted

                let remTitle = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let remDue = reminder.dueDate
                let remCompleted = reminder.isCompleted

                let biseoChanged =
                    biseoCompleted != link.lastSyncedCompleted ||
                    biseoDue != link.lastSyncedDueDate ||
                    Self.normalizeTitle(biseoTitle) != Self.normalizeTitle(link.lastSyncedTitle)

                let reminderChanged =
                    remCompleted != link.lastSyncedCompleted ||
                    remDue != link.lastSyncedDueDate ||
                    Self.normalizeTitle(remTitle) != Self.normalizeTitle(link.lastSyncedTitle)

                var finalTitle = biseoTitle
                var finalCompleted = biseoCompleted
                var finalDue = biseoDue

                if biseoChanged && !reminderChanged {
                    if configuration.syncDirection != .importFromReminders {
                        let updated = try await backend.updateReminder(
                            id: reminder.id,
                            title: biseoTitle,
                            notes: reminder.notes ?? "Synced from Biseo: \(task.noteRelativePath)",
                            dueDate: biseoDue,
                            isCompleted: biseoCompleted
                        )
                        remindersByID[reminder.id] = updated
                        updatedInRemindersCount += 1
                    }
                } else if reminderChanged && !biseoChanged {
                    if configuration.syncDirection != .exportToReminders {
                        finalTitle = remTitle.isEmpty ? biseoTitle : remTitle
                        finalCompleted = remCompleted
                        finalDue = remDue
                        queueLineUpdate(
                            for: task,
                            title: finalTitle,
                            isCompleted: finalCompleted,
                            dueDate: finalDue,
                            fileSystem: fileSystem,
                            edits: &lineEditsByNote
                        )
                        updatedInBiseoCount += 1
                    }
                } else if biseoChanged && reminderChanged {
                    // Both sides changed: resolve according to direction or most recent modification timestamp.
                    let noteMod = noteModifiedByPath[task.noteRelativePath] ?? .distantPast
                    let remMod = reminder.lastModifiedDate ?? .distantPast
                    let preferReminder: Bool
                    switch configuration.syncDirection {
                    case .importFromReminders:
                        preferReminder = true
                    case .exportToReminders:
                        preferReminder = false
                    case .twoWay:
                        if remMod != noteMod {
                            preferReminder = remMod > noteMod
                        } else {
                            preferReminder = remCompleted && !biseoCompleted
                        }
                    }

                    if preferReminder {
                        finalTitle = remTitle.isEmpty ? biseoTitle : remTitle
                        finalCompleted = remCompleted
                        finalDue = remDue
                        queueLineUpdate(
                            for: task,
                            title: finalTitle,
                            isCompleted: finalCompleted,
                            dueDate: finalDue,
                            fileSystem: fileSystem,
                            edits: &lineEditsByNote
                        )
                        updatedInBiseoCount += 1
                    } else {
                        let updated = try await backend.updateReminder(
                            id: reminder.id,
                            title: biseoTitle,
                            notes: reminder.notes ?? "Synced from Biseo: \(task.noteRelativePath)",
                            dueDate: biseoDue,
                            isCompleted: biseoCompleted
                        )
                        remindersByID[reminder.id] = updated
                        updatedInRemindersCount += 1
                    }
                }

                link.noteRelativePath = task.noteRelativePath
                link.listID = reminder.listID
                link.normalizedTitle = Self.normalizeTitle(finalTitle)
                link.lastSyncedTitle = finalTitle
                link.lastSyncedCompleted = finalCompleted
                link.lastSyncedDueDate = finalDue
                link.lastSyncedAt = now
                updatedLinks.append(link)

            case (nil, _?):
                // Task was removed from Biseo; drop stale link cleanly without deleting user's reminder.
                continue

            case (_?, nil):
                // Reminder was deleted or moved out of synced list; drop stale link.
                continue

            case (nil, nil):
                // Both sides gone; prune link.
                continue
            }
        }

        // Step 2: Match unlinked reminders with unlinked Biseo tasks by normalized title to avoid duplicates
        let unlinkedTasks = biseoTasks.filter { !matchedTaskIDs.contains($0.id) }
        var unlinkedTasksByNorm: [String: [TaskItem]] = [:]
        for task in unlinkedTasks {
            let norm = Self.normalizeTitle(Self.cleanTitle(from: task.text))
            guard !norm.isEmpty else { continue }
            unlinkedTasksByNorm[norm, default: []].append(task)
        }

        for reminder in reminders where !matchedReminderIDs.contains(reminder.id) {
            let remTitle = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = Self.normalizeTitle(remTitle)
            guard !norm.isEmpty else { continue }

            if var candidates = unlinkedTasksByNorm[norm], !candidates.isEmpty {
                let task = candidates.removeFirst()
                unlinkedTasksByNorm[norm] = candidates

                matchedTaskIDs.insert(task.id)
                matchedReminderIDs.insert(reminder.id)
                linkedExistingCount += 1

                var finalCompleted = task.isCompleted
                var finalDue = task.dueDate

                // Reconcile completion or due date differences when linking existing items
                if task.isCompleted != reminder.isCompleted || task.dueDate != reminder.dueDate {
                    if configuration.syncDirection == .exportToReminders {
                        _ = try await backend.updateReminder(
                            id: reminder.id,
                            title: Self.cleanTitle(from: task.text),
                            notes: reminder.notes ?? "Synced from Biseo: \(task.noteRelativePath)",
                            dueDate: task.dueDate,
                            isCompleted: task.isCompleted
                        )
                        updatedInRemindersCount += 1
                    } else {
                        // Prefer completed if either side is completed; fill missing due date
                        finalCompleted = task.isCompleted || reminder.isCompleted
                        finalDue = reminder.dueDate ?? task.dueDate
                        if finalCompleted != task.isCompleted || finalDue != task.dueDate {
                            queueLineUpdate(
                                for: task,
                                title: Self.cleanTitle(from: task.text),
                                isCompleted: finalCompleted,
                                dueDate: finalDue,
                                fileSystem: fileSystem,
                                edits: &lineEditsByNote
                            )
                            updatedInBiseoCount += 1
                        }
                        if finalCompleted != reminder.isCompleted || finalDue != reminder.dueDate,
                           configuration.syncDirection == .twoWay {
                            _ = try await backend.updateReminder(
                                id: reminder.id,
                                title: remTitle,
                                notes: reminder.notes,
                                dueDate: finalDue,
                                isCompleted: finalCompleted
                            )
                            updatedInRemindersCount += 1
                        }
                    }
                }

                updatedLinks.append(ReminderSyncLink(
                    reminderID: reminder.id,
                    listID: reminder.listID,
                    noteRelativePath: task.noteRelativePath,
                    normalizedTitle: norm,
                    lastSyncedTitle: remTitle,
                    lastSyncedCompleted: finalCompleted,
                    lastSyncedDueDate: finalDue,
                    lastSyncedAt: now
                ))
            }
        }

        // Step 3: Import remaining unlinked reminders into Biseo
        if configuration.syncDirection == .twoWay || configuration.syncDirection == .importFromReminders {
            for reminder in reminders where !matchedReminderIDs.contains(reminder.id) {
                if reminder.isCompleted && !configuration.includeCompletedOnImport {
                    continue
                }
                let remTitle = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let norm = Self.normalizeTitle(remTitle)
                guard !norm.isEmpty else { continue }

                let line = Self.formatMarkdownTaskLine(
                    title: remTitle,
                    isCompleted: reminder.isCompleted,
                    dueDate: reminder.dueDate,
                    tags: configuration.addRemindersTagOnImport ? ["reminders"] : []
                )
                linesToAppendToTarget.append(line)
                matchedReminderIDs.insert(reminder.id)
                importedCount += 1

                updatedLinks.append(ReminderSyncLink(
                    reminderID: reminder.id,
                    listID: reminder.listID,
                    noteRelativePath: targetNotePath,
                    normalizedTitle: norm,
                    lastSyncedTitle: remTitle,
                    lastSyncedCompleted: reminder.isCompleted,
                    lastSyncedDueDate: reminder.dueDate,
                    lastSyncedAt: now
                ))
            }
        }

        // Step 4: Export remaining unlinked open Biseo tasks to Reminders.app
        if configuration.syncDirection == .twoWay || configuration.syncDirection == .exportToReminders {
            for task in biseoTasks where !matchedTaskIDs.contains(task.id) {
                // Only export open tasks on initial discovery so historical completed checklists aren't spammed to Reminders.
                guard !task.isCompleted else { continue }

                let clean = Self.cleanTitle(from: task.text)
                let norm = Self.normalizeTitle(clean)
                guard !norm.isEmpty else { continue }

                let created = try await backend.createReminder(
                    title: clean,
                    notes: "Synced from Biseo: \(task.noteRelativePath)",
                    dueDate: task.dueDate,
                    isCompleted: false,
                    listID: pushListID
                )
                matchedTaskIDs.insert(task.id)
                exportedCount += 1

                updatedLinks.append(ReminderSyncLink(
                    reminderID: created.id,
                    listID: created.listID,
                    noteRelativePath: task.noteRelativePath,
                    normalizedTitle: norm,
                    lastSyncedTitle: clean,
                    lastSyncedCompleted: false,
                    lastSyncedDueDate: task.dueDate,
                    lastSyncedAt: now
                ))
            }
        }

        // Step 5: Apply in-place edits to Biseo Markdown files
        for (notePath, editsByLine) in lineEditsByNote where !editsByLine.isEmpty {
            guard let raw = try? fileSystem.readString(relativePath: notePath) else { continue }
            let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
            var lines = normalized.components(separatedBy: "\n")
            for (lineIndex, replacement) in editsByLine where lines.indices.contains(lineIndex) {
                lines[lineIndex] = replacement
            }
            try fileSystem.writeString(lines.joined(separator: "\n"), relativePath: notePath)
        }

        // Step 6: Append newly imported reminders to target note
        if !linesToAppendToTarget.isEmpty {
            if !fileSystem.fileExists(relativePath: targetNotePath) {
                let heading = ((targetNotePath as NSString).lastPathComponent as NSString).deletingPathExtension
                try fileSystem.writeString("# \(heading.isEmpty ? "Tasks" : heading)\n\n", relativePath: targetNotePath)
            }
            let existing = (try? fileSystem.readString(relativePath: targetNotePath)) ?? "# Tasks\n\n"
            let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
            let updated = existing + separator + linesToAppendToTarget.joined(separator: "\n") + "\n"
            try fileSystem.writeString(updated, relativePath: targetNotePath)
        }

        // Step 7: Persist sync state & refresh VaultStore
        state.lastSyncDate = now
        state.links = updatedLinks
        saveSyncState(state, to: fileSystem)
        vaultStore.refreshAll()

        return RemindersSyncReport(
            importedToBiseo: importedCount,
            exportedToReminders: exportedCount,
            updatedInBiseo: updatedInBiseoCount,
            updatedInReminders: updatedInRemindersCount,
            linkedExisting: linkedExistingCount,
            syncedAt: now
        )
    }

    // MARK: - Sync State Persistence

    public func loadSyncState(from fileSystem: VaultFileSystem) -> RemindersSyncState {
        guard fileSystem.fileExists(relativePath: RemindersSyncState.relativePath),
              let data = try? fileSystem.readData(relativePath: RemindersSyncState.relativePath),
              let decoded = try? JSONDecoder().decode(RemindersSyncState.self, from: data) else {
            return RemindersSyncState()
        }
        return decoded
    }

    public func saveSyncState(_ state: RemindersSyncState, to fileSystem: VaultFileSystem) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            try? fileSystem.ensureDirectoryExists(relativePath: VaultPaths.metadataDirectory)
            try? fileSystem.writeData(data, relativePath: RemindersSyncState.relativePath)
        }
    }

    // MARK: - Markdown Formatting & Matching Helpers

    private func findMatchingTask(
        for link: ReminderSyncLink,
        in tasks: [TaskItem],
        excluding matchedIDs: Set<String>
    ) -> TaskItem? {
        // 1. Prefer exact note path + normalized title match
        if let exact = tasks.first(where: { task in
            !matchedIDs.contains(task.id) &&
            task.noteRelativePath == link.noteRelativePath &&
            Self.normalizeTitle(Self.cleanTitle(from: task.text)) == link.normalizedTitle
        }) {
            return exact
        }
        // 2. Fallback to normalized title match across any note (e.g., if note was moved/renamed)
        return tasks.first(where: { task in
            !matchedIDs.contains(task.id) &&
            Self.normalizeTitle(Self.cleanTitle(from: task.text)) == link.normalizedTitle
        })
    }

    private func queueLineUpdate(
        for task: TaskItem,
        title: String,
        isCompleted: Bool,
        dueDate: String?,
        fileSystem: VaultFileSystem,
        edits: inout [String: [Int: String]]
    ) {
        guard let raw = try? fileSystem.readString(relativePath: task.noteRelativePath) else { return }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard lines.indices.contains(task.lineIndex) else { return }
        let updatedLine = Self.updatingTaskLine(
            lines[task.lineIndex],
            title: title,
            isCompleted: isCompleted,
            dueDate: dueDate
        )
        edits[task.noteRelativePath, default: [:]][task.lineIndex] = updatedLine
    }

    /// Strips `@YYYY-MM-DD`, `due:YYYY-MM-DD`, and inline `#tags` from a Biseo task's text to obtain its clean title.
    public static func cleanTitle(from taskText: String) -> String {
        var result = taskText
        let ns1 = result as NSString
        result = dueDateTokenRegex.stringByReplacingMatches(
            in: result,
            range: NSRange(location: 0, length: ns1.length),
            withTemplate: ""
        )
        let ns2 = result as NSString
        result = inlineTagTokenRegex.stringByReplacingMatches(
            in: result,
            range: NSRange(location: 0, length: ns2.length),
            withTemplate: ""
        )
        return result
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Normalizes a task/reminder title for resilient case-insensitive matching.
    public static func normalizeTitle(_ title: String) -> String {
        title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Formats a Markdown task line `- [ ] Title @YYYY-MM-DD #tag`.
    public static func formatMarkdownTaskLine(
        title: String,
        isCompleted: Bool,
        dueDate: String?,
        tags: [String] = []
    ) -> String {
        let checkbox = isCompleted ? "[x]" : "[ ]"
        var parts = ["- \(checkbox) \(title.trimmingCharacters(in: .whitespacesAndNewlines))"]
        if let dueDate, !dueDate.isEmpty {
            parts.append("@\(dueDate)")
        }
        let cleanTags = tags.map(TagNormalizer.normalize).filter { !$0.isEmpty }
        for tag in cleanTags {
            parts.append("#\(tag)")
        }
        return parts.joined(separator: " ")
    }

    /// Updates an existing Markdown task line in-place, preserving leading indentation, marker, and inline `#tags`.
    public static func updatingTaskLine(
        _ originalLine: String,
        title: String,
        isCompleted: Bool,
        dueDate: String?
    ) -> String {
        let nsLine = originalLine as NSString
        guard let match = taskPrefixRegex.firstMatch(
            in: originalLine,
            range: NSRange(location: 0, length: nsLine.length)
        ) else {
            return formatMarkdownTaskLine(title: title, isCompleted: isCompleted, dueDate: dueDate)
        }

        let leadingPrefix = nsLine.substring(with: match.range(at: 1))
        let closingPrefix = nsLine.substring(with: match.range(at: 3))
        let existingBody = nsLine.substring(with: match.range(at: 4))
        let existingTags = MarkdownParser.extractInlineTags(from: existingBody)

        let stateChar = isCompleted ? "x" : " "
        var segments: [String] = [title.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let dueDate, !dueDate.isEmpty {
            segments.append("@\(dueDate)")
        }
        for tag in existingTags {
            segments.append("#\(tag)")
        }
        return "\(leadingPrefix)\(stateChar)\(closingPrefix)\(segments.joined(separator: " "))"
    }

    /// Formats a list of reminders as Markdown checklist items for insertion into a note.
    public static func formatRemindersAsMarkdown(_ reminders: [ReminderRecord], heading: String? = "Apple Reminders") -> String {
        guard !reminders.isEmpty else {
            return "_No open reminders found._"
        }
        var lines: [String] = []
        if let heading, !heading.isEmpty {
            lines.append("### \(heading)")
        }
        for reminder in reminders {
            let line = formatMarkdownTaskLine(
                title: reminder.title,
                isCompleted: reminder.isCompleted,
                dueDate: reminder.dueDate,
                tags: ["reminders"]
            )
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
