import Foundation

/// Declarative specification for a custom slash command provided by a user-added plugin.
public struct CustomSlashCommandSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var trigger: String
    public var aliases: [String]
    public var title: String
    public var subtitle: String
    public var systemImage: String
    public var category: String
    public var argumentPrompt: String?
    /// Markdown template supporting `{{args}}`, `{{title}}`, `{{date}}`, and `{{time}}` placeholders.
    public var template: String

    public init(
        id: String = UUID().uuidString,
        trigger: String,
        aliases: [String] = [],
        title: String,
        subtitle: String = "",
        systemImage: String = "command",
        category: String = "Custom",
        argumentPrompt: String? = nil,
        template: String
    ) {
        self.id = id
        self.trigger = trigger
        self.aliases = aliases
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.category = category
        self.argumentPrompt = argumentPrompt
        self.template = template
    }
}

/// Declarative specification for a custom Command Palette action provided by a user-added plugin.
public struct CustomPaletteCommandSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var category: String
    public var systemImage: String
    public var keywords: [String]
    public var inputPrompt: String?
    /// Markdown template supporting `{{args}}`, `{{title}}`, `{{date}}`, and `{{time}}` placeholders.
    public var template: String

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        category: String = "Custom",
        systemImage: String = "puzzlepiece.extension",
        keywords: [String] = [],
        inputPrompt: String? = nil,
        template: String
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.systemImage = systemImage
        self.keywords = keywords
        self.inputPrompt = inputPrompt
        self.template = template
    }
}

/// Serializable definition for a user-added plugin (created in Settings or imported from `.json`).
public struct CustomPluginDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var version: String
    public var summary: String
    public var author: String
    public var systemImage: String
    public var slashCommands: [CustomSlashCommandSpec]
    public var paletteCommands: [CustomPaletteCommandSpec]
    /// Optional label for an API key field rendered on this plugin's settings screen.
    public var apiKeyLabel: String?
    /// Optional usage notes shown on this plugin's settings screen.
    public var settingsNotes: String?

    public init(
        id: String,
        name: String,
        version: String = "1.0.0",
        summary: String,
        author: String = "User",
        systemImage: String = "puzzlepiece.extension",
        slashCommands: [CustomSlashCommandSpec] = [],
        paletteCommands: [CustomPaletteCommandSpec] = [],
        apiKeyLabel: String? = nil,
        settingsNotes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.summary = summary
        self.author = author
        self.systemImage = systemImage
        self.slashCommands = slashCommands
        self.paletteCommands = paletteCommands
        self.apiKeyLabel = apiKeyLabel
        self.settingsNotes = settingsNotes
    }

    public var manifest: BiseoPluginManifest {
        BiseoPluginManifest(
            id: id,
            name: name,
            version: version,
            summary: summary,
            author: author,
            systemImage: systemImage,
            isCore: false,
            isBuiltIn: false
        )
    }

    public static func makeSlugID(from name: String) -> String {
        let lower = name.lowercased()
        let allowed = lower.map { ch -> Character in
            (ch.isLetter || ch.isNumber) ? ch : "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-")
            .joined(separator: "-")
        let slug = collapsed.isEmpty ? UUID().uuidString.prefix(8).lowercased() : collapsed
        return "com.biseo.plugin.custom.\(slug)"
    }
}

/// Runtime `BiseoPlugin` adapter for a user-added `CustomPluginDefinition`.
public struct CustomBiseoPlugin: BiseoPlugin {
    public let definition: CustomPluginDefinition
    public let manifest: BiseoPluginManifest

    public init(definition: CustomPluginDefinition) {
        self.definition = definition
        self.manifest = definition.manifest
    }

