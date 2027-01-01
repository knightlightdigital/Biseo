import Foundation

/// Built-in editor formatting actions that a slash command can invoke directly.
public enum SlashFormatAction: String, Equatable, Sendable {
    case heading1
    case heading2
    case heading3
    case bold
    case italic
    case strikethrough
    case bulletList
    case numberedList
    case checklist
    case blockquote
    case inlineCode
    case wikiLinkPrompt
    case externalLinkPrompt
    case imagePicker
    case unsplashPicker
}

/// Execution context supplied to a slash command handler when triggered inside a note.
public struct SlashCommandContext: Sendable {
    public let noteTitle: String
    public let noteBody: String
    public let noteRelativePath: String
    public let selectedText: String?
    public let arguments: String
    public let aiConfiguration: AIAgentConfiguration
    public let aiClient: AIAgentClient
    public let saveAttachment: @Sendable (Data, String, String) throws -> String

    public init(
        noteTitle: String,
        noteBody: String,
        noteRelativePath: String,
        selectedText: String? = nil,
        arguments: String = "",
        aiConfiguration: AIAgentConfiguration,
        aiClient: AIAgentClient,
        saveAttachment: @escaping @Sendable (Data, String, String) throws -> String
    ) {
        self.noteTitle = noteTitle
        self.noteBody = noteBody
        self.noteRelativePath = noteRelativePath
        self.selectedText = selectedText
        self.arguments = arguments
        self.aiConfiguration = aiConfiguration
        self.aiClient = aiClient
        self.saveAttachment = saveAttachment
    }
}

/// Result returned by a slash command handler describing what should happen in the active editor.
public enum SlashCommandResult: Equatable, Sendable {
    case insertMarkdown(String)
    case insertImage(relativePath: String, alt: String)
    case applyFormat(SlashFormatAction)
    case message(String)
    case none
}

/// Definition of a single inline slash command (e.g., `/ai`, `/quote`, `/image`, `/todo`).
public struct SlashCommandDefinition: Identifiable, Sendable {
    public let id: String
    public let trigger: String
    public let aliases: [String]
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let category: String
    public let pluginID: String
    /// When non-nil and the user did not supply inline arguments after `/trigger`,
    /// the UI prompts the user with this placeholder before executing the handler.
    public let argumentPrompt: String?
    public let handler: @Sendable (SlashCommandContext) async throws -> SlashCommandResult

    public init(
        id: String,
        trigger: String,
        aliases: [String] = [],
        title: String,
        subtitle: String,
        systemImage: String,
        category: String = "General",
        pluginID: String,
        argumentPrompt: String? = nil,
        handler: @escaping @Sendable (SlashCommandContext) async throws -> SlashCommandResult
    ) {
        self.id = id
        self.trigger = trigger.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines))
        self.aliases = aliases.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines)) }
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.category = category
        self.pluginID = pluginID
        self.argumentPrompt = argumentPrompt
        self.handler = handler
    }

    public var displayTrigger: String {
        "/\(trigger)"
    }
}

/// Registry exclusively responsible for document-level inline Slash Commands (`/`).
public final class SlashCommandRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [SlashCommandDefinition] = []

    public init() {}

    public func register(_ command: SlashCommandDefinition) {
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

    public func allCommands() -> [SlashCommandDefinition] {
        lock.lock()
        defer { lock.unlock() }
        return commands
    }

    public func command(forTrigger rawTrigger: String) -> SlashCommandDefinition? {
        let normalized = rawTrigger.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !normalized.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return commands.first { $0.trigger == normalized || $0.aliases.contains(normalized) }
    }

    /// Filters and ranks slash commands matching the typed query (without leading `/`).
    public func matching(query: String) -> [SlashCommandDefinition] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let snapshot = allCommands()
        guard !trimmed.isEmpty else { return snapshot }

        // If user typed `/command arg...`, match on the first token if it's a known command
        let firstToken = trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed

        let scored: [(command: SlashCommandDefinition, score: Int)] = snapshot.compactMap { cmd in
            if cmd.trigger == firstToken || cmd.aliases.contains(firstToken) {
                return (cmd, 100)
            }
            if cmd.trigger.hasPrefix(trimmed) {
                return (cmd, 90)
            }
            if cmd.aliases.contains(where: { $0.hasPrefix(trimmed) }) {
                return (cmd, 85)
            }
            if cmd.title.lowercased().hasPrefix(trimmed) {
                return (cmd, 75)
            }
            if cmd.trigger.contains(trimmed) || cmd.aliases.contains(where: { $0.contains(trimmed) }) {
                return (cmd, 60)
            }
            if cmd.title.lowercased().contains(trimmed) || cmd.subtitle.lowercased().contains(trimmed) || cmd.category.lowercased().contains(trimmed) {
                return (cmd, 45)
            }
            return nil
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.command.trigger < rhs.command.trigger
            }
            .map(\.command)
    }
}

