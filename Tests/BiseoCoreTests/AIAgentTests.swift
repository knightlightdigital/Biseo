import BiseoCore
import Foundation
import Testing

private final class InMemoryAPIKeyStorage: APIKeyStorage, @unchecked Sendable {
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

private final class MockAITransport: AIHTTPTransport, @unchecked Sendable {
    var lastRequest: URLRequest?
    var responseData: Data
    var statusCode: Int

    init(responseJSON: String, statusCode: Int = 200) {
        self.responseData = Data(responseJSON.utf8)
        self.statusCode = statusCode
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastRequest = request
        let url = request.url ?? URL(string: "https://example.com")!
        let http = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
        return (responseData, http)
    }
}

@Suite("AIAgentClient Tests")
struct AIAgentTests {
    @Test("Builds OpenRouter request with bearer auth, referer, title, and note context")
    func buildsOpenRouterRequest() async throws {
        let storage = InMemoryAPIKeyStorage()
        try storage.saveAPIKey("sk-or-v1-test-key", for: AIAgentSettingsStore.keychainAccount(for: .openRouter))

        let transport = MockAITransport(responseJSON: """
        {
          "choices": [
            { "message": { "role": "assistant", "content": "## Outline\\n- Point A" } }
          ]
        }
        """)

        let client = AIAgentClient(transport: transport, keyStorage: storage)
        let config = AIAgentConfiguration(preset: .openRouter)
        let ctx = AINoteContext(noteTitle: "Launch Plan", noteBody: "# Launch Plan\nDraft ideas")

        let reply = try await client.generateContent(prompt: "Create an outline", noteContext: ctx, configuration: config)
        #expect(reply == "## Outline\n- Point A")

        let req = try #require(transport.lastRequest)
        #expect(req.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-v1-test-key")
        #expect(req.value(forHTTPHeaderField: "X-Title") == "Biseo")
        #expect(req.value(forHTTPHeaderField: "HTTP-Referer") != nil)

        let body = try #require(req.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == config.model)
        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages.last?["content"]?.contains("Launch Plan") == true)
        #expect(messages.last?["content"]?.contains("Create an outline") == true)
    }

