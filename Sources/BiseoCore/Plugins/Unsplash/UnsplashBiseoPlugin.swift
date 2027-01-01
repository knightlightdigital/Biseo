import Foundation

/// Optional Unsplash plugin implemented using the standard `BiseoPlugin` protocol.
///
/// Complies with Unsplash API production guidelines:
/// - Hotlinks photos directly to their original Unsplash image URLs (never re-hosts or saves locally).
/// - Triggers Unsplash's `links.download_location` endpoint whenever a photo is inserted.
/// - Always attributes the photographer's full name and Unsplash with UTM referral links.
public struct UnsplashBiseoPlugin: BiseoPlugin {
    public static let pluginID = "com.biseo.plugin.unsplash"

    public let manifest = BiseoPluginManifest(
        id: UnsplashBiseoPlugin.pluginID,
        name: "Unsplash",
        version: "1.0.0",
        summary: "Search, browse, and hotlink high-resolution photography from Unsplash with photographer attribution.",
        author: "Biseo",
        systemImage: "photo.stack",
        isCore: false,
        isBuiltIn: true
    )

    private let client: UnsplashClient
    private let configurationProvider: @Sendable () -> UnsplashConfiguration

    public init(
        client: UnsplashClient = UnsplashClient(),
        configurationProvider: @escaping @Sendable () -> UnsplashConfiguration = {
            UnsplashSettingsStore.loadConfiguration()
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
            trigger: "unsplash",
            aliases: ["stock", "uphoto"],
            title: "Unsplash Photo",
            subtitle: "Search Unsplash and insert the top matching hotlinked photo with attribution",
            systemImage: "photo.stack",
            category: "Unsplash",
            pluginID: Self.pluginID,
            argumentPrompt: "What photo would you like to search on Unsplash?",
            handler: { ctx in
                let query = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let config = configProvider()
                let photos = try await client.searchPhotos(query: query, configuration: config, perPage: 1)
                guard let photo = photos.first else {
                    return .message(UnsplashError.noResults(query).localizedDescription)
                }
                let markdown = try await Self.prepareHotlinkedMarkdown(
                    photo: photo,
                    client: client,
                    configuration: config
                )
                return .insertMarkdown(markdown)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.random",
            trigger: "unsplashrandom",
            aliases: ["urand", "randomphoto"],
            title: "Unsplash Random Photo",
            subtitle: "Insert a random hotlinked Unsplash photo (optionally filtered by topic)",
            systemImage: "dice",
            category: "Unsplash",
            pluginID: Self.pluginID,
            handler: { ctx in
                let topic = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let config = configProvider()
                let photo = try await client.randomPhoto(
                    query: topic.isEmpty ? nil : topic,
                    configuration: config
                )
                let markdown = try await Self.prepareHotlinkedMarkdown(
                    photo: photo,
                    client: client,
                    configuration: config
                )
                return .insertMarkdown(markdown)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.pick",
            trigger: "unsplashpick",
            aliases: ["unsplashbrowse", "upick"],
            title: "Unsplash Browse & Pick",
            subtitle: "Open the Unsplash photo browser to preview and choose an image",
            systemImage: "photo.on.rectangle.angled",
            category: "Unsplash",
            pluginID: Self.pluginID,
            handler: { _ in
                .applyFormat(.unsplashPicker)
            }
        ))
    }

    // MARK: - Command Palette Commands

    private func registerPaletteCommands(into registrar: any BiseoPluginRegistrar) {
        let client = self.client
        let configProvider = self.configurationProvider

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.browse",
            title: "Unsplash: Browse & Insert Photo...",
            subtitle: "Search Unsplash visually and insert a hotlinked photo into the active note",
            category: "Unsplash",
            systemImage: "photo.on.rectangle.angled",
            keywords: ["unsplash", "browse", "gallery", "picker", "image", "photo", "stock"],
            requiresActiveNote: true,
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run {
                    ctx.performAppAction(.openUnsplashPicker)
                }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.search",
            title: "Unsplash: Insert Top Photo...",
            subtitle: "Search Unsplash and insert the top matching hotlinked photo into the active note",
            category: "Unsplash",
            systemImage: "photo.stack",
            keywords: ["unsplash", "image", "photo", "picture", "stock", "search", "insert"],
            requiresActiveNote: true,
            inputPrompt: "Search Unsplash for a photo...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let query = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let config = configProvider()
                let photos = try await client.searchPhotos(query: query, configuration: config, perPage: 1)
                guard let photo = photos.first else {
                    return UnsplashError.noResults(query).localizedDescription
                }
                let markdown = try await Self.prepareHotlinkedMarkdown(
                    photo: photo,
                    client: client,
                    configuration: config
                )
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                }
                return "Inserted Unsplash photo by \(photo.authorName.isEmpty ? photo.authorUsername : photo.authorName)."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.random",
            title: "Unsplash: Insert Random Photo...",
            subtitle: "Insert a random hotlinked Unsplash photo into the active note (optional topic)",
            category: "Unsplash",
            systemImage: "dice",
            keywords: ["unsplash", "random", "image", "photo", "picture", "inspiration"],
            requiresActiveNote: true,
            inputPrompt: "Optional topic (leave blank for any photo)...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let topic = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let config = configProvider()
                let photo = try await client.randomPhoto(
                    query: topic.isEmpty ? nil : topic,
                    configuration: config
                )
                let markdown = try await Self.prepareHotlinkedMarkdown(
                    photo: photo,
                    client: client,
                    configuration: config
                )
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                }
                return "Inserted random Unsplash photo by \(photo.authorName.isEmpty ? photo.authorUsername : photo.authorName)."
            }
        ))
    }

    // MARK: - Shared Helper

    private static func prepareHotlinkedMarkdown(
        photo: UnsplashPhoto,
        client: UnsplashClient,
        configuration: UnsplashConfiguration
    ) async throws -> String {
        let markdown = try UnsplashClient.formatHotlinkedImageMarkdown(
            for: photo,
            quality: configuration.imageQuality
        )
        // Trigger Unsplash's required download event when the user uses/inserts the photo.
        _ = await client.triggerDownload(for: photo, configuration: configuration)
        return markdown
    }
}