    public func register(into registrar: any BiseoPluginRegistrar) {
        let pluginID = definition.id

        for spec in definition.slashCommands {
            let cleanTrigger = spec.trigger.trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines))
            guard !cleanTrigger.isEmpty else { continue }
            let template = spec.template
            registrar.registerSlashCommand(SlashCommandDefinition(
                id: "\(pluginID).slash.\(spec.id)",
                trigger: cleanTrigger,
                aliases: spec.aliases,
                title: spec.title,
                subtitle: spec.subtitle.isEmpty ? "Custom plugin command" : spec.subtitle,
                systemImage: spec.systemImage,
                category: spec.category.isEmpty ? definition.name : spec.category,
                pluginID: pluginID,
                argumentPrompt: spec.argumentPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : spec.argumentPrompt,
                handler: { ctx in
                    let rendered = Self.renderTemplate(template, args: ctx.arguments, noteTitle: ctx.noteTitle)
                    return .insertMarkdown(rendered)
                }
            ))
        }

        for spec in definition.paletteCommands {
            let cleanTitle = spec.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { continue }
            let template = spec.template
            registrar.registerPaletteCommand(PaletteCommandDefinition(
                id: "\(pluginID).palette.\(spec.id)",
                title: cleanTitle,
                subtitle: spec.subtitle.isEmpty ? "Custom plugin action" : spec.subtitle,
                category: spec.category.isEmpty ? definition.name : spec.category,
                systemImage: spec.systemImage,
                keywords: spec.keywords,
                requiresActiveNote: true,
                inputPrompt: spec.inputPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : spec.inputPrompt,
                pluginID: pluginID,
                handler: { ctx in
                    let rendered = Self.renderTemplate(template, args: ctx.input, noteTitle: ctx.noteTitle ?? "")
                    await MainActor.run {
                        ctx.performAppAction(.insertMarkdownInActiveNote(rendered))
                    }
                    return "Ran \(cleanTitle)."
                }
            ))
        }
    }

    public static func renderTemplate(_ template: String, args: String, noteTitle: String, now: Date = Date()) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")

        let trimmedArgs = args.trimmingCharacters(in: .whitespacesAndNewlines)
        return template
            .replacingOccurrences(of: "{{args}}", with: trimmedArgs)
            .replacingOccurrences(of: "{{title}}", with: noteTitle)
            .replacingOccurrences(of: "{{date}}", with: dateFormatter.string(from: now))
            .replacingOccurrences(of: "{{time}}", with: timeFormatter.string(from: now))
    }
}

public enum CustomPluginStoreError: LocalizedError, Sendable {
    case invalidManifest(String)

    public var errorDescription: String? {
        switch self {
        case .invalidManifest(let detail):
            return "Invalid plugin manifest: \(detail)"
        }
    }
}

/// Persists plugin enable/disable toggles and user-added custom plugin definitions.
public final class PluginSettingsStore: @unchecked Sendable {
    private static let enabledStatesKey = "biseo.plugins.enabledStates"

    private let userDefaults: UserDefaults
    private let customPluginsFileURL: URL
    private let lock = NSLock()

    public init(
        userDefaults: UserDefaults = .standard,
        customPluginsFileURL: URL? = nil
    ) {
        self.userDefaults = userDefaults
        if let customPluginsFileURL {
            self.customPluginsFileURL = customPluginsFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.customPluginsFileURL = appSupport.appendingPathComponent("Biseo/custom-plugins.json")
        }
    }

    public func loadEnabledStates() -> [String: Bool] {
        lock.lock()
        defer { lock.unlock() }
        return (userDefaults.dictionary(forKey: Self.enabledStatesKey) as? [String: Bool]) ?? [:]
    }

    public func isPluginEnabled(_ pluginID: String, default defaultValue: Bool = false) -> Bool {
        let states = loadEnabledStates()
        return states[pluginID] ?? defaultValue
    }

    public func setPluginEnabled(_ enabled: Bool, for pluginID: String) {
        lock.lock()
        defer { lock.unlock() }
        var states = (userDefaults.dictionary(forKey: Self.enabledStatesKey) as? [String: Bool]) ?? [:]
        states[pluginID] = enabled
        userDefaults.set(states, forKey: Self.enabledStatesKey)
    }

    public func removeEnabledState(for pluginID: String) {
        lock.lock()
        defer { lock.unlock() }
        var states = (userDefaults.dictionary(forKey: Self.enabledStatesKey) as? [String: Bool]) ?? [:]
        states.removeValue(forKey: pluginID)
        userDefaults.set(states, forKey: Self.enabledStatesKey)
    }

    public func loadCustomPlugins() -> [CustomPluginDefinition] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: customPluginsFileURL),
              let decoded = try? JSONDecoder().decode([CustomPluginDefinition].self, from: data) else {
            return []
        }
        return decoded
    }

    public func saveCustomPlugins(_ plugins: [CustomPluginDefinition]) throws {
        lock.lock()
        defer { lock.unlock() }
        let dir = customPluginsFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(plugins)
        try data.write(to: customPluginsFileURL, options: .atomic)
    }

    public func importCustomPlugin(from fileURL: URL) throws -> CustomPluginDefinition {
        let data = try Data(contentsOf: fileURL)
        let decoded: CustomPluginDefinition
        do {
            decoded = try JSONDecoder().decode(CustomPluginDefinition.self, from: data)
        } catch {
            throw CustomPluginStoreError.invalidManifest(error.localizedDescription)
        }

        let trimmedID = decoded.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = decoded.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !trimmedName.isEmpty else {
            throw CustomPluginStoreError.invalidManifest("Plugin manifest must include non-empty 'id' and 'name' fields.")
        }

        var existing = loadCustomPlugins()
        existing.removeAll { $0.id == trimmedID }
        existing.append(decoded)
        try saveCustomPlugins(existing)
        setPluginEnabled(true, for: trimmedID)
        return decoded
    }

    public static func keychainAccount(forCustomPluginID pluginID: String) -> String {
        "plugin.custom.\(pluginID).api-key"
    }
}
