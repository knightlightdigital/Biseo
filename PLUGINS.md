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

## Managing Plugins in Settings

Optional plugins are kept cleanly separated from Biseo's core features. Open **Settings (`⌘,`) → Plugins** to:

- **Enable or disable** built-in optional plugins (`Biseo AI`, `Brave Search`, `Unsplash`, `Apple Reminders`, `Apple Mail`) and user-added plugins.
- **Configure each plugin** on its own dedicated screen within the Plugins settings panel (API keys, provider/model presets, search filters, image quality, Reminders sync rules, etc.).
- **Add custom plugins** directly via **Add Plugin → Create Custom Plugin...** or by importing a `.json` plugin manifest via **Add Plugin → Import Plugin (.json)...**.

All plugin API keys are stored locally in an owner-only (`0600`) credentials file under `~/Library/Application Support/Biseo/credentials.json` and are never written into your Markdown vault.

## Built-in Optional Plugins

### Biseo AI (`com.biseo.plugin.ai`)

Bring-your-own-key AI writing, summarization, task extraction, and image/video generation supporting **OpenRouter**, **OpenAI**, **Anthropic (Claude)**, **Google Gemini**, **Ollama (Local)**, and custom OpenAI-compatible endpoints.

- **Slash Commands:** `/ai`, `/quote`, `/image`, `/video`, `/summarize`, `/tasks`, `/continue`
- **Command Palette (`⇧⌘P`):** `AI: ...` workspace actions (plus `⌘K` / **Ask AI** in the editor)
- **Settings:** **Settings (`⌘,`) → Plugins → Biseo AI** (primary provider/model, plus optional separate Image and Video providers, models, and API keys)
- **Source:** [`Sources/BiseoCore/Plugins/AIBiseoPlugin.swift`](Sources/BiseoCore/Plugins/AIBiseoPlugin.swift)

### Brave Search (`com.biseo.plugin.brave-search`)

Connects to the Brave Web Search API using your `X-Subscription-Token` API key to search the web and insert formatted Markdown results or top links directly into notes.

- **Slash Commands:**
  - `/brave <query>` (aliases: `/websearch`, `/bsearch`) — Search Brave and insert formatted Markdown results
  - `/bravelink <query>` (alias: `/findlink`) — Insert the top matching result as a Markdown link
- **Command Palette (`⇧⌘P`):**
  - `Brave Search: Search Web & Insert...`
  - `Brave Search: Insert Top Result Link...`
- **Settings:** **Settings (`⌘,`) → Plugins → Brave Search** — API key, result count (1–20), SafeSearch (`Off`, `Moderate`, `Strict`), freshness filter (`Any Time`, `Past 24 Hours`, `Past Week`, `Past Month`, `Past Year`), country code, and optional custom endpoint URL.
- **Source:** [`Sources/BiseoCore/Plugins/BraveSearch/BraveSearchBiseoPlugin.swift`](Sources/BiseoCore/Plugins/BraveSearch/BraveSearchBiseoPlugin.swift)

### Unsplash (`com.biseo.plugin.unsplash`)

Connects to the Unsplash API using your Access Key (`Authorization: Client-ID ...`) to search, browse, and hotlink high-resolution photography directly from Unsplash. Complies with Unsplash API guidelines by hotlinking original Unsplash URLs, triggering Unsplash's `download_location` endpoint on insertion, and always including photographer and Unsplash UTM attribution links.

- **Slash Commands:**
  - `/unsplash <query>` (aliases: `/stock`, `/uphoto`) — Search Unsplash and insert the top matching hotlinked photo with attribution
  - `/unsplashrandom [topic]` (aliases: `/urand`, `/randomphoto`) — Insert a random hotlinked Unsplash photo, optionally filtered by topic
  - `/unsplashpick` (aliases: `/unsplashbrowse`, `/upick`) — Open the visual Unsplash photo browser to preview and pick an image
- **Command Palette (`⇧⌘P`):**
  - `Unsplash: Browse & Insert Photo...`
  - `Unsplash: Insert Top Photo...`
  - `Unsplash: Insert Random Photo...`
- **Settings:** **Settings (`⌘,`) → Plugins → Unsplash** — Access Key, preferred orientation (`Any`, `Landscape`, `Portrait`, `Square`), content safety filter (`Standard`, `Strict`), hotlinked image quality (`Small (400px)`, `Regular (1080px)`, `Full Resolution`), and optional API base URL.
- **Source:** [`Sources/BiseoCore/Plugins/Unsplash/UnsplashBiseoPlugin.swift`](Sources/BiseoCore/Plugins/Unsplash/UnsplashBiseoPlugin.swift)

### Apple Reminders (`com.biseo.plugin.reminders`)

Connects to macOS `Reminders.app` via EventKit to create reminders from notes and synchronize tasks two-way (or one-way) between your Markdown vault and Reminders lists. Sync links are tracked per vault in `.biseo/reminders-sync.json`.

