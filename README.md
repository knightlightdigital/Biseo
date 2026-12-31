<img src="assets/biseo_icon.png" width="72" height="72" alt="Biseo Icon">

# Biseo

*비서 | Pronounced "bee-suh" | The Korean word for Assistant*

> [!WARNING]
> **Alpha Software — No Warranty or Service Agreement**
>
> Biseo is currently **alpha software** under active development. Features, configuration formats, and APIs may change without notice, and bugs or unexpected behavior may occur. Please keep regular backups of your notes and vault files.
>
> This software is provided **"as is"**, without warranty of any kind, express or implied, and **does not come with any service level agreement (SLA), support obligation, or maintenance guarantee**.

A native MacOS desktop note and task app built with Swift, SwiftUI, and AppKit on top of plain, portable Markdown files.

## Core Features

1. **Markdown Note Taking (Easy & Pro Modes)**
   - **Easy Mode**: Visual rich-text editor with a formatting bar — no raw Markdown syntax shown while editing, saved cleanly as standard `.md` files.
   - **Pro Mode**: Formatting bar + raw Markdown editing with live syntax highlighting and an optional side-by-side preview.
   - **Wiki-Links (`[[Note Name]]`)**: Link notes together; creating or clicking a link to a note that does not exist yet automatically creates the `.md` file on disk. Includes an inspector for outgoing links and backlinks.
   - **Plain `.md` Storage**: Every note is an individual Markdown file inside your vault (default `~/Documents/Biseo`) for effortless export and compatibility with any external editor.

2. **Cross-Document Task List**
   - Automatically discovers Markdown tasks (`- [ ]` / `- [x]`) across every note in your vault.
   - Supports direct task creation in the **Tasks** window (saved to `Tasks.md` or any chosen note).
   - Auto-filters by `#tags` (both inline task tags and parent note tags), completion status, and search query.
   - Toggling a task updates the exact line in the source `.md` file in-place.

3. **Markdown Folder & File Import**
   - Import individual `.md` files or entire folders (`File > Import Markdown Files or Folder...` / `⇧⌘I`).
   - Preserves folder hierarchy, YAML frontmatter tags, inline `#tags`, and copies referenced local images into `attachments/`.

4. **Automatic Image Embedding & Storage**
   - Paste (`⌘V`), drag-and-drop, or insert images from the formatting bar — images are automatically saved into `attachments/` inside the vault and embedded inline.

5. **In-Built File Storage & Tagging**
   - Dedicated **Files** storage (`files/` inside the vault) with drag-and-drop import, subfolders, `#tag` assignment & filtering, file category filtering, and native macOS QuickLook preview.

6. **BYOK AI Writing Agent (OpenRouter & Multi-Provider)**
   - Configure your own API key in **Settings (`⌘,`) → AI Agent** (stored locally in an owner-only `0600` credentials file under `~/Library/Application Support/Biseo/credentials.json`, never written to vault files, with automatic migration from macOS Keychain).
   - Built-in presets for **OpenRouter** (default), **OpenAI**, **Anthropic (Claude)**, **Google Gemini**, **Ollama (Local)**, and any **Custom OpenAI-Compatible** endpoint.
   - Trigger from any note via the **Ask AI** button in the formatting bar or **`⌘K`** to draft, continue, summarize, or extract tasks and insert formatted Markdown directly into Easy or Pro mode.

7. **Standard CSS Color Schemes**
   - Ships with **Biseo Hanji** (warm paper `#FAF8F4`, sumi charcoal `#4F4C47`, muted brass `#C9AC86`) and **Biseo Sumi (Dark)** matching the Biseo icon.
   - Themes are standard `.css` files using `:root { --biseo-*: ...; }` variables — import or contribute new schemes in **Settings (`⌘,`) → Appearance**. See [THEMES.md](THEMES.md) for the full CSS variable reference.

## Architecture (Extensible for Future Phases)

- `BiseoCore`: Pure Swift core library with `VaultFileSystem` abstraction (`LocalVaultFileSystem`), designed so future **filesystem encryption**, **cloud storage sync**, and **email integration** can be layered cleanly without rewriting the UI or domain models.
- `Biseo`: Native macOS SwiftUI + AppKit desktop app.

## Running & Building

> **Note:** Building the SwiftUI macOS app requires Xcode's developer directory (for `SwiftUIMacros`). If `xcode-select` points to Command Line Tools, prefix commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (handled automatically by `scripts/build-app.sh`).

```bash
# Run directly
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift run Biseo

# Run unit tests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Build a standalone macOS .app bundle (dist/Biseo.app)
./scripts/build-app.sh
open dist/Biseo.app

# Build a universal (Apple Silicon + Intel) signed & notarized .dmg
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="AC_PASSWORD" \
  ./scripts/release.sh
```

## License & Disclaimer

Biseo is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE) (`PolyForm-Noncommercial-1.0.0`). You are free to use, modify, and share it for personal, educational, and non-commercial purposes, but commercial use is prohibited.

As stated in the license, Biseo is **alpha software** provided **"as is"**, without any warranty, condition, or service agreement of any kind. Neither the author nor Knightlight Digital LLC shall be liable for any damages arising out of the use of this software.

```text
Required Notice: Copyright 2026 David Knighton (https://github.com/knightlightdigital/Biseo)
```
