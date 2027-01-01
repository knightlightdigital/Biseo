import Foundation

/// Optional Brave Search plugin implemented using the standard `BiseoPlugin` protocol.
///
/// Kept cleanly separated from core features: owns its own `BraveSearchClient` and configuration
/// provider, and registers inline Slash Commands (`/brave`, `/bravelink`) and Command Palette
/// actions (`Brave Search: ...`).
public struct BraveSearchBiseoPlugin: BiseoPlugin {
    public static let pluginID = "com.biseo.plugin.brave-search"

    public let manifest = BiseoPluginManifest(
        id: BraveSearchBiseoPlugin.pluginID,
        name: "Brave Search",
        version: "1.0.0",
        summary: "Search the web with your Brave Search API key and insert formatted results or links into notes.",
        author: "Biseo",
        systemImage: "magnifyingglass.circle",
        isCore: false,
        isBuiltIn: true
    )

    private let client: BraveSearchClient
    private let configurationProvider: @Sendable () -> BraveSearchConfiguration

    public init(
        client: BraveSearchClient = BraveSearchClient(),
        configurationProvider: @escaping @Sendable () -> BraveSearchConfiguration = {
            BraveSearchSettingsStore.loadConfiguration()
        }
    ) {
        self.client = client
        self.configurationProvider = configurationProvider
    }

    public func register(into registrar: any BiseoPluginRegistrar) {
        registerSlashCommands(into: registrar)
        registerPaletteCommands(into: registrar)
    }

    // MARK: - Inline Slash Commands

    private func registerSlashCommands(into registrar: any BiseoPluginRegistrar) {
        let client = self.client
        let configProvider = self.configurationProvider

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.search",
            trigger: "brave",
            aliases: ["websearch", "bsearch"],
            title: "Brave Web Search",
            subtitle: "Search the web via Brave Search and insert formatted results",
            systemImage: "magnifyingglass.circle",
            category: "Brave Search",
            pluginID: Self.pluginID,
            argumentPrompt: "What would you like to search on Brave?",
            handler: { ctx in
                let query = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = try await client.search(query: query, configuration: configProvider())
                let markdown = BraveSearchClient.formatResultsAsMarkdown(query: query, results: results)
                return .insertMarkdown(markdown)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.link",
            trigger: "bravelink",
            aliases: ["findlink"],
            title: "Brave Insert Top Link",
            subtitle: "Search Brave and insert the top result as a Markdown link",
            systemImage: "link.circle",
            category: "Brave Search",
            pluginID: Self.pluginID,
            argumentPrompt: "Search query to find a link",
            handler: { ctx in
                let query = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = try await client.search(query: query, configuration: configProvider(), countOverride: 1)
                guard let top = results.first else {
                    return .message("No Brave Search results found for \"\(query)\".")
                }
                return .insertMarkdown(BraveSearchClient.formatTopResultAsLink(top))
            }
        ))
    }

    // MARK: - Command Palette Commands

    private func registerPaletteCommands(into registrar: any BiseoPluginRegistrar) {
        let client = self.client
        let configProvider = self.configurationProvider

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.search",
            title: "Brave Search: Search Web & Insert...",
            subtitle: "Query Brave Search and insert formatted results into the active note",
            category: "Brave Search",
            systemImage: "magnifyingglass.circle",
            keywords: ["brave", "search", "web", "internet", "research", "lookup"],
            requiresActiveNote: true,
            inputPrompt: "Enter Brave Search query...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let query = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = try await client.search(query: query, configuration: configProvider())
                let markdown = BraveSearchClient.formatResultsAsMarkdown(query: query, results: results)
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                }
                return "Inserted \(results.count) Brave Search result(s)."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.link",
            title: "Brave Search: Insert Top Result Link...",
            subtitle: "Search Brave and insert the top matching link into the active note",
            category: "Brave Search",
            systemImage: "link.circle",
            keywords: ["brave", "link", "url", "search", "web"],
            requiresActiveNote: true,
            inputPrompt: "Search query to find top link...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let query = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let results = try await client.search(query: query, configuration: configProvider(), countOverride: 1)
                guard let top = results.first else {
                    return "No Brave Search results found for \"\(query)\"."
                }
                let markdown = BraveSearchClient.formatTopResultAsLink(top)
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                }
                return "Inserted link: \(top.title)"
            }
        ))
    }
}
