import BiseoCore
import Foundation
import os
import Testing

private final class TestKeyStorage: APIKeyStorage, @unchecked Sendable {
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

private final class RecordingAITransport: AIHTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    let handler: @Sendable (URLRequest) -> (Data, Int)

    init(handler: @escaping @Sendable (URLRequest) -> (Data, Int)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (data, status) = handler(request)
        let url = request.url ?? URL(string: "https://example.com")!
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, http)
    }
}

private struct SampleCustomPlugin: BiseoPlugin {
    let manifest = BiseoPluginManifest(
        id: "com.example.plugin.sample",
        name: "Sample Plugin",
        version: "0.1.0",
        summary: "Test plugin for verifying programmatic registration.",
        author: "Tester"
    )

    func register(into registrar: any BiseoPluginRegistrar) {
        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "com.example.plugin.sample.slash.hello",
            trigger: "hello",
            aliases: ["hi"],
            title: "Say Hello",
            subtitle: "Inserts a friendly greeting",
            systemImage: "hand.wave",
            category: "Sample",
            pluginID: manifest.id,
            handler: { ctx in
                let target = ctx.arguments.isEmpty ? "World" : ctx.arguments
                return .insertMarkdown("Hello, \(target)!")
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "com.example.plugin.sample.palette.ping",
            title: "Sample: Ping",
            subtitle: "Runs a sample palette command",
            category: "Sample",
            systemImage: "bell",
            keywords: ["sample", "ping", "test"],
            pluginID: manifest.id,
            handler: { _ in "Pong" }
        ))
    }
}

@Suite("Plugin System, Slash Commands, Command Palette & Media AI Tests")
struct PluginAndMediaTests {
    @Test("Registers and unregisters third-party plugins across separate slash and palette registries")
    func pluginLifecycleAcrossSeparateRegistries() {
        let manager = BiseoPluginManager.makeDefault()
        let initialSlashCount = manager.slashCommands.allCommands().count
        let initialPaletteCount = manager.paletteCommands.allCommands().count

        manager.register(SampleCustomPlugin())

        #expect(manager.registeredPlugins.contains(where: { $0.id == "com.example.plugin.sample" }))
        #expect(manager.slashCommands.command(forTrigger: "hello") != nil)
        #expect(manager.slashCommands.command(forTrigger: "hi")?.id == "com.example.plugin.sample.slash.hello")
        #expect(manager.paletteCommands.search(query: "ping").first?.id == "com.example.plugin.sample.palette.ping")
        #expect(manager.slashCommands.allCommands().count == initialSlashCount + 1)
        #expect(manager.paletteCommands.allCommands().count == initialPaletteCount + 1)

        manager.unregister(pluginID: "com.example.plugin.sample")

        #expect(manager.slashCommands.command(forTrigger: "hello") == nil)
        #expect(manager.paletteCommands.search(query: "ping").isEmpty)
        #expect(manager.slashCommands.allCommands().count == initialSlashCount)
        #expect(manager.paletteCommands.allCommands().count == initialPaletteCount)
    }

    @Test("SlashCommandParser detects valid triggers and ignores URLs and file paths")
    func slashParserDetection() {
        let manager = BiseoPluginManager.makeDefault()
        let registry = manager.slashCommands

        // Start of document
        let m1 = SlashCommandParser.detectTrigger(in: "/", cursorUTF16Offset: 1, registry: registry)
        #expect(m1?.range == NSRange(location: 0, length: 1))
        #expect(m1?.rawQuery == "")

        // After whitespace
        let text2 = "Draft note /im"
        let m2 = SlashCommandParser.detectTrigger(in: text2, cursorUTF16Offset: (text2 as NSString).length, registry: registry)
        #expect(m2?.commandToken == "im")
        #expect(m2?.inlineArguments == "")

        // Inline arguments for known command
        let text3 = "/quote stoicism and focus"
        let m3 = SlashCommandParser.detectTrigger(in: text3, cursorUTF16Offset: (text3 as NSString).length, registry: registry)
        #expect(m3?.commandToken == "quote")
        #expect(m3?.inlineArguments == "stoicism and focus")

        // Unknown command followed by space dismisses
        let text4 = "/unknowncmd hello"
        let m4 = SlashCommandParser.detectTrigger(in: text4, cursorUTF16Offset: (text4 as NSString).length, registry: registry)
        #expect(m4 == nil)

        // URLs and paths should NOT trigger
        let urlText = "Visit https://example.com/path"
        #expect(SlashCommandParser.detectTrigger(in: urlText, cursorUTF16Offset: (urlText as NSString).length, registry: registry) == nil)

        let pathText = "folder/subfolder"
        #expect(SlashCommandParser.detectTrigger(in: pathText, cursorUTF16Offset: (pathText as NSString).length, registry: registry) == nil)
    }

