# Changelog

All notable changes to **Biseo** are documented in this file.

> [!NOTE]
> Biseo is currently **alpha software** provided **"as is"** without any warranty or service agreements. Breaking changes may occur between releases.

## [0.2.8] - 2027-01-01

### Added
- **Trash Folder & Configurable Auto-Purge**: deleted Markdown notes and stored files are now moved to the vault's `trash/` directory instead of being immediately removed, with a dedicated **Trash** sidebar view supporting All/Notes/Files filtering, search, note/QuickLook previews, **Restore** (preserving original folders, pin state, and file tags), **Delete Permanently**, and **Empty Trash**.
- **Auto-Purge Timeframe Setting**: deleted documents are automatically purged after **7 days** by default, configurable in **Settings (`⌘,`) → Vault & Editor → Trash** (`1`, `3`, `7`, `14`, `30`, `60`, `90` days, `Never`, or a custom 1–365 day interval).
- **Confirmation Dialogs for All Delete Actions**: added confirmation alerts before moving notes or stored files to Trash (including context menus, editor header menu, inspector trash button, and drag-to-Trash), permanently deleting trashed items, emptying Trash, removing custom plugins, and clearing saved API keys.
- **Cloud Sync** (`CloudSyncEngine`, **Settings (`⌘,`) → Cloud Sync**): two-way vault synchronization across **iCloud Drive / Folder**, **S3-Compatible** buckets (AWS S3, Cloudflare R2, Backblaze B2, MinIO), and **WebDAV** servers (Nextcloud, OwnCloud, Fastmail, Synology NAS), with conflict resolution policies (`Keep Both`, `Newest Wins`, `Local Wins`, `Remote Wins`), manual sync (`⇧⌘S`), sync-on-launch, periodic auto-sync, and end-to-end ciphertext sync for encrypted vaults.
- **Apple Mail Plugin** (`com.biseo.plugin.mail`): optional built-in plugin to capture selected emails (`⇧⌘E`) or sync a watched mailbox folder from macOS `Mail.app` into Markdown notes with attachments, `message://` deep links, inline `/mail` snippets, and Message-ID deduplication.

## [0.2.7] - 2027-01-01

### Added
- **Vault Encryption** (`EncryptedVaultFileSystem`, `VaultCrypto`): optional per-file AES-256-GCM encryption for notes, attachments, stored files, and vault metadata while preserving folder/filename structure on disk for cloud sync.
- **Passphrase, Recovery Key & Touch ID / Keychain Unlock**: 256-bit random master key wrapped by PBKDF2-HMAC-SHA256 (600,000 iterations) and a 160-bit Crockford Base32 recovery key, with optional macOS Keychain storage guarded by Touch ID / system authentication.
- **Vault Lock Screen & Settings UI**: dedicated unlock screen for locked vaults, **Settings (`⌘,`) → Vault & Editor → Vault Encryption** controls (enable, change passphrase, regenerate recovery key, toggle Touch ID/Keychain, disable), and **Lock Vault (`⇧⌘L`)** in the File menu and toolbar.
- **Encrypted Media & Preview Support**: transparent decryption for Easy Mode images, inline video playback, QuickLook previews, and external app opens using an owner-only temporary session directory that is purged on lock, vault switch, or quit.

## [0.2.6] - 2027-01-01

### Added
- Dedicated **Settings (`⌘,`) → Plugins** management panel to enable/disable optional plugins, configure each plugin on its own screen, and create or import custom `.json` plugins.
- **Brave Search** optional plugin (`com.biseo.plugin.brave-search`) with `/brave`, `/bravelink`, Command Palette actions, SafeSearch/freshness/country filters, and local `0600` API key storage.
- **Unsplash** optional plugin (`com.biseo.plugin.unsplash`) with `/unsplash`, `/unsplashrandom`, `/unsplashpick` visual photo browser, hotlinked photography, Unsplash download endpoint tracking, and automatic photographer/Unsplash UTM attribution.
- **Apple Reminders** optional plugin (`com.biseo.plugin.reminders`) with macOS EventKit integration, two-way and one-way task sync tracked in `.biseo/reminders-sync.json`, `/remind` (with `@YYYY-MM-DD` due dates), `/reminders`, and optional periodic auto-sync.
- **Custom JSON Plugins** (`CustomBiseoPlugin`) supporting custom slash commands, Command Palette actions, template placeholders (`{{args}}`, `{{title}}`, `{{date}}`, `{{time}}`), and optional API keys.

### Changed
- Moved **Biseo AI** configuration into **Settings (`⌘,`) → Plugins → Biseo AI** so optional integrations remain cleanly separated from core Markdown features.

## [0.2.5] - 2026-12-31

