import Foundation

/// App-level actions that Command Palette commands can trigger on the main actor.
public enum PaletteAppAction: Sendable {
    case newNote
    case openAllNotes
    case openTasks
    case openFiles
    case setEditorMode(NoteEditorMode)
    case toggleInspector
    case toggleProSplitPreview
    case openAskAISheet
    case openUnsplashPicker
    case openSettings
    case importMarkdown
    case importFiles
    case refreshVault
    case syncReminders
    case captureSelectedEmails
    case syncWatchedMailbox
    case insertMarkdownInActiveNote(String)
    case insertImageInActiveNote(relativePath: String, alt: String)
}

/// Execution context supplied to a Command Palette command handler.
public struct PaletteCommandContext: Sendable {
    public let hasActiveNote: Bool
    public let noteTitle: String?
    public let noteBody: String?
    public let noteRelativePath: String?
    public let input: String
    public let aiConfiguration: AIAgentConfiguration
    public let aiClient: AIAgentClient
    public let saveAttachment: @Sendable (Data, String, String) throws -> String
    public let performAppAction: @MainActor @Sendable (PaletteAppAction) -> Void

    public init(
        hasActiveNote: Bool,
        noteTitle: String? = nil,
        noteBody: String? = nil,
        noteRelativePath: String? = nil,
        input: String = "",
        aiConfiguration: AIAgentConfiguration,
        aiClient: AIAgentClient,
        saveAttachment: @escaping @Sendable (Data, String, String) throws -> String,
        performAppAction: @escaping @MainActor @Sendable (PaletteAppAction) -> Void
    ) {
        self.hasActiveNote = hasActiveNote
        self.noteTitle = noteTitle
        self.noteBody = noteBody
        self.noteRelativePath = noteRelativePath
        self.input = input
        self.aiConfiguration = aiConfiguration
        self.aiClient = aiClient
        self.saveAttachment = saveAttachment
        self.performAppAction = performAppAction
    }
}

/// Definition of a Command Palette command (triggered via `⇧⌘P`).
/// Intentionally separate from `SlashCommandDefinition`.
public struct PaletteCommandDefinition: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: String
    public let systemImage: String
    public let shortcutHint: String?
    public let keywords: [String]
    public let requiresActiveNote: Bool
    /// When non-nil, the Command Palette collects text input from the user before invoking `handler`.
    public let inputPrompt: String?
    public let pluginID: String
    public let handler: @Sendable (PaletteCommandContext) async throws -> String?

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: String = "General",
        systemImage: String,
        shortcutHint: String? = nil,
        keywords: [String] = [],
        requiresActiveNote: Bool = false,
        inputPrompt: String? = nil,
        pluginID: String,
        handler: @escaping @Sendable (PaletteCommandContext) async throws -> String?
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.systemImage = systemImage
        self.shortcutHint = shortcutHint
        self.keywords = keywords
        self.requiresActiveNote = requiresActiveNote
        self.inputPrompt = inputPrompt
        self.pluginID = pluginID
        self.handler = handler
    }
}

/// Registry exclusively responsible for app-wide Command Palette commands (`⇧⌘P`).
public final class CommandPaletteRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [PaletteCommandDefinition] = []

    public init() {}

    public func register(_ command: PaletteCommandDefinition) {
        lock.lock()
        defer { lock.unlock() }
        commands.removeAll { $0.id == command.id }
        commands.append(command)
    }

    public func unregister(pluginID: String) {
        lock.lock()
        defer { lock.unlock() }
        commands.removeAll { $0.pluginID == pluginID }
    }

    public func allCommands(hasActiveNote: Bool = true) -> [PaletteCommandDefinition] {
        lock.lock()
        defer { lock.unlock() }
        return commands.filter { !$0.requiresActiveNote || hasActiveNote }
    }

    public func search(query: String, hasActiveNote: Bool = true) -> [PaletteCommandDefinition] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let available = allCommands(hasActiveNote: hasActiveNote)
        guard !trimmed.isEmpty else { return available }

        let terms = trimmed.split(separator: " ").map(String.init)
        let scored: [(command: PaletteCommandDefinition, score: Int)] = available.compactMap { cmd in
            let titleLower = cmd.title.lowercased()
            let categoryLower = cmd.category.lowercased()
            let subtitleLower = cmd.subtitle.lowercased()
            let keywordsLower = cmd.keywords.map { $0.lowercased() }
            let haystack = ([titleLower, categoryLower, subtitleLower] + keywordsLower).joined(separator: " ")

            guard terms.allSatisfy({ haystack.contains($0) }) else {
                return nil
            }

            var score = 40
            if titleLower == trimmed { score = 100 }
            else if titleLower.hasPrefix(trimmed) { score = 90 }
            else if titleLower.contains(trimmed) { score = 75 }
            else if keywordsLower.contains(where: { $0.hasPrefix(trimmed) }) { score = 65 }
            else if categoryLower.hasPrefix(trimmed) { score = 55 }
            return (cmd, score)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.command.title < rhs.command.title
            }
            .map(\.command)
    }
}
