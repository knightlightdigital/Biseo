import Foundation

/// Optional Apple Reminders plugin implemented using the standard `BiseoPlugin` protocol.
///
/// Connects to macOS Reminders.app via `RemindersBackend` (default `EventKitRemindersBackend`),
/// supports two-way task synchronization via `RemindersSyncEngine`, and registers inline
/// Slash Commands (`/remind`, `/reminders`) and Command Palette actions (`Reminders: ...`).
public struct RemindersBiseoPlugin: BiseoPlugin {
    public static let pluginID = "com.biseo.plugin.reminders"

    public let manifest = BiseoPluginManifest(
        id: RemindersBiseoPlugin.pluginID,
        name: "Apple Reminders",
        version: "1.0.0",
        summary: "Connect to macOS Reminders.app and sync tasks two-way between Reminders and your Biseo notes.",
        author: "Biseo",
        systemImage: "checklist",
        isCore: false,
        isBuiltIn: true
    )

    private let backend: any RemindersBackend
    private let configurationProvider: @Sendable () -> RemindersConfiguration

    private static let dueDateRegex = try! NSRegularExpression(pattern: #"(?:@|due:)(\d{4}-\d{2}-\d{2})\b"#)

    public init(
        backend: any RemindersBackend = EventKitRemindersBackend(),
        configurationProvider: @escaping @Sendable () -> RemindersConfiguration = {
            RemindersSettingsStore.loadConfiguration()
        }
    ) {
        self.backend = backend
        self.configurationProvider = configurationProvider
    }

    public func register(into registrar: any BiseoPluginRegistrar) {
        registerSlashCommands(into: registrar)
        registerPaletteCommands(into: registrar)
    }

    // MARK: - Inline Slash Commands

    private func registerSlashCommands(into registrar: any BiseoPluginRegistrar) {
        let backend = self.backend
        let configProvider = self.configurationProvider

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.remind",
            trigger: "remind",
            aliases: ["reminder"],
            title: "Create Apple Reminder",
            subtitle: "Create a reminder in Reminders.app and insert it as a task (supports @YYYY-MM-DD)",
            systemImage: "bell.badge.plus",
            category: "Apple Reminders",
            pluginID: Self.pluginID,
            argumentPrompt: "Reminder text (optional @YYYY-MM-DD due date)",
            handler: { ctx in
                let raw = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else {
                    throw RemindersPluginError.emptyTitle
                }

                try await Self.ensureAccess(using: backend)
                let config = configProvider()
                let dueDate = Self.extractDueDate(from: raw)
                let cleanTitle = RemindersSyncEngine.cleanTitle(from: raw)
                guard !cleanTitle.isEmpty else {
                    throw RemindersPluginError.emptyTitle
                }

                _ = try await backend.createReminder(
                    title: cleanTitle,
                    notes: "Created from Biseo: \(ctx.noteRelativePath)",
                    dueDate: dueDate,
                    isCompleted: false,
                    listID: config.selectedListID
                )

                let tags = MarkdownParser.extractInlineTags(from: raw)
                let finalTags = config.addRemindersTagOnImport && !tags.contains("reminders")
                    ? tags + ["reminders"]
                    : tags
                let markdown = RemindersSyncEngine.formatMarkdownTaskLine(
                    title: cleanTitle,
                    isCompleted: false,
                    dueDate: dueDate,
                    tags: finalTags
                )
                return .insertMarkdown(markdown)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.list",
            trigger: "reminders",
            aliases: ["apple-reminders"],
            title: "Insert Open Reminders",
            subtitle: "Fetch open reminders from Reminders.app and insert as a Markdown checklist",
            systemImage: "checklist",
            category: "Apple Reminders",
            pluginID: Self.pluginID,
            handler: { _ in
                try await Self.ensureAccess(using: backend)
                let config = configProvider()
                let listIDs = try await Self.resolveQueryListIDs(config: config, backend: backend)
                let reminders = try await backend.fetchReminders(inListIDs: listIDs, includeCompleted: false)
                let markdown = RemindersSyncEngine.formatRemindersAsMarkdown(reminders)
                return .insertMarkdown(markdown)
            }
        ))
    }

