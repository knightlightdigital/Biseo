import BiseoCore
import Foundation
import Testing

private final class InMemoryUnsplashKeyStorage: APIKeyStorage, @unchecked Sendable {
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

private final class RecordingUnsplashTransport: UnsplashHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    let handler: @Sendable (URLRequest) -> (Data, Int, [String: String])

    init(handler: @escaping @Sendable (URLRequest) -> (Data, Int, [String: String])) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { _requests }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock {
            _requests.append(request)
        }

        let (data, status, headers) = handler(request)
        let url = request.url ?? URL(string: UnsplashConfiguration.defaultBaseURL)!
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        return (data, http)
    }
}

private let samplePhotoJSON = """
{
  "id": "abc123XYZ",
  "width": 4000,
  "height": 2667,
  "description": "Snowy mountain peak at sunrise",
  "alt_description": "snow-covered mountain under orange sky",
  "urls": {
    "raw": "https://images.unsplash.com/photo-abc?raw=1",
    "full": "https://images.unsplash.com/photo-abc?full=1",
    "regular": "https://images.unsplash.com/photo-abc?w=1080&fm=jpg",
    "small": "https://images.unsplash.com/photo-abc?w=400&fm=jpg",
    "thumb": "https://images.unsplash.com/photo-abc?w=200&fm=jpg"
  },
  "links": {
    "html": "https://unsplash.com/photos/abc123XYZ",
    "download_location": "https://api.unsplash.com/photos/abc123XYZ/download?ixid=test123"
  },
  "user": {
    "name": "Annie Spratt",
    "username": "anniespratt",
    "links": {
      "html": "https://unsplash.com/@anniespratt"
    }
  }
}
"""

@Suite("Unsplash Plugin & API Client Tests")
struct UnsplashPluginTests {
    @Test("UnsplashClient sends Client-ID auth, Accept-Version v1, and query params for search")
    func searchRequestAndResponseParsing() async throws {
        let storage = InMemoryUnsplashKeyStorage()
        try storage.saveAPIKey("unsplash-access-key-123", for: UnsplashSettingsStore.apiKeyAccount)

        let transport = RecordingUnsplashTransport { _ in
            let json = """
            {
              "total": 1,
              "total_pages": 1,
              "results": [\(samplePhotoJSON)]
            }
            """
            return (Data(json.utf8), 200, ["Content-Type": "application/json"])
        }

        let client = UnsplashClient(transport: transport, keyStorage: storage)
        let config = UnsplashConfiguration(
            orientation: .landscape,
            contentFilter: .high,
            imageQuality: .regular
        )

        let photos = try await client.searchPhotos(query: "mountains", configuration: config, perPage: 6, page: 2)
        #expect(photos.count == 1)
        let photo = try #require(photos.first)
        #expect(photo.id == "abc123XYZ")
        #expect(photo.displayAltText == "snow-covered mountain under orange sky")
        #expect(photo.authorName == "Annie Spratt")
        #expect(photo.authorUsername == "anniespratt")
        #expect(photo.imageURL(for: .regular) == "https://images.unsplash.com/photo-abc?w=1080&fm=jpg")
        #expect(photo.resolvedAuthorProfileURL == "https://unsplash.com/@anniespratt?utm_source=biseo&utm_medium=referral")

        let req = try #require(transport.requests.first)
        #expect(req.httpMethod == "GET")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Client-ID unsplash-access-key-123")
        #expect(req.value(forHTTPHeaderField: "Accept-Version") == "v1")
        #expect(req.value(forHTTPHeaderField: "Accept") == "application/json")

        let url = try #require(req.url)
        #expect(url.path == "/search/photos")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["query"] == "mountains")
        #expect(items["per_page"] == "6")
        #expect(items["page"] == "2")
        #expect(items["orientation"] == "landscape")
        #expect(items["content_filter"] == "high")
    }