/// Represents an active `/...` slash command token detected at the editor's caret.
public struct SlashTriggerMatch: Equatable, Sendable {
    /// UTF-16 range covering the `/` through the caret.
    public let range: NSRange
    /// Raw text after `/` (e.g., `"im"` or `"ai write a haiku"`).
    public let rawQuery: String
    /// Command token immediately after `/` up to the first space (e.g., `"ai"`).
    public let commandToken: String
    /// Optional inline arguments after the first space (e.g., `"write a haiku"`).
    public let inlineArguments: String

    public init(range: NSRange, rawQuery: String, commandToken: String, inlineArguments: String) {
        self.range = range
        self.rawQuery = rawQuery
        self.commandToken = commandToken
        self.inlineArguments = inlineArguments
    }
}

/// Pure text parser for detecting inline `/` slash command triggers at a cursor offset.
public enum SlashCommandParser {
    /// Detects if the cursor is currently inside an active `/...` slash command invocation.
    ///
    /// Rules:
    /// - `/` must be at the start of the document, start of a line, or immediately preceded by whitespace
    ///   (so URLs like `https://example.com` and paths like `foo/bar` do not trigger).
    /// - No newlines may appear between `/` and the cursor.
    /// - If whitespace appears after `/token`, the match stays active only when `token` matches a
    ///   registered slash command (allowing inline arguments like `/quote stoicism`).
    public static func detectTrigger(
        in text: String,
        cursorUTF16Offset: Int,
        registry: SlashCommandRegistry? = nil
    ) -> SlashTriggerMatch? {
        let nsText = text as NSString
        guard cursorUTF16Offset > 0, cursorUTF16Offset <= nsText.length else {
            return nil
        }

        // Scan backward on the current line for `/`
        var slashIndex: Int?
        var i = cursorUTF16Offset - 1
        while i >= 0 {
            let ch = nsText.character(at: i)
            // Stop at newline
            if ch == 0x0A || ch == 0x0D {
                break
            }
            if ch == 0x2F { // '/'
                // Check character immediately before '/'
                if i == 0 {
                    slashIndex = i
                    break
                }
                let prev = nsText.character(at: i - 1)
                if prev == 0x20 || prev == 0x09 || prev == 0x0A || prev == 0x0D {
                    slashIndex = i
                    break
                }
                // Preceded by a non-whitespace character (e.g. `https://` or `foo/bar`) -> ignore this slash
                return nil
            }
            i -= 1
        }

        guard let start = slashIndex else { return nil }
        let range = NSRange(location: start, length: cursorUTF16Offset - start)
        let fullToken = nsText.substring(with: range)
        guard fullToken.hasPrefix("/") else { return nil }

        let rawQuery = String(fullToken.dropFirst())
        // If user typed `//`, dismiss
        if rawQuery.hasPrefix("/") {
            return nil
        }
        // If user typed `/ ` (space immediately after slash), dismiss
        if rawQuery.hasPrefix(" ") || rawQuery.hasPrefix("\t") {
            return nil
        }

        if let spaceIdx = rawQuery.firstIndex(of: " ") {
            let cmdToken = String(rawQuery[..<spaceIdx])
            let args = String(rawQuery[rawQuery.index(after: spaceIdx)...])
            // Only remain active across spaces if the token is a known registered command
            if let registry, registry.command(forTrigger: cmdToken) == nil {
                return nil
            }
            return SlashTriggerMatch(
                range: range,
                rawQuery: rawQuery,
                commandToken: cmdToken,
                inlineArguments: args
            )
        }

        return SlashTriggerMatch(
            range: range,
            rawQuery: rawQuery,
            commandToken: rawQuery,
            inlineArguments: ""
        )
    }
}
