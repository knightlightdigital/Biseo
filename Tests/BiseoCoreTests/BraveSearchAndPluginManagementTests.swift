import BiseoCore
import Foundation
import Testing

private final class InMemoryPluginKeyStorage: APIKeyStorage, @unchecked Sendable {
    private var keys: [String: String] = [:]

    func saveAPIKey(_ key: String, for account: String) throws {
        keys[account] = key
    }

    func loadAPIKey(for account: String) throws -> String? {
        keys[account]
    }

    func deleteAPIKey(for account: String) throws {
        keys.removeValue(forKey: account)
    }
}

private final class RecordingBraveTransport: BraveSearchHTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    let handler: @Sendable (URLRequest) -> (Data, Int)

    init(handler: @escaping @Sendable (URLRequest) -> (Data, Int)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (data, status) = handler(request)
        let url = request.url ?? URL(string: BraveSearchConfiguration.defaultEndpointURL)!
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, http)
    }
}

@Suite("Brave Search & Plugin Management Tests")
struct BraveSearchAndPluginManagementTests {
    @Test("BraveSearchClient sends X-Subscription-Token header, query params, and parses cleaned HTML results")
    func braveSearchRequestAndResponseParsing() async throws {
        let storage = InMemoryPluginKeyStorage()
        try storage.saveAPIKey("BSA-test-secret-token", for: BraveSearchSettingsStore.apiKeyAccount)

        let transport = RecordingBraveTransport { _ in
            let json = """
            {
              "query": { "original": "swift concurrency" },
              "web": {
                "results": [
                  {
                    "title": "Swift <strong>Concurrency</strong> &amp; Actors",
                    "url": "https://docs.swift.org/concurrency",
                    "description": "Learn about <em>async/await</em> &amp; structured concurrency.",
                    "age": "2 days ago"
                  },
                  {
                    "title": "WWDC Concurrency Session",
                    "url": "https://developer.apple.com/wwdc/concurrency",
                    "description": "Deep dive into Swift 6 isolation."
                  }
                ]
              }
            }
            """
            return (Data(json.utf8), 200)
        }

        let client = BraveSearchClient(transport: transport, keyStorage: storage)
        let config = BraveSearchConfiguration(
            resultCount: 5,
            safeSearch: .strict,
            freshness: .week,
            country: "us"
        )

        let results = try await client.search(query: "swift concurrency", configuration: config)
        #expect(results.count == 2)
        #expect(results[0].title == "Swift Concurrency & Actors")
        #expect(results[0].url == "https://docs.swift.org/concurrency")
        #expect(results[0].description == "Learn about async/await & structured concurrency.")
        #expect(results[0].age == "2 days ago")

        let req = try #require(transport.requests.first)
        #expect(req.httpMethod == "GET")
        #expect(req.value(forHTTPHeaderField: "X-Subscription-Token") == "BSA-test-secret-token")
        #expect(req.value(forHTTPHeaderField: "Accept") == "application/json")

        let url = try #require(req.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["q"] == "swift concurrency")
        #expect(items["count"] == "5")
        #expect(items["safesearch"] == "strict")
        #expect(items["freshness"] == "pw")
        #expect(items["country"] == "US")
    }