### Added
- Drag-and-drop note sorting in **All Notes** and within individual **Folders**, persisted per scope in `.biseo/metadata.json` with a **Reset to Date Modified** option in the notes list header.
- Right-click **Pin Note** / **Unpin Note** in the notes list to pin important notes to the top with a pin indicator, preserved across reloads, renames, folder moves, and deletions.
- Drag-and-drop notes onto sidebar folders and tags, plus **Move to Folder**, **Add Tag**, **New Subfolder**, and non-destructive **Delete Folder** and **Delete Tag** actions.

## [0.2.4] - 2026-12-30

### Security
- Prevented forwarding AI provider `Authorization` and OpenRouter headers to cross-host `polling_url` and `unsigned_urls` responses in `AIAgentClient`, and enforced `http`/`https` scheme checks on downloaded media URLs.
- Restricted clicked external Markdown links in Easy and Pro modes to `http`, `https`, and `mailto` schemes via `MarkdownRichTextConverter.safeExternalURL(from:)`.
- Added an unprivileged `.github/workflows/ci.yml` PR test workflow (`permissions: contents: read`, no release secrets) and expanded `.gitignore` to exclude secrets, signing artifacts, and local IDE files.

### Added
- `CONTRIBUTING.md` and `SECURITY.md` for contributor pull requests and private vulnerability reporting.

### Changed
- Updated `README.md` to accurately document owner-only (`0600`) local credential storage with Keychain migration.

## [0.2.3] - 2026-12-30

### Added
- Grouped Light & Dark theme families in **Settings → Appearance** with per-theme mode dropdowns and a **Follow System Appearance** option to automatically track macOS's light/dark schedule.
- **Web Link** button in the Markdown formatting bar and `/url` slash command to insert external `[text](url)` links (supporting highlighted text or blank fields) with full Easy Mode round-tripping and clickable Pro Mode highlighting.
- Custom **About Biseo** window with the Biseo icon, creator/company attribution, website and support links, copyright notice, and **PolyForm Noncommercial License 1.0.0** details.
- Bundled **`Obligatory Disclaimer.md`** starter note and updated default starter notes (`Welcome to Biseo.md` and `Getting Started.md`) for fresh vaults.
- Alpha software and no-warranty/no-service-agreement notices across GitHub docs, `.github/SUPPORT.md`, release notes, and the About window.

### Changed
- AI features (**Ask AI** toolbar button, menu item, AI slash commands, and AI Command Palette actions) are now hidden unless the user configures AI API settings.

## [0.2.2] - 2026-12-30

### Added
- **Image Provider** and **Video Provider** dropdowns in **Settings → AI Agent** (OpenRouter, OpenAI, Google Gemini, Custom OpenAI-Compatible) with auto-populated endpoint URLs.
- **Image Model** and **Video Model** dropdowns with curated defaults, `"Custom Model ID..."` support, and live catalog refresh from OpenRouter's `/api/v1/images/models` and `/api/v1/videos/models` endpoints.

### Fixed
- OpenRouter video generation now routes to `https://openrouter.ai/api/v1/videos` with OpenRouter headers and real OpenRouter video model defaults.

## [0.2.1] - 2026-12-30

### Added
- Inline Markdown formatting slash commands (headings, bold, italic, strikethrough, inline code, tables, and image picker) in `CoreBiseoPlugin`.

### Fixed
- OpenRouter image generation now routes to `https://openrouter.ai/api/v1/images/generations` by default instead of OpenAI's endpoint, with OpenRouter headers (`HTTP-Referer`, `X-Title`), `openai/` model prefix normalization, and support for `/chat/completions` multimodal image responses.

## [0.2.0] - 2026-12-30

### Added
- 10 popular VS Code color themes (17 built-in CSS theme variants) in **Settings → Appearance**:
  - **Catppuccin** (Latte, Frappé, Macchiato, Mocha)
  - **Tokyo Night**, **Dracula**, **Atom One Dark**, **Houston**, **Night Owl**, and **Matcha**
  - **Ayu** (Dark, Mirage, Light), **Dainty** (Dark, Light), and **GitHub** (Dark, Light)
- Search box and **All / Light / Dark** appearance filter in the Appearance settings screen.

## [0.1.0] - 2026-12-30

### Added
- Native macOS Markdown note-taking workspace with **Easy Mode** (visual rich-text) and **Pro Mode** (raw Markdown with live syntax highlighting and optional split preview).
- Wiki-links (`[[Note Name]]`) with automatic note creation and outgoing/backlinks inspector.
- Cross-document Markdown task discovery, creation, tag filtering, and in-place toggling.
- Markdown folder & file importer preserving folder hierarchy, frontmatter/inline `#tags`, and local images.
- Automatic image embedding into `attachments/` and built-in `files/` storage with `#tag` filtering and QuickLook preview.
- BYOK AI writing agent (`⌘K`) supporting OpenRouter, OpenAI, Anthropic, Google Gemini, Ollama, and custom OpenAI-compatible endpoints.
- Standard CSS color schemes (**Biseo Hanji** and **Biseo Sumi**) with custom `.css` theme import.
- Universal macOS `.dmg` packaging with Developer ID signing, Apple notarization, and GitHub Releases workflow.
