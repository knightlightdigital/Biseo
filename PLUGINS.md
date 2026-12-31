# Biseo Plugin Standard

> [!WARNING]
> Biseo is currently **alpha software** provided **"as is"** without any warranty or service agreements. Plugin APIs may change without notice between alpha releases.

Biseo provides a programmatic Swift plugin architecture in `BiseoCore` so built-in and future plugins can extend two cleanly separated surfaces:

1. **Inline Slash Commands (`/`)** — Document-level commands triggered by typing `/` anywhere in a note (Easy Mode or Pro Mode). Registered via `SlashCommandRegistry`.
2. **Command Palette (`⇧⌘P`)** — App-wide workspace commands triggered via `Command+Shift+P`. Registered via `CommandPaletteRegistry`.

## Implementing a Plugin

Conform to `BiseoPlugin` and register commands inside `register(into:)`:

```swift
import BiseoCore

public struct MyCustomPlugin: BiseoPlugin {
    public let manifest = BiseoPluginManifest(
        id: "com.example.plugin.custom",
        name: "My Custom Plugin",
        version: "1.0.0",
        summary: "Adds custom slash commands and palette actions.",
        author: "Your Name"
    )

    public init() {}

    public func register(into registrar: any BiseoPluginRegistrar) {
        // 1. Register an inline Slash Command (triggered by `/` in a note)
        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(manifest.id).slash.callout",
            trigger: "tip",
            aliases: ["hint"],
            title: "Tip Callout",
            subtitle: "Insert a formatted tip blockquote",
            systemImage: "lightbulb",
            category: "Custom",
            pluginID: manifest.id,
            argumentPrompt: "Tip text",
            handler: { ctx in
                .insertMarkdown("> **Tip:** \(ctx.arguments)")
            }
        ))

        // 2. Register a Command Palette command (triggered by ⇧⌘P)
        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(manifest.id).palette.action",
            title: "Custom: Insert Timestamp",
            subtitle: "Insert the current ISO-8601 timestamp into the active note",
            category: "Custom",
            systemImage: "clock",
            keywords: ["time", "iso", "timestamp"],
            requiresActiveNote: true,
            pluginID: manifest.id,
            handler: { ctx in
                let stamp = ISO8601DateFormatter().string(from: Date())
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(stamp))
                }
                return "Inserted timestamp."
            }
        ))
    }
}
```

Register the plugin on `BiseoPluginManager`:

```swift
pluginManager.register(MyCustomPlugin())
```

## AI Capabilities & Optional Media Keys

Every `SlashCommandContext` and `PaletteCommandContext` includes `aiClient` (`AIAgentClient`) and `aiConfiguration` (`AIAgentConfiguration`):

- `aiClient.generateContent(...)` uses the primary AI provider API key configured in **Settings (`⌘,`) → AI Agent**.
- `aiClient.generateImage(...)` automatically uses the optional **Image Generation API Key** if configured, falling back to the primary AI API key otherwise.
- `aiClient.generateVideo(...)` automatically uses the optional **Video Generation API Key** if configured, falling back to the primary AI API key otherwise.

See `Sources/BiseoCore/Plugins/AIBiseoPlugin.swift` for the full reference implementation.