    @Test("BraveSearchClient rejects missing API key and surfaces HTTP errors cleanly")
    func braveSearchMissingKeyAndHTTPErrors() async throws {
        let storage = InMemoryPluginKeyStorage()
        let transport = RecordingBraveTransport { _ in
            (Data(#"{"error":{"detail":"Invalid subscription token"}}"#.utf8), 401)
        }
        let client = BraveSearchClient(transport: transport, keyStorage: storage)
        let config = BraveSearchConfiguration()

        // 1. Missing API key
        do {
            _ = try await client.search(query: "biseo", configuration: config)
            Issue.record("Expected missingAPIKey error")
        } catch let error as BraveSearchError {
            if case .missingAPIKey = error {
                // expected
            } else {
                Issue.record("Expected missingAPIKey, got \(error)")
            }
        }

        // 2. HTTP 401 error
        do {
            _ = try await client.search(query: "biseo", configuration: config, apiKeyOverride: "BSA-invalid")
            Issue.record("Expected HTTP 401 error")
        } catch let error as BraveSearchError {
            #expect(error.localizedDescription.contains("401"))
            #expect(error.localizedDescription.contains("Invalid subscription token"))
        }
    }

    @Test("BraveSearchBiseoPlugin registers separate slash and palette commands and executes end-to-end")
    func braveSearchPluginEndToEnd() async throws {
        let storage = InMemoryPluginKeyStorage()
        try storage.saveAPIKey("BSA-live-key", for: BraveSearchSettingsStore.apiKeyAccount)

        let transport = RecordingBraveTransport { _ in
            let json = """
            {
              "web": {
                "results": [
                  {
                    "title": "Brave Search API",
                    "url": "https://brave.com/search/api/",
                    "description": "Independent search index API."
                  }
                ]
              }
            }
            """
            return (Data(json.utf8), 200)
        }

        let braveClient = BraveSearchClient(transport: transport, keyStorage: storage)
        let plugin = BraveSearchBiseoPlugin(
            client: braveClient,
            configurationProvider: { BraveSearchConfiguration(resultCount: 3) }
        )

        let manager = BiseoPluginManager.makeDefault(includeAI: false)
        // Core plugin is separated from Brave Search before registration
        #expect(!manager.isRegistered(pluginID: BraveSearchBiseoPlugin.pluginID))
        #expect(manager.slashCommands.command(forTrigger: "brave") == nil)

        manager.register(plugin)
        #expect(manager.isRegistered(pluginID: BraveSearchBiseoPlugin.pluginID))
        #expect(manager.slashCommands(forPluginID: BraveSearchBiseoPlugin.pluginID).count == 2)
        #expect(manager.paletteCommands(forPluginID: BraveSearchBiseoPlugin.pluginID).count == 2)

        let aiClient = AIAgentClient(keyStorage: storage)
        let slashCtx = SlashCommandContext(
            noteTitle: "Research",
            noteBody: "",
            noteRelativePath: "Research.md",
            arguments: "brave api",
            aiConfiguration: AIAgentConfiguration(),
            aiClient: aiClient,
            saveAttachment: { _, _, _ in "attachments/unused.png" }
        )

        // /brave returns formatted Markdown results
        let searchCmd = try #require(manager.slashCommands.command(forTrigger: "brave"))
        let searchResult = try await searchCmd.handler(slashCtx)
        if case .insertMarkdown(let md) = searchResult {
            #expect(md.contains("### Brave Search: brave api"))
            #expect(md.contains("**[Brave Search API](https://brave.com/search/api/)**"))
            #expect(md.contains("Independent search index API."))
        } else {
            Issue.record("Expected insertMarkdown from /brave")
        }

        // /bravelink returns a single Markdown link
        let linkCmd = try #require(manager.slashCommands.command(forTrigger: "bravelink"))
        let linkResult = try await linkCmd.handler(slashCtx)
        #expect(linkResult == .insertMarkdown("[Brave Search API](https://brave.com/search/api/)"))

        // Disabling/unregistering removes all Brave commands while keeping core commands intact
        manager.unregister(pluginID: BraveSearchBiseoPlugin.pluginID)
        #expect(manager.slashCommands.command(forTrigger: "brave") == nil)
        #expect(manager.paletteCommands(forPluginID: BraveSearchBiseoPlugin.pluginID).isEmpty)
        #expect(manager.isRegistered(pluginID: CoreBiseoPlugin.pluginID))
    }

    @Test("PluginSettingsStore persists enable/disable toggles and imports custom JSON plugins")
    func pluginSettingsStoreAndCustomPluginLifecycle() async throws {
        let suiteName = "biseo.test.plugins.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-custom-plugins-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let customPluginsFile = tempDir.appendingPathComponent("custom-plugins.json")
        let store = PluginSettingsStore(userDefaults: defaults, customPluginsFileURL: customPluginsFile)

        // Toggle enable/disable persistence
        #expect(store.isPluginEnabled(BraveSearchBiseoPlugin.pluginID, default: false) == false)
        store.setPluginEnabled(true, for: BraveSearchBiseoPlugin.pluginID)
        #expect(store.isPluginEnabled(BraveSearchBiseoPlugin.pluginID, default: false) == true)
        store.setPluginEnabled(false, for: BraveSearchBiseoPlugin.pluginID)
        #expect(store.isPluginEnabled(BraveSearchBiseoPlugin.pluginID, default: true) == false)

        // Import a custom plugin JSON manifest
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let manifestFile = tempDir.appendingPathComponent("standup-plugin.json")
        let samplePlugin = CustomPluginDefinition(
            id: "com.example.standup",
            name: "Standup Helper",
            version: "1.0.0",
            summary: "Inserts daily standup templates.",
            author: "Tester",
            slashCommands: [
                CustomSlashCommandSpec(
                    trigger: "standup",
                    title: "Daily Standup",
                    subtitle: "Insert standup note",
                    argumentPrompt: "Focus for today",
                    template: "## Standup ({{title}})\n- Focus: {{args}}"
                )
            ],
            paletteCommands: [
                CustomPaletteCommandSpec(
                    title: "Standup: Insert Template",
                    subtitle: "Insert standup section",
                    keywords: ["standup", "daily"],
                    inputPrompt: "Focus",
                    template: "- Focus: {{args}}"
                )
            ],
            apiKeyLabel: "Optional Webhook Key"
        )
        let encoded = try JSONEncoder().encode(samplePlugin)
        try encoded.write(to: manifestFile)

        let imported = try store.importCustomPlugin(from: manifestFile)
        #expect(imported.id == "com.example.standup")
        #expect(store.isPluginEnabled("com.example.standup") == true)
        #expect(store.loadCustomPlugins().count == 1)

        // Register into BiseoPluginManager and execute custom slash command
        let manager = BiseoPluginManager.makeDefault(includeAI: false)
        manager.register(CustomBiseoPlugin(definition: imported))

        let standupCmd = try #require(manager.slashCommands.command(forTrigger: "standup"))
        let ctx = SlashCommandContext(
            noteTitle: "Team Sync",
            noteBody: "",
            noteRelativePath: "Team Sync.md",
            arguments: "Ship Brave Search plugin",
            aiConfiguration: AIAgentConfiguration(),
            aiClient: AIAgentClient(keyStorage: InMemoryPluginKeyStorage()),
            saveAttachment: { _, _, _ in "attachments/unused.png" }
        )
        let result = try await standupCmd.handler(ctx)
        #expect(result == .insertMarkdown("## Standup (Team Sync)\n- Focus: Ship Brave Search plugin"))
    }
}