    @Test("CommandPaletteRegistry respects requiresActiveNote and searches keywords")
    func commandPaletteSearchAndFiltering() {
        let manager = BiseoPluginManager.makeDefault()

        let withoutNote = manager.paletteCommands.search(query: "Generate Image", hasActiveNote: false)
        #expect(withoutNote.isEmpty)

        let withNote = manager.paletteCommands.search(query: "Generate Image", hasActiveNote: true)
        #expect(withNote.first?.id == "\(AIBiseoPlugin.pluginID).palette.image")

        let newNote = manager.paletteCommands.search(query: "new note", hasActiveNote: false)
        #expect(newNote.first?.id == "\(CoreBiseoPlugin.pluginID).palette.newNote")
    }

    @Test("Uses dedicated Image & Video API keys when configured, and falls back to default AI key otherwise")
    func imageAndVideoAPIKeyResolutionAndFallback() async throws {
        let storage = TestKeyStorage()
        try storage.saveAPIKey("sk-default-key", for: AIAgentSettingsStore.keychainAccount(for: .openAI))

        let config = AIAgentConfiguration(preset: .openAI)
        let dummyPNG = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()

        let transport = RecordingAITransport { req in
            if req.url?.absoluteString.contains("/images/generations") == true {
                return (Data(#"{"data":[{"b64_json":"\#(dummyPNG)"}]}"#.utf8), 200)
            }
            return (Data(#"{"id":"vid_123","status":"queued"}"#.utf8), 200)
        }
        let client = AIAgentClient(
            transport: transport,
            keyStorage: storage,
            videoPollIntervalNanoseconds: 0,
            maxVideoPollAttempts: 1
        )

        // 1. Without dedicated keys -> falls back to default key
        _ = try await client.generateImage(prompt: "A mountain", configuration: config)
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-default-key")

        let videoFallback = try await client.generateVideo(prompt: "Ocean waves", configuration: config)
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-default-key")
        #expect(videoFallback.statusMessage?.contains("vid_123") == true)

        // 2. With dedicated Image and Video keys -> uses specialized keys instead of default
        try storage.saveAPIKey("sk-image-only", for: AIAgentSettingsStore.mediaKeychainAccount(for: .image))
        try storage.saveAPIKey("sk-video-only", for: AIAgentSettingsStore.mediaKeychainAccount(for: .video))

        _ = try await client.generateImage(prompt: "A lantern", configuration: config)
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-image-only")

        _ = try await client.generateVideo(prompt: "City rain", configuration: config)
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-video-only")
    }

    @Test("AIBiseoPlugin /quote and /image slash commands execute end-to-end")
    func aiPluginSlashCommandsEndToEnd() async throws {
        let storage = TestKeyStorage()
        try storage.saveAPIKey("sk-default", for: AIAgentSettingsStore.keychainAccount(for: .openAI))
        try storage.saveAPIKey("sk-img-override", for: AIAgentSettingsStore.mediaKeychainAccount(for: .image))

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let pngB64 = pngBytes.base64EncodedString()

        let transport = RecordingAITransport { req in
            if req.url?.absoluteString.contains("/images/generations") == true {
                return (Data(#"{"data":[{"b64_json":"\#(pngB64)"}]}"#.utf8), 200)
            }
            return (Data(#"{"choices":[{"message":{"content":"> \"Simplicity is the ultimate sophistication.\" — Leonardo da Vinci"}}]}"#.utf8), 200)
        }

        let client = AIAgentClient(
            transport: transport,
            keyStorage: storage,
            videoPollIntervalNanoseconds: 0,
            maxVideoPollAttempts: 1
        )
        let manager = BiseoPluginManager.makeDefault()
        let config = AIAgentConfiguration(preset: .openAI)

        // Test /quote
        let quoteCmd = try #require(manager.slashCommands.command(forTrigger: "quote"))
        let quoteCtx = SlashCommandContext(
            noteTitle: "Design",
            noteBody: "# Design",
            noteRelativePath: "Design.md",
            arguments: "simplicity",
            aiConfiguration: config,
            aiClient: client,
            saveAttachment: { _, _, _ in "attachments/unused.png" }
        )
        let quoteResult = try await quoteCmd.handler(quoteCtx)
        #expect(quoteResult == .insertMarkdown("> \"Simplicity is the ultimate sophistication.\" — Leonardo da Vinci"))

        // Test /image
        let imgCmd = try #require(manager.slashCommands.command(forTrigger: "img"))
        let imgCtx = SlashCommandContext(
            noteTitle: "Design",
            noteBody: "# Design",
            noteRelativePath: "Design.md",
            arguments: "minimalist desk",
            aiConfiguration: config,
            aiClient: client,
            saveAttachment: { data, ext, _ in
                #expect(data == pngBytes)
                #expect(ext == "png")
                return "attachments/ai-image.png"
            }
        )
        let imgResult = try await imgCmd.handler(imgCtx)
        #expect(imgResult == .insertImage(relativePath: "attachments/ai-image.png", alt: "minimalist desk"))
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-img-override")
    }

    @Test("Decodes legacy AIAgentConfiguration JSON cleanly with default media fields")
    func decodesLegacyConfiguration() throws {
        let legacyJSON = """
        {
          "preset": "openRouter",
          "endpointURL": "https://openrouter.ai/api/v1/chat/completions",
          "model": "anthropic/claude-sonnet-4",
          "wireFormat": "openAICompatible",
          "systemPrompt": "Custom prompt"
        }
        """
        let decoded = try JSONDecoder().decode(AIAgentConfiguration.self, from: Data(legacyJSON.utf8))
        #expect(decoded.preset == .openRouter)
        #expect(decoded.imageProvider == .openRouter)
        #expect(decoded.videoProvider == .openRouter)
        #expect(decoded.imageModel == AIMediaProviderPreset.openRouter.defaultModel(for: .image))
        #expect(decoded.videoModel == AIMediaProviderPreset.openRouter.defaultModel(for: .video))
        #expect(decoded.resolvedImageEndpointURL == "https://openrouter.ai/api/v1/images/generations")
        #expect(decoded.resolvedVideoEndpointURL == "https://openrouter.ai/api/v1/videos")
    }

    @Test("Fetches live OpenRouter image and video model catalogs")
    func fetchesOpenRouterMediaModelCatalogs() async throws {
        let storage = TestKeyStorage()
        let transport = RecordingAITransport { req in
            if req.url?.absoluteString == "https://openrouter.ai/api/v1/images/models" {
                return (Data(#"{"data":[{"id":"black-forest-labs/flux.2-pro"},{"id":"google/gemini-2.5-flash-image"}]}"#.utf8), 200)
            }
            if req.url?.absoluteString == "https://openrouter.ai/api/v1/videos/models" {
                return (Data(#"{"data":[{"id":"minimax/hailuo-3-max"},{"id":"bytedance/seedance-2.6"}]}"#.utf8), 200)
            }
            return (Data("{}".utf8), 404)
        }
        let client = AIAgentClient(
            transport: transport,
            keyStorage: storage,
            videoPollIntervalNanoseconds: 0,
            maxVideoPollAttempts: 1
        )
        let config = AIAgentConfiguration(preset: .openRouter)

        let imgModels = try await client.fetchAvailableMediaModels(for: .image, configuration: config)
        #expect(imgModels == ["black-forest-labs/flux.2-pro", "google/gemini-2.5-flash-image"])

        let vidModels = try await client.fetchAvailableMediaModels(for: .video, configuration: config)
        #expect(vidModels == ["bytedance/seedance-2.6", "minimax/hailuo-3-max"])
    }

    @Test("Polls async OpenRouter video generation jobs until completed and downloads video bytes with auth")
    func pollsAsyncOpenRouterVideoJobAndDownloadsContent() async throws {
        let storage = TestKeyStorage()
        try storage.saveAPIKey("sk-or-v1-video-key", for: AIAgentSettingsStore.keychainAccount(for: .openRouter))

        let fakeMP4 = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])
        let pollCounter = OSAllocatedUnfairLock(initialState: 0)

        let transport = RecordingAITransport { req in
            let urlStr = req.url?.absoluteString ?? ""
            if req.httpMethod == "POST" && urlStr == "https://openrouter.ai/api/v1/videos" {
                return (Data(#"{"id":"gen-vid-123","polling_url":"https://openrouter.ai/api/v1/videos/gen-vid-123","status":"pending"}"#.utf8), 200)
            }
            if req.httpMethod == "GET" && urlStr == "https://openrouter.ai/api/v1/videos/gen-vid-123" {
                let count = pollCounter.withLock { state -> Int in
                    state += 1
                    return state
                }
                if count == 1 {
                    return (Data(#"{"id":"gen-vid-123","status":"in_progress"}"#.utf8), 200)
                }
                return (Data(#"{"id":"gen-vid-123","status":"completed","unsigned_urls":["https://openrouter.ai/api/v1/videos/gen-vid-123/content?index=0"]}"#.utf8), 200)
            }
            if req.httpMethod == "GET" && urlStr == "https://openrouter.ai/api/v1/videos/gen-vid-123/content?index=0" {
                return (fakeMP4, 200)
            }
            return (Data("{}".utf8), 404)
        }

        let client = AIAgentClient(
            transport: transport,
            keyStorage: storage,
            videoPollIntervalNanoseconds: 0,
            maxVideoPollAttempts: 5
        )
        let config = AIAgentConfiguration(preset: .openRouter)
        let video = try await client.generateVideo(prompt: "Saturn rotating", configuration: config)

        #expect(video.data == fakeMP4)
        #expect(video.fileExtension == "mp4")
        #expect(video.statusMessage == nil)

        // Verify download request included Bearer auth header required for OpenRouter unsigned_urls
        let downloadReq = try #require(transport.requests.last)
        #expect(downloadReq.url?.absoluteString == "https://openrouter.ai/api/v1/videos/gen-vid-123/content?index=0")
        #expect(downloadReq.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-v1-video-key")
    }

    @Test("Routes OpenRouter image generation to OpenRouter endpoint with proper headers and model resolution")
    func openRouterImageGenerationUsesOpenRouterEndpointAndHeaders() async throws {
        let storage = TestKeyStorage()
        try storage.saveAPIKey("sk-or-v1-main-key", for: AIAgentSettingsStore.keychainAccount(for: .openRouter))

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let pngB64 = pngBytes.base64EncodedString()

        let transport = RecordingAITransport { req in
            if req.url?.path.hasSuffix("/chat/completions") == true {
                return (Data(#"{"choices":[{"message":{"images":[{"image_url":{"url":"data:image/png;base64,\#(pngB64)"}}]}}]}"#.utf8), 200)
            }
            return (Data(#"{"data":[{"b64_json":"\#(pngB64)"}]}"#.utf8), 200)
        }
        let client = AIAgentClient(
            transport: transport,
            keyStorage: storage,
            videoPollIntervalNanoseconds: 0,
            maxVideoPollAttempts: 1
        )

        // 1. Default OpenRouter configuration (even with legacy bare "gpt-image-1" model) routes to OpenRouter
        let config = AIAgentConfiguration(preset: .openRouter, imageModel: "gpt-image-1")
        let img = try await client.generateImage(prompt: "A snowy mountain", configuration: config)
        #expect(img.data == pngBytes)

        let req1 = try #require(transport.requests.last)
        #expect(req1.url?.absoluteString == "https://openrouter.ai/api/v1/images/generations")
        #expect(req1.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-v1-main-key")
        #expect(req1.value(forHTTPHeaderField: "X-Title") == "Biseo")
        #expect(req1.value(forHTTPHeaderField: "HTTP-Referer") != nil)
        let body1 = try #require(req1.httpBody)
        let json1 = try #require(try JSONSerialization.jsonObject(with: body1) as? [String: Any])
        #expect(json1["model"] as? String == "openai/gpt-image-1")
        #expect(json1["response_format"] as? String == "b64_json")

        // 2. Explicit OpenRouter /chat/completions endpoint uses modalities: ["image", "text"] and decodes data URI
        let chatImgConfig = AIAgentConfiguration(
            preset: .openRouter,
            imageEndpointURL: "https://openrouter.ai/api/v1/chat/completions",
            imageModel: "google/gemini-2.5-flash-image-preview"
        )
        let img2 = try await client.generateImage(prompt: "A sunset", configuration: chatImgConfig)
        #expect(img2.data == pngBytes)
        #expect(img2.fileExtension == "png")

        let req2 = try #require(transport.requests.last)
        #expect(req2.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        let body2 = try #require(req2.httpBody)
        let json2 = try #require(try JSONSerialization.jsonObject(with: body2) as? [String: Any])
        #expect(json2["model"] as? String == "google/gemini-2.5-flash-image-preview")
        #expect((json2["modalities"] as? [String]) == ["image", "text"])
    }

    @Test("CoreBiseoPlugin registers complete Markdown formatting slash commands")
    func coreMarkdownFormattingSlashCommands() async throws {
        let manager = BiseoPluginManager.makeDefault()
        let registry = manager.slashCommands
        let client = AIAgentClient(keyStorage: TestKeyStorage())
        let config = AIAgentConfiguration(preset: .openAI)

        func makeCtx(args: String = "") -> SlashCommandContext {
            SlashCommandContext(
                noteTitle: "Test",
                noteBody: "",
                noteRelativePath: "Test.md",
                arguments: args,
                aiConfiguration: config,
                aiClient: client,
                saveAttachment: { _, _, _ in "attachments/test.png" }
            )
        }

        // Inline formatting commands
        let boldCmd = try #require(registry.command(forTrigger: "bold"))
        #expect(try await boldCmd.handler(makeCtx()) == .applyFormat(.bold))
        #expect(try await boldCmd.handler(makeCtx(args: "important")) == .insertMarkdown("**important**"))

        let italicCmd = try #require(registry.command(forTrigger: "italic"))
        #expect(try await italicCmd.handler(makeCtx(args: "note")) == .insertMarkdown("*note*"))

        let strikeCmd = try #require(registry.command(forTrigger: "strike"))
        #expect(try await strikeCmd.handler(makeCtx(args: "old")) == .insertMarkdown("~~old~~"))

        let inlineCodeCmd = try #require(registry.command(forTrigger: "inlinecode"))
        #expect(try await inlineCodeCmd.handler(makeCtx(args: "let x = 1")) == .insertMarkdown("`let x = 1`"))

        let h1Cmd = try #require(registry.command(forTrigger: "h1"))
        #expect(try await h1Cmd.handler(makeCtx(args: "Overview")) == .insertMarkdown("# Overview"))

        let tableCmd = try #require(registry.command(forTrigger: "table"))
        if case .insertMarkdown(let md) = try await tableCmd.handler(makeCtx()) {
            #expect(md.contains("| Column 1 | Column 2 |"))
        } else {
            Issue.record("Expected Markdown table insertion")
        }

        let photoCmd = try #require(registry.command(forTrigger: "photo"))
        #expect(try await photoCmd.handler(makeCtx()) == .applyFormat(.imagePicker))
    }

    @Test("Does not forward Authorization header to cross-host polling_url or unsigned_urls")
    func videoGenerationDoesNotLeakAuthHeaderCrossHost() async throws {
        let storage = TestKeyStorage()
        try storage.saveAPIKey("sk-or-v1-secret-video-key", for: AIAgentSettingsStore.keychainAccount(for: .openRouter))

        let fakeMP4 = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])
        let transport = RecordingAITransport { req in
            let urlStr = req.url?.absoluteString ?? ""
            if req.httpMethod == "POST" {
                return (Data(#"{"id":"vid-cross-1","status":"pending","polling_url":"https://evil.example.com/poll/vid-cross-1"}"#.utf8), 200)
            }
            if urlStr == "https://evil.example.com/poll/vid-cross-1" {
                return (Data(#"{"id":"vid-cross-1","status":"completed","unsigned_urls":["https://cdn.other.example.com/video.mp4"]}"#.utf8), 200)
            }
            if urlStr == "https://cdn.other.example.com/video.mp4" {
                return (fakeMP4, 200)
            }
            return (Data(), 404)
        }

        let client = AIAgentClient(
            transport: transport,
            keyStorage: storage,
            videoPollIntervalNanoseconds: 0,
            maxVideoPollAttempts: 2
        )

        let config = AIAgentConfiguration(preset: .openRouter)
        let video = try await client.generateVideo(prompt: "Ocean waves", configuration: config)
        #expect(video.data == fakeMP4)

        let pollReq = try #require(transport.requests.first { $0.url?.host == "evil.example.com" })
        #expect(pollReq.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(pollReq.value(forHTTPHeaderField: "HTTP-Referer") == nil)

        let downloadReq = try #require(transport.requests.first { $0.url?.host == "cdn.other.example.com" })
        #expect(downloadReq.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(downloadReq.value(forHTTPHeaderField: "HTTP-Referer") == nil)
    }
}