    // MARK: - Command Palette Commands

    private func registerPaletteCommands(into registrar: any BiseoPluginRegistrar) {
        let backend = self.backend
        let configProvider = self.configurationProvider

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.sync",
            title: "Reminders: Sync Now",
            subtitle: "Sync tasks between Biseo and macOS Reminders.app",
            category: "Apple Reminders",
            systemImage: "arrow.triangle.2.circlepath",
            keywords: ["reminders", "sync", "apple", "tasks", "todo", "eventkit"],
            requiresActiveNote: false,
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run {
                    ctx.performAppAction(.syncReminders)
                }
                return "Syncing with Apple Reminders..."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.create",
            title: "Reminders: Create Reminder...",
            subtitle: "Create a new reminder in macOS Reminders.app (supports @YYYY-MM-DD)",
            category: "Apple Reminders",
            systemImage: "bell.badge.plus",
            keywords: ["reminders", "create", "new", "add", "todo", "task"],
            requiresActiveNote: false,
            inputPrompt: "Enter reminder title (optional @YYYY-MM-DD due date)...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let raw = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else {
                    throw RemindersPluginError.emptyTitle
                }

                try await Self.ensureAccess(using: backend)
                let config = configProvider()
                let dueDate = Self.extractDueDate(from: raw)
                let cleanTitle = RemindersSyncEngine.cleanTitle(from: raw)
                guard !cleanTitle.isEmpty else {
                    throw RemindersPluginError.emptyTitle
                }

                let noteSource = ctx.noteRelativePath ?? config.resolvedTargetNotePath
                let created = try await backend.createReminder(
                    title: cleanTitle,
                    notes: "Created from Biseo: \(noteSource)",
                    dueDate: dueDate,
                    isCompleted: false,
                    listID: config.selectedListID
                )

                if ctx.hasActiveNote {
                    let tags = MarkdownParser.extractInlineTags(from: raw)
                    let finalTags = config.addRemindersTagOnImport && !tags.contains("reminders")
                        ? tags + ["reminders"]
                        : tags
                    let markdown = RemindersSyncEngine.formatMarkdownTaskLine(
                        title: cleanTitle,
                        isCompleted: false,
                        dueDate: dueDate,
                        tags: finalTags
                    )
                    await MainActor.run {
                        ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                    }
                }

                return "Created reminder \"\(created.title)\" in \(created.listTitle)."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.insert",
            title: "Reminders: Insert Open Reminders",
            subtitle: "Insert open reminders from Reminders.app into the active note",
            category: "Apple Reminders",
            systemImage: "checklist",
            keywords: ["reminders", "insert", "import", "list", "tasks"],
            requiresActiveNote: true,
            pluginID: Self.pluginID,
            handler: { ctx in
                try await Self.ensureAccess(using: backend)
                let config = configProvider()
                let listIDs = try await Self.resolveQueryListIDs(config: config, backend: backend)
                let reminders = try await backend.fetchReminders(inListIDs: listIDs, includeCompleted: false)
                let markdown = RemindersSyncEngine.formatRemindersAsMarkdown(reminders)
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                }
                return "Inserted \(reminders.count) open reminder(s)."
            }
        ))
    }

    // MARK: - Helpers

    private static func ensureAccess(using backend: any RemindersBackend) async throws {
        if backend.authorizationStatus().isAuthorized {
            return
        }
        let granted = try await backend.requestAccess()
        if !granted {
            throw RemindersPluginError.accessNotGranted
        }
    }

    private static func resolveQueryListIDs(
        config: RemindersConfiguration,
        backend: any RemindersBackend
    ) async throws -> [String]? {
        if let selected = config.selectedListID, !selected.isEmpty {
            return [selected]
        }
        if config.syncAllLists {
            return nil
        }
        let lists = try await backend.fetchLists()
        if let defaultID = lists.first(where: { $0.isDefault })?.id ?? lists.first?.id {
            return [defaultID]
        }
        return nil
    }

    public static func extractDueDate(from text: String) -> String? {
        let nsText = text as NSString
        guard let match = dueDateRegex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return nsText.substring(with: match.range(at: 1))
    }
}
