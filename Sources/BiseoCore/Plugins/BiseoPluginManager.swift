import Foundation

/// Central plugin manager that hosts Biseo plugins and routes their registrations into
/// the separate `SlashCommandRegistry` and `CommandPaletteRegistry`.
public final class BiseoPluginManager: BiseoPluginRegistrar, @unchecked Sendable {
    public let slashCommands: SlashCommandRegistry
    public let paletteCommands: CommandPaletteRegistry

    private let lock = NSLock()
    private var manifests: [BiseoPluginManifest] = []

    public init(
        slashCommands: SlashCommandRegistry = SlashCommandRegistry(),
        paletteCommands: CommandPaletteRegistry = CommandPaletteRegistry()
    ) {
        self.slashCommands = slashCommands
        self.paletteCommands = paletteCommands
    }

    public var registeredPlugins: [BiseoPluginManifest] {
        lock.lock()
        defer { lock.unlock() }
        return manifests
    }

    public func isRegistered(pluginID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return manifests.contains { $0.id == pluginID }
    }

    public func slashCommands(forPluginID pluginID: String) -> [SlashCommandDefinition] {
        slashCommands.allCommands().filter { $0.pluginID == pluginID }
    }

    public func paletteCommands(forPluginID pluginID: String) -> [PaletteCommandDefinition] {
        paletteCommands.allCommands(hasActiveNote: true).filter { $0.pluginID == pluginID }
    }

    /// Registers a `BiseoPlugin` and invokes its `register(into:)` hook.
    public func register(_ plugin: any BiseoPlugin) {
        lock.lock()
        let id = plugin.manifest.id
        manifests.removeAll { $0.id == id }
        manifests.append(plugin.manifest)
        lock.unlock()

        // Clean any prior registrations for idempotency
        slashCommands.unregister(pluginID: id)
        paletteCommands.unregister(pluginID: id)

        plugin.register(into: self)
    }

    /// Unregisters a plugin and removes all of its slash commands and palette commands.
    public func unregister(pluginID: String) {
        lock.lock()
        manifests.removeAll { $0.id == pluginID }
        lock.unlock()

        slashCommands.unregister(pluginID: pluginID)
        paletteCommands.unregister(pluginID: pluginID)
    }

    // MARK: - BiseoPluginRegistrar

    public func registerSlashCommand(_ command: SlashCommandDefinition) {
        slashCommands.register(command)
    }

    public func registerPaletteCommand(_ command: PaletteCommandDefinition) {
        paletteCommands.register(command)
    }

    /// Creates a plugin manager preloaded with Biseo's built-in plugins (`CoreBiseoPlugin` and optionally `AIBiseoPlugin`).
    public static func makeDefault(includeAI: Bool = true) -> BiseoPluginManager {
        let manager = BiseoPluginManager()
        if includeAI {
            manager.register(AIBiseoPlugin())
        }
        manager.register(CoreBiseoPlugin())
        return manager
    }
}
