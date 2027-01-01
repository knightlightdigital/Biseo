import Foundation

/// Metadata describing a Biseo plugin.
public struct BiseoPluginManifest: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let summary: String
    public let author: String
    public let systemImage: String
    public let isCore: Bool
    public let isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        version: String,
        summary: String,
        author: String = "Biseo",
        systemImage: String = "puzzlepiece.extension",
        isCore: Bool = false,
        isBuiltIn: Bool = true
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.summary = summary
        self.author = author
        self.systemImage = systemImage
        self.isCore = isCore
        self.isBuiltIn = isBuiltIn
    }
}

/// Registration surface passed to every `BiseoPlugin` during activation.
/// Keeps inline Slash Commands and the app-wide Command Palette cleanly separated.
public protocol BiseoPluginRegistrar: AnyObject {
    /// Registers a document-level inline slash command (triggered by typing `/` in a note).
    func registerSlashCommand(_ command: SlashCommandDefinition)
    /// Registers an app-wide Command Palette command (triggered by `⇧⌘P`).
    func registerPaletteCommand(_ command: PaletteCommandDefinition)
}

/// Standard protocol for building Biseo plugins.
///
/// Any built-in or third-party Swift plugin conforms to `BiseoPlugin` and registers
/// its slash commands and/or command palette actions into the provided `BiseoPluginRegistrar`.
public protocol BiseoPlugin: Sendable {
    var manifest: BiseoPluginManifest { get }
    func register(into registrar: any BiseoPluginRegistrar)
}