    @Test("Builds Anthropic Messages request and parses text blocks")
    func buildsAnthropicRequest() async throws {
        let storage = InMemoryAPIKeyStorage()
        try storage.saveAPIKey("sk-ant-test", for: AIAgentSettingsStore.keychainAccount(for: .anthropic))

        let transport = MockAITransport(responseJSON: """
        {
          "content": [
            { "type": "text", "text": "- [ ] Ship AI integration" }
          ]
        }
        """)

        let client = AIAgentClient(transport: transport, keyStorage: storage)
        let config = AIAgentConfiguration(preset: .anthropic)
        let reply = try await client.generateContent(prompt: "Extract tasks", noteContext: nil, configuration: config)
        #expect(reply == "- [ ] Ship AI integration")

        let req = try #require(transport.lastRequest)
        #expect(req.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(req.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
        #expect(req.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    }

    @Test("Allows local Ollama without requiring an API key")
    func allowsOllamaWithoutKey() async throws {
        let storage = InMemoryAPIKeyStorage()
        let transport = MockAITransport(responseJSON: """
        { "choices": [ { "message": { "content": "Local response" } } ] }
        """)

        let client = AIAgentClient(transport: transport, keyStorage: storage)
        let config = AIAgentConfiguration(preset: .ollama)
        let reply = try await client.generateContent(prompt: "Hello", noteContext: nil, configuration: config)
        #expect(reply == "Local response")
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("Throws missingAPIKey when key is not configured for hosted provider")
    func rejectsMissingKey() async {
        let storage = InMemoryAPIKeyStorage()
        let transport = MockAITransport(responseJSON: "{}")
        let client = AIAgentClient(transport: transport, keyStorage: storage)
        let config = AIAgentConfiguration(preset: .openRouter)

        await #expect(throws: AIAgentError.self) {
            _ = try await client.generateContent(prompt: "Write a intro", noteContext: nil, configuration: config)
        }
    }

    @Test("Fetches and parses available model lists for OpenRouter and Ollama")
    func fetchesAvailableModels() async throws {
        let storage = InMemoryAPIKeyStorage()
        let openRouterTransport = MockAITransport(responseJSON: """
        {
          "data": [
            { "id": "openai/gpt-4.1" },
            { "id": "anthropic/claude-sonnet-4" }
          ]
        }
        """)
        let openRouterClient = AIAgentClient(transport: openRouterTransport, keyStorage: storage)
        let orModels = try await openRouterClient.fetchAvailableModels(configuration: AIAgentConfiguration(preset: .openRouter))
        #expect(orModels == ["anthropic/claude-sonnet-4", "openai/gpt-4.1"])
        #expect(openRouterTransport.lastRequest?.url?.absoluteString == "https://openrouter.ai/api/v1/models")

        let ollamaTransport = MockAITransport(responseJSON: """
        {
          "models": [
            { "name": "qwen2.5" },
            { "name": "llama3.2" }
          ]
        }
        """)
        let ollamaClient = AIAgentClient(transport: ollamaTransport, keyStorage: storage)
        let ollamaModels = try await ollamaClient.fetchAvailableModels(configuration: AIAgentConfiguration(preset: .ollama))
        #expect(ollamaModels == ["llama3.2", "qwen2.5"])
        #expect(ollamaTransport.lastRequest?.url?.absoluteString == "http://localhost:11434/api/tags")
    }

    @Test("Persists API keys in 0600 local credentials file across instances")
    func persistsLocalCredentialsFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-creds-\(UUID().uuidString)", isDirectory: true)
        let fileURL = dir.appendingPathComponent("credentials.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let writer = LocalCredentialsFileStorage(fileURL: fileURL)
        let account = AIAgentSettingsStore.keychainAccount(for: .openRouter)
        try writer.saveAPIKey("sk-or-v1-persisted", for: account)

        let reader = LocalCredentialsFileStorage(fileURL: fileURL)
        #expect(try reader.loadAPIKey(for: account) == "sk-or-v1-persisted")

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        try reader.deleteAPIKey(for: account)
        #expect(try reader.loadAPIKey(for: account) == nil)
    }

    @Test("Surfaces provider HTTP error messages cleanly")
    func surfacesProviderErrors() async {
        let storage = InMemoryAPIKeyStorage()
        try? storage.saveAPIKey("sk-bad", for: AIAgentSettingsStore.keychainAccount(for: .openAI))
        let transport = MockAITransport(
            responseJSON: #"{"error":{"message":"Invalid API key provided"}}"#,
            statusCode: 401
        )
        let client = AIAgentClient(transport: transport, keyStorage: storage)
        let config = AIAgentConfiguration(preset: .openAI)

        do {
            _ = try await client.generateContent(prompt: "Hi", noteContext: nil, configuration: config)
            Issue.record("Expected HTTP 401 error")
        } catch let error as AIAgentError {
            #expect(error.localizedDescription.contains("401"))
            #expect(error.localizedDescription.contains("Invalid API key provided"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("Reports AI as unconfigured until required API key or local provider is configured")
    func detectsAIConfigurationState() throws {
        let storage = InMemoryAPIKeyStorage()

        // Default hosted provider without an API key is not configured
        let openRouter = AIAgentConfiguration(preset: .openRouter)
        #expect(!openRouter.isConfigured(using: storage))

        // Saving an API key configures the hosted provider
        try storage.saveAPIKey("sk-or-v1-abc", for: AIAgentSettingsStore.keychainAccount(for: .openRouter))
        #expect(openRouter.isConfigured(using: storage))

        // Switching to another hosted provider without a key is unconfigured again
        let anthropic = AIAgentConfiguration(preset: .anthropic)
        #expect(!anthropic.isConfigured(using: storage))

        // Local Ollama does not require an API key, as long as endpoint and model are set
        let ollama = AIAgentConfiguration(preset: .ollama)
        #expect(ollama.isConfigured(using: storage))

        var emptyModelOllama = AIAgentConfiguration(preset: .ollama)
        emptyModelOllama.model = "   "
        #expect(!emptyModelOllama.isConfigured(using: storage))
    }

    @Test("Excludes AI slash and palette commands when plugin manager is created without AI")
    func excludesAICommandsWhenUnconfigured() {
        let manager = BiseoPluginManager.makeDefault(includeAI: false)
        #expect(!manager.registeredPlugins.contains(where: { $0.id == AIBiseoPlugin.pluginID }))
        #expect(manager.slashCommands.matching(query: "ai").isEmpty)
        #expect(manager.paletteCommands.allCommands().filter { $0.pluginID == AIBiseoPlugin.pluginID }.isEmpty)
        #expect(!manager.slashCommands.allCommands().isEmpty)
        #expect(!manager.paletteCommands.allCommands().isEmpty)

        // Registering AIBiseoPlugin restores AI commands; unregistering removes them again
        manager.register(AIBiseoPlugin())
        #expect(!manager.slashCommands.matching(query: "ai").isEmpty)
        #expect(!manager.paletteCommands.allCommands().filter { $0.pluginID == AIBiseoPlugin.pluginID }.isEmpty)

        manager.unregister(pluginID: AIBiseoPlugin.pluginID)
        #expect(manager.slashCommands.matching(query: "ai").isEmpty)
        #expect(manager.paletteCommands.allCommands().filter { $0.pluginID == AIBiseoPlugin.pluginID }.isEmpty)
    }
}
