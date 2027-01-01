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

5. **In-Built File Storage, Trash Folder & Safe Deletion**
   - Dedicated **Files** storage (`files/` inside the vault) with drag-and-drop import, subfolders, `#tag` assignment & filtering, file category filtering, and native macOS QuickLook preview.
   - **Trash Folder & Configurable Auto-Purge**: Deleted notes and stored files are moved to `trash/` with preview, one-click restore (preserving folders, pin state, and file tags), permanent deletion, and automatic purging after **7 days** by default (customizable in **Settings (`⌘,`) → Vault & Editor → Trash**). All delete actions prompt for confirmation first.

6. **Optional Vault Encryption & Cloud Sync**
   - **Vault Encryption**: Optional per-file AES-256-GCM encryption for notes, attachments, stored files, trashed items, and vault metadata with PBKDF2-HMAC-SHA256 passphrase wrapping, Crockford Base32 recovery keys, and optional Touch ID / macOS Keychain unlock (**Settings (`⌘,`) → Vault & Editor → Vault Encryption**, lock with `⇧⌘L`).
   - **Cloud Sync**: Built-in two-way vault sync (**Settings (`⌘,`) → Cloud Sync**, sync now with `⇧⌘S`) supporting **iCloud Drive / Folder**, **S3-Compatible** storage (AWS S3, Cloudflare R2, Backblaze B2, MinIO), and **WebDAV** (Nextcloud, OwnCloud, Fastmail, Synology NAS) with configurable conflict policies and end-to-end ciphertext sync for encrypted vaults.

7. **Optional Plugins (AI, Brave Search, Unsplash, Apple Reminders, Apple Mail & Custom Plugins)**
   - Optional plugins are cleanly separated from Biseo's core features and managed in **Settings (`⌘,`) → Plugins** — enable only what you use.
   - **Biseo AI (BYOK)**: Built-in presets for **OpenRouter** (default), **OpenAI**, **Anthropic (Claude)**, **Google Gemini**, **Ollama (Local)**, and any **Custom OpenAI-Compatible** endpoint. Trigger via **Ask AI**, **`⌘K`**, or slash commands (`/ai`, `/quote`, `/image`, `/video`, `/summarize`, `/tasks`, `/continue`).
   - **Brave Search**: Search the web with your Brave Search API key directly from a note using `/brave`, `/bravelink`, or Command Palette actions (`⇧⌘P`).
   - **Unsplash**: Search, browse visually (`/unsplashpick`), or insert hotlinked high-resolution photography (`/unsplash`, `/unsplashrandom`) with automatic photographer and Unsplash attribution.
   - **Apple Reminders**: Connect to macOS `Reminders.app` via EventKit for two-way or one-way task sync with your Markdown notes, plus `/remind` (with `@YYYY-MM-DD` due dates) and `/reminders`.
   - **Apple Mail**: Capture selected emails (`⇧⌘E`) or auto-sync a watched mailbox folder from macOS `Mail.app` into Markdown notes with attachments, `message://` deep links, and inline `/mail` snippets.
   - **Custom Plugins**: Create custom slash commands and Command Palette actions in Settings or import a `.json` plugin manifest. All plugin API keys are stored locally in an owner-only `0600` credentials file under `~/Library/Application Support/Biseo/credentials.json` (never written to vault files, with automatic migration from macOS Keychain). See [PLUGINS.md](PLUGINS.md) for the full plugin reference.

8. **Standard CSS Color Schemes**
   - Ships with 19 built-in CSS color schemes grouped into Light & Dark families (with an optional **Follow System Appearance** toggle to match macOS's light/dark schedule):
     - **Biseo**: Biseo Hanji *(Default, Light)*, Biseo Sumi *(Dark)*
     - **Ayu**: Ayu Light, Ayu Dark, Ayu Mirage *(Dark)*
     - **Catppuccin**: Catppuccin Latte *(Light)*, Catppuccin Frappé *(Dark)*, Catppuccin Macchiato *(Dark)*, Catppuccin Mocha *(Dark)*
     - **Dainty**: Dainty Light, Dainty Dark
     - **GitHub**: GitHub Light, GitHub Dark
     - **Standalone Dark Themes**: Atom One Dark, Dracula, Houston, Matcha, Night Owl, Tokyo Night
   - Themes are standard `.css` files using `:root { --biseo-*: ...; }` variables — import or contribute new schemes in **Settings (`⌘,`) → Appearance**. See [THEMES.md](THEMES.md) for the full CSS variable reference.

## Architecture

- `BiseoCore`: Pure Swift core library with `VaultFileSystem` abstraction (`LocalVaultFileSystem`, `EncryptedVaultFileSystem`), `CloudSyncEngine` (`Folder`, `S3`, `WebDAV` providers), plugin registries, and Markdown parsing.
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