- **Slash Commands:**
  - `/remind <text>` (alias: `/reminder`) — Create a reminder in `Reminders.app` and insert it as a Markdown task (supports `@YYYY-MM-DD` or `due:YYYY-MM-DD` due dates and inline `#tags`)
  - `/reminders` (alias: `/apple-reminders`) — Fetch open reminders from `Reminders.app` and insert them as a Markdown checklist
- **Command Palette (`⇧⌘P`):**
  - `Reminders: Sync Now`
  - `Reminders: Create Reminder...`
  - `Reminders: Insert Open Reminders`
- **Settings:** **Settings (`⌘,`) → Plugins → Apple Reminders** — EventKit permission status, sync direction (`Two-Way Sync`, `Reminders → Biseo`, `Biseo → Reminders`), target Reminders list (or all lists), target vault note (default `Tasks.md`), sync scope (all vault notes or target note only), completed reminder import toggle, automatic `#reminders` tag toggle, and optional periodic background auto-sync (1–60 minutes).
- **Source:** [`Sources/BiseoCore/Plugins/Reminders/RemindersBiseoPlugin.swift`](Sources/BiseoCore/Plugins/Reminders/RemindersBiseoPlugin.swift)

### Apple Mail (`com.biseo.plugin.mail`)

Connects to macOS `Mail.app` via AppleScript automation to capture selected emails or sync a watched mailbox folder directly into Markdown notes with attachments, `message://` deep links, and Message-ID deduplication.

- **Slash Commands:**
  - `/mail` (aliases: `/email`, `/apple-mail`) — Insert a link, metadata, and excerpt of the email currently selected in `Mail.app`
- **Command Palette (`⇧⌘P`) & File Menu:**
  - `Mail: Capture Selected Email(s) as Note` (`⇧⌘E`)
  - `Mail: Sync Watched Folder`
- **Settings:** **Settings (`⌘,`) → Plugins → Apple Mail** — connection test, target note folder, default tags, attachment saving, `message://` deep link toggle, watched mailbox folder selection, and optional periodic auto-sync.
- **Source:** [`Sources/BiseoCore/Plugins/Mail/MailBiseoPlugin.swift`](Sources/BiseoCore/Plugins/Mail/MailBiseoPlugin.swift)

## Custom JSON Plugins

In addition to compiled Swift plugins, you can create custom plugins directly in **Settings (`⌘,`) → Plugins → Add Plugin → Create Custom Plugin...** or import a declarative `.json` manifest via **Import Plugin (.json)...** (persisted to `~/Library/Application Support/Biseo/custom-plugins.json`).

Custom command templates support four built-in placeholders: `{{args}}`, `{{title}}`, `{{date}}` (`yyyy-MM-dd`), and `{{time}}` (`HH:mm`).

```json
{
  "id": "com.example.plugin.meeting-notes",
  "name": "Meeting Notes",
  "version": "1.0.0",
  "summary": "Quick templates for standups and meeting notes.",
  "author": "Your Name",
  "systemImage": "person.3",
  "slashCommands": [
    {
      "id": "standup",
      "trigger": "standup",
      "aliases": ["daily"],
      "title": "Daily Standup",
      "subtitle": "Insert a dated standup template",
      "systemImage": "calendar",
      "category": "Meeting Notes",
      "argumentPrompt": "Team or project name",
      "template": "## {{args}} Standup ({{date}} {{time}})\n\n- **Yesterday:** \n- **Today:** \n- **Blockers:** \n"
    }
  ],
  "paletteCommands": [
    {
      "id": "insert-header",
      "title": "Meeting Notes: Insert Dated Header",
      "subtitle": "Insert a header using the current note title and date",
      "category": "Meeting Notes",
      "systemImage": "doc.text",
      "keywords": ["meeting", "header", "date"],
      "template": "# {{title}} — {{date}}\n"
    }
  ],
  "apiKeyLabel": null,
  "settingsNotes": "Optional instructions displayed on this plugin's settings screen."
}
```

If `apiKeyLabel` is set to a non-empty string, Biseo renders a dedicated API key field on that plugin's settings screen and stores the key in the local `0600` credentials store.

## AI Capabilities & Optional Media Keys

Every `SlashCommandContext` and `PaletteCommandContext` includes `aiClient` (`AIAgentClient`) and `aiConfiguration` (`AIAgentConfiguration`):

- `aiClient.generateContent(...)` uses the primary AI provider API key configured in **Settings (`⌘,`) → Plugins → Biseo AI**.
- `aiClient.generateImage(...)` automatically uses the optional **Image Generation API Key** if configured, falling back to the primary AI API key otherwise.
- `aiClient.generateVideo(...)` automatically uses the optional **Video Generation API Key** if configured, falling back to the primary AI API key otherwise.

See `Sources/BiseoCore/Plugins/AIBiseoPlugin.swift` for the full reference implementation.
