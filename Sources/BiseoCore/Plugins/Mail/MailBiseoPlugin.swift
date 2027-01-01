import Foundation

/// Optional Apple Mail plugin implemented using the standard `BiseoPlugin` protocol.
///
/// Connects to macOS Mail.app via `MailBackend` (default `AppleMailBackend`),
/// supports manual capture of selected emails into Biseo notes via `MailCaptureEngine`,
/// and registers inline Slash Commands (`/mail`) and Command Palette actions (`Mail: ...`).
public struct MailBiseoPlugin: BiseoPlugin {
    public static let pluginID = "com.biseo.plugin.mail"

    public let manifest = BiseoPluginManifest(
        id: MailBiseoPlugin.pluginID,
        name: "Apple Mail",
        version: "1.0.0",
        summary: "Capture selected emails from macOS Mail.app into Markdown notes with attachments and deep links.",
        author: "Biseo",
        systemImage: "envelope",
        isCore: false,
        isBuiltIn: true
    )

    private let backend: any MailBackend
    private let configurationProvider: @Sendable () -> MailConfiguration

    public init(
        backend: any MailBackend = AppleMailBackend(),
        configurationProvider: @escaping @Sendable () -> MailConfiguration = {
            MailSettingsStore.loadConfiguration()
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
            id: "\(Self.pluginID).slash.mail",
            trigger: "mail",
            aliases: ["email", "apple-mail"],
            title: "Insert Selected Apple Mail",
            subtitle: "Insert a link, metadata, and excerpt of the email selected in Mail.app",
            systemImage: "envelope.badge.fill",
            category: "Apple Mail",
            pluginID: Self.pluginID,
            handler: { _ in
                let config = configProvider()
                let emails = try await backend.fetchSelectedEmails(includeAttachments: false)
                let snippets = emails.map { email in
                    EmailNoteFormatter.formatInlineSnippet(
                        for: email,
                        includeMailDeepLink: config.includeMailDeepLink
                    )
                }
                return .insertMarkdown(snippets.joined(separator: "\n\n"))
            }
        ))
    }

    // MARK: - Command Palette Commands

    private func registerPaletteCommands(into registrar: any BiseoPluginRegistrar) {
        let backend = self.backend
        let configProvider = self.configurationProvider

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.captureNote",
            title: "Mail: Capture Selected Email(s) as Note",
            subtitle: "Save the email(s) currently selected in Apple Mail as Markdown notes in your vault",
            category: "Apple Mail",
            systemImage: "envelope.arrow.triangle.branch",
            shortcutHint: "⇧⌘E",
            keywords: ["mail", "email", "apple mail", "capture", "inbox", "message", "import"],
            requiresActiveNote: false,
            pluginID: Self.pluginID,
            handler: { ctx in
                await ctx.performAppAction(.captureSelectedEmails)
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.syncWatchedMailbox",
            title: "Mail: Sync Watched Folder",
            subtitle: "Capture any new emails from your configured watched Apple Mail mailbox",
            category: "Apple Mail",
            systemImage: "tray.and.arrow.down",
            keywords: ["mail", "email", "apple mail", "watched", "folder", "mailbox", "sync", "auto"],
            requiresActiveNote: false,
            pluginID: Self.pluginID,
            handler: { ctx in
                await ctx.performAppAction(.syncWatchedMailbox)
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.insertInline",
            title: "Mail: Insert Selected Email into Current Note",
            subtitle: "Insert a reference link and excerpt of the selected Mail.app message at the cursor",
            category: "Apple Mail",
            systemImage: "envelope.open",
            keywords: ["mail", "email", "insert", "quote", "link", "message"],
            requiresActiveNote: true,
            pluginID: Self.pluginID,
            handler: { ctx in
                let config = configProvider()
                let emails = try await backend.fetchSelectedEmails(includeAttachments: false)
                let snippets = emails.map { email in
                    EmailNoteFormatter.formatInlineSnippet(
                        for: email,
                        includeMailDeepLink: config.includeMailDeepLink
                    )
                }
                let markdown = snippets.joined(separator: "\n\n")
                await ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                let noun = emails.count == 1 ? "email" : "emails"
                return "Inserted \(emails.count) \(noun) from Apple Mail."
            }
        ))
    }
}