    @Test("UnsplashClient triggers download_location with Client-ID only on matching API host")
    func triggerDownloadComplianceAndHostCheck() async throws {
        let storage = InMemoryUnsplashKeyStorage()
        try storage.saveAPIKey("secret-client-id", for: UnsplashSettingsStore.apiKeyAccount)

        let transport = RecordingUnsplashTransport { _ in
            (Data(#"{"url":"https://images.unsplash.com/photo-abc"}"#.utf8), 200, ["Content-Type": "application/json"])
        }

        let client = UnsplashClient(transport: transport, keyStorage: storage)
        let config = UnsplashConfiguration()

        // Valid Unsplash API download_location triggers event with auth
        let validPhoto = UnsplashPhoto(
            id: "abc123XYZ",
            altDescription: "mountain peak",
            urls: UnsplashPhotoURLs(regular: "https://images.unsplash.com/photo-abc?w=1080"),
            downloadLocation: "https://api.unsplash.com/photos/abc123XYZ/download?ixid=test123",
            authorName: "Annie Spratt",
            authorUsername: "anniespratt"
        )
        let triggered = await client.triggerDownload(for: validPhoto, configuration: config)
        #expect(triggered == true)
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].url?.host == "api.unsplash.com")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Client-ID secret-client-id")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Accept-Version") == "v1")

        // Cross-host download_location must NOT receive Authorization header
        let crossHostPhoto = UnsplashPhoto(
            id: "evil",
            urls: UnsplashPhotoURLs(regular: "https://images.unsplash.com/photo-evil"),
            downloadLocation: "https://evil.example.com/steal-key",
            authorName: "Other",
            authorUsername: "other"
        )
        let blocked = await client.triggerDownload(for: crossHostPhoto, configuration: config)
        #expect(blocked == false)
        #expect(transport.requests.count == 1)
    }

    @Test("UnsplashClient rejects missing Access Key, empty query, and surfaces HTTP errors")
    func errorHandling() async throws {
        let storage = InMemoryUnsplashKeyStorage()
        let transport = RecordingUnsplashTransport { _ in
            (Data(#"{"errors":["OAuth error: The access token is invalid"]}"#.utf8), 401, ["Content-Type": "application/json"])
        }
        let client = UnsplashClient(transport: transport, keyStorage: storage)
        let config = UnsplashConfiguration()

        // 1. Empty query
        do {
            _ = try await client.searchPhotos(query: "   ", configuration: config, accessKeyOverride: "key")
            Issue.record("Expected emptyQuery error")
        } catch let error as UnsplashError {
            if case .emptyQuery = error { } else { Issue.record("Expected emptyQuery, got \(error)") }
        }

        // 2. Missing key
        do {
            _ = try await client.searchPhotos(query: "forest", configuration: config)
            Issue.record("Expected missingAccessKey error")
        } catch let error as UnsplashError {
            if case .missingAccessKey = error { } else { Issue.record("Expected missingAccessKey, got \(error)") }
        }

        // 3. HTTP 401
        do {
            _ = try await client.searchPhotos(query: "forest", configuration: config, accessKeyOverride: "bad-key")
            Issue.record("Expected HTTP 401 error")
        } catch let error as UnsplashError {
            #expect(error.localizedDescription.contains("401"))
            #expect(error.localizedDescription.contains("The access token is invalid"))
        }
    }

    @Test("UnsplashBiseoPlugin hotlinks original Unsplash URLs, triggers downloads, and always attributes photographer and Unsplash")
    func pluginEndToEndCompliance() async throws {
        let storage = InMemoryUnsplashKeyStorage()
        try storage.saveAPIKey("live-unsplash-key", for: UnsplashSettingsStore.apiKeyAccount)

        let transport = RecordingUnsplashTransport { request in
            let path = request.url?.path ?? ""
            if path == "/search/photos" {
                let json = #"{"total":1,"total_pages":1,"results":[\#(samplePhotoJSON)]}"#
                return (Data(json.utf8), 200, ["Content-Type": "application/json"])
            }
            if path == "/photos/random" {
                return (Data(samplePhotoJSON.utf8), 200, ["Content-Type": "application/json"])
            }
            if path.hasSuffix("/download") {
                return (Data(#"{"url":"https://images.unsplash.com/photo-abc"}"#.utf8), 200, ["Content-Type": "application/json"])
            }
            Issue.record("Unexpected request URL (must hotlink, not download image bytes): \(request.url?.absoluteString ?? "nil")")
            return (Data(), 404, [:])
        }

        let unsplashClient = UnsplashClient(transport: transport, keyStorage: storage)
        let plugin = UnsplashBiseoPlugin(
            client: unsplashClient,
            configurationProvider: { UnsplashConfiguration(imageQuality: .regular) }
        )

        let manager = BiseoPluginManager.makeDefault(includeAI: false)
        #expect(!manager.isRegistered(pluginID: UnsplashBiseoPlugin.pluginID))
        #expect(manager.slashCommands.command(forTrigger: "unsplash") == nil)

        manager.register(plugin)
        #expect(manager.isRegistered(pluginID: UnsplashBiseoPlugin.pluginID))
        #expect(manager.slashCommands(forPluginID: UnsplashBiseoPlugin.pluginID).count == 3)
        #expect(manager.paletteCommands(forPluginID: UnsplashBiseoPlugin.pluginID).count == 3)

        let aiClient = AIAgentClient(keyStorage: storage)
        let slashCtx = SlashCommandContext(
            noteTitle: "Travel Journal",
            noteBody: "",
            noteRelativePath: "Travel Journal.md",
            arguments: "mountains",
            aiConfiguration: AIAgentConfiguration(),
            aiClient: aiClient,
            saveAttachment: { _, _, _ in
                Issue.record("Unsplash plugin must hotlink original Unsplash URLs, never save local attachments")
                return "attachments/should-not-happen.jpg"
            }
        )

        let expectedMarkdown = """
        ![snow-covered mountain under orange sky](https://images.unsplash.com/photo-abc?w=1080&fm=jpg)
        _Photo by [Annie Spratt](https://unsplash.com/@anniespratt?utm_source=biseo&utm_medium=referral) on [Unsplash](https://unsplash.com/?utm_source=biseo&utm_medium=referral)_
        """

        // 1. /unsplash hotlinks original URL + mandatory attribution + triggers download_location
        let searchCmd = try #require(manager.slashCommands.command(forTrigger: "unsplash"))
        let searchResult = try await searchCmd.handler(slashCtx)
        #expect(searchResult == .insertMarkdown(expectedMarkdown))

        let downloadPingsAfterSearch = transport.requests.filter { $0.url?.path.hasSuffix("/download") == true }
        #expect(downloadPingsAfterSearch.count == 1)

        // 2. /unsplashrandom hotlinks original URL + mandatory attribution + triggers download_location
        let randomCmd = try #require(manager.slashCommands.command(forTrigger: "unsplashrandom"))
        let randomResult = try await randomCmd.handler(slashCtx)
        #expect(randomResult == .insertMarkdown(expectedMarkdown))

        let downloadPingsAfterRandom = transport.requests.filter { $0.url?.path.hasSuffix("/download") == true }
        #expect(downloadPingsAfterRandom.count == 2)

        // 3. /unsplashpick opens the visual picker
        let pickCmd = try #require(manager.slashCommands.command(forTrigger: "unsplashpick"))
        let pickResult = try await pickCmd.handler(slashCtx)
        #expect(pickResult == .applyFormat(.unsplashPicker))

        // Unregistering cleans up all Unsplash commands without touching core commands
        manager.unregister(pluginID: UnsplashBiseoPlugin.pluginID)
        #expect(manager.slashCommands.command(forTrigger: "unsplash") == nil)
        #expect(manager.paletteCommands(forPluginID: UnsplashBiseoPlugin.pluginID).isEmpty)
        #expect(manager.isRegistered(pluginID: CoreBiseoPlugin.pluginID))
    }

    @Test("UnsplashSettingsStore persists and loads configuration cleanly")
    func settingsStoreRoundTrip() throws {
        let suiteName = "biseo.test.unsplash.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let custom = UnsplashConfiguration(
            baseURL: "https://proxy.example.com/unsplash/",
            orientation: .portrait,
            contentFilter: .high,
            imageQuality: .full
        )
        UnsplashSettingsStore.saveConfiguration(custom, to: defaults)
        let loaded = UnsplashSettingsStore.loadConfiguration(from: defaults)
        #expect(loaded == custom)
        #expect(loaded.resolvedBaseURL == "https://proxy.example.com/unsplash")
    }
}
