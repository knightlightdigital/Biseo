import Foundation

/// Built-in core plugin registering standard formatting Slash Commands and workspace Command Palette actions.
public struct CoreBiseoPlugin: BiseoPlugin {
    public static let pluginID = "com.biseo.plugin.core"

    public let manifest = BiseoPluginManifest(
        id: CoreBiseoPlugin.pluginID,
        name: "Biseo Core",
        version: "1.0.0",
        summary: "Built-in Markdown formatting slash commands and workspace navigation palette commands.",
        author: "Biseo",
        systemImage: "square.grid.2x2",
        isCore: true,
        isBuiltIn: true
    )

    public init() {}

    public func register(into registrar: any BiseoPluginRegistrar) {
        registerSlashCommands(into: registrar)
        registerPaletteCommands(into: registrar)
    }

    // MARK: - Formatting & Insert Slash Commands

    private func registerSlashCommands(into registrar: any BiseoPluginRegistrar) {
        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.h1",
            trigger: "h1",
            aliases: ["heading1"],
            title: "Heading 1",
            subtitle: "Large section heading (`# `)",
            systemImage: "textformat.size.larger",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.heading1) : .insertMarkdown("# \(text)")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.h2",
            trigger: "h2",
            aliases: ["heading2"],
            title: "Heading 2",
            subtitle: "Medium section heading (`## `)",
            systemImage: "textformat.size",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.heading2) : .insertMarkdown("## \(text)")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.h3",
            trigger: "h3",
            aliases: ["heading3"],
            title: "Heading 3",
            subtitle: "Small section heading (`### `)",
            systemImage: "textformat.size.smaller",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.heading3) : .insertMarkdown("### \(text)")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.bold",
            trigger: "bold",
            aliases: ["b", "strong"],
            title: "Bold",
            subtitle: "Format bold text (`**text**`)",
            systemImage: "bold",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.bold) : .insertMarkdown("**\(text)**")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.italic",
            trigger: "italic",
            aliases: ["i", "em"],
            title: "Italic",
            subtitle: "Format italic text (`*text*`)",
            systemImage: "italic",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.italic) : .insertMarkdown("*\(text)*")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.strikethrough",
            trigger: "strikethrough",
            aliases: ["strike", "s"],
            title: "Strikethrough",
            subtitle: "Format strikethrough text (`~~text~~`)",
            systemImage: "strikethrough",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.strikethrough) : .insertMarkdown("~~\(text)~~")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.inlinecode",
            trigger: "inlinecode",
            aliases: ["icode"],
            title: "Inline Code",
            subtitle: "Format inline code (`` `code` ``)",
            systemImage: "chevron.left.forwardslash.chevron.right",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.inlineCode) : .insertMarkdown("`\(text)`")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.todo",
            trigger: "todo",
            aliases: ["task", "check"],
            title: "Task Checkbox",
            subtitle: "Insert a trackable task (`- [ ]`)",
            systemImage: "checklist",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return .insertMarkdown("- [ ] \(text)")
                }
                return .applyFormat(.checklist)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.bullet",
            trigger: "bullet",
            aliases: ["list", "ul"],
            title: "Bullet List",
            subtitle: "Start a bulleted list item (`- `)",
            systemImage: "list.bullet",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.bulletList) : .insertMarkdown("- \(text)")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.numbered",
            trigger: "numbered",
            aliases: ["ol"],
            title: "Numbered List",
            subtitle: "Start a numbered list item (`1. `)",
            systemImage: "list.number",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .applyFormat(.numberedList) : .insertMarkdown("1. \(text)")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.callout",
            trigger: "callout",
            aliases: ["blockquote"],
            title: "Blockquote",
            subtitle: "Insert a formatted blockquote (`> `)",
            systemImage: "text.quote",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let text = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return .insertMarkdown("> \(text)")
                }
                return .applyFormat(.blockquote)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.code",
            trigger: "code",
            aliases: ["codeblock"],
            title: "Code Block",
            subtitle: "Insert a fenced Markdown code block",
            systemImage: "chevron.left.forwardslash.chevron.right",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { ctx in
                let lang = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return .insertMarkdown("```\(lang)\n\n```")
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.table",
            trigger: "table",
            aliases: ["tbl"],
            title: "Markdown Table",
            subtitle: "Insert a 2-column Markdown table",
            systemImage: "tablecells",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { _ in
                .insertMarkdown("""
                | Column 1 | Column 2 |
                | --- | --- |
                | Cell 1 | Cell 2 |
                """)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.divider",
            trigger: "divider",
            aliases: ["hr", "line"],
            title: "Divider",
            subtitle: "Insert a horizontal rule (`---`)",
            systemImage: "minus",
            category: "Formatting",
            pluginID: Self.pluginID,
            handler: { _ in .insertMarkdown("---") }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.photo",
            trigger: "photo",
            aliases: ["insert-image", "file-image"],
            title: "Insert Local Image",
            subtitle: "Choose an image file from disk to embed in this note",
            systemImage: "photo.badge.plus",
            category: "Insert",
            pluginID: Self.pluginID,
            handler: { _ in .applyFormat(.imagePicker) }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.link",
            trigger: "link",
            aliases: ["wiki"],
            title: "Wiki-Link Note",
            subtitle: "Insert a `[[Note Link]]` (auto-creates if new)",
            systemImage: "link",
            category: "Insert",
            pluginID: Self.pluginID,
            handler: { ctx in
                let target = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                if !target.isEmpty {
                    return .insertMarkdown("[[\(target)]]")
                }
                return .applyFormat(.wikiLinkPrompt)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.url",
            trigger: "url",
            aliases: ["weblink", "extlink", "href"],
            title: "External Link",
            subtitle: "Insert a Markdown web link (`[text](url)`)",
            systemImage: "globe",
            category: "Insert",
            pluginID: Self.pluginID,
            handler: { ctx in
                let raw = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    return .insertMarkdown("[\(raw)](\(raw))")
                }
                return .applyFormat(.externalLinkPrompt)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.date",
            trigger: "date",
            aliases: ["today"],
            title: "Today's Date",
            subtitle: "Insert today's ISO date (`YYYY-MM-DD`)",
            systemImage: "calendar",
            category: "Insert",
            pluginID: Self.pluginID,
            handler: { _ in
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
                formatter.locale = Locale(identifier: "en_US_POSIX")
                return .insertMarkdown(formatter.string(from: Date()))
            }
        ))
    }

    // MARK: - Workspace Command Palette Commands

    private func registerPaletteCommands(into registrar: any BiseoPluginRegistrar) {
        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.newNote",
            title: "New Note",
            subtitle: "Create a new Markdown note in the current folder",
            category: "Notes",
            systemImage: "square.and.pencil",
            shortcutHint: "⌘N",
            keywords: ["create", "document", "markdown"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.newNote) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.easyMode",
            title: "Editor: Switch to Easy Mode (Visual)",
            subtitle: "Rich-text visual editing without raw Markdown syntax",
            category: "Editor",
            systemImage: "doc.richtext",
            shortcutHint: "⌥⌘1",
            keywords: ["visual", "rich", "wysiwyg", "mode"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.setEditorMode(.easy)) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.proMode",
            title: "Editor: Switch to Pro Mode (Markdown)",
            subtitle: "Raw Markdown editing with live syntax highlighting",
            category: "Editor",
            systemImage: "chevron.left.forwardslash.chevron.right",
            shortcutHint: "⌥⌘2",
            keywords: ["raw", "markdown", "source", "mode"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.setEditorMode(.pro)) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.toggleInspector",
            title: "View: Toggle Backlinks & Tasks Inspector",
            subtitle: "Show or hide the right-hand note inspector",
            category: "View",
            systemImage: "sidebar.right",
            shortcutHint: "⌥⌘I",
            keywords: ["backlinks", "links", "sidebar", "panel"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.toggleInspector) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.togglePreview",
            title: "Editor: Toggle Pro Split Preview",
            subtitle: "Show or hide side-by-side preview in Pro Mode",
            category: "Editor",
            systemImage: "rectangle.split.2x1",
            keywords: ["preview", "split", "render"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.toggleProSplitPreview) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.allNotes",
            title: "Go to All Notes",
            subtitle: "Switch workspace view to All Notes",
            category: "Navigation",
            systemImage: "doc.text",
            keywords: ["notes", "browse"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.openAllNotes) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.tasks",
            title: "Go to Tasks",
            subtitle: "View and manage cross-document tasks",
            category: "Navigation",
            systemImage: "checklist",
            shortcutHint: "⇧⌘T",
            keywords: ["todo", "checklist"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.openTasks) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.files",
            title: "Go to Files Storage",
            subtitle: "Browse tagged files stored in the vault",
            category: "Navigation",
            systemImage: "folder.fill",
            keywords: ["attachments", "storage", "vault"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.openFiles) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.importMarkdown",
            title: "Import Markdown Files or Folder...",
            subtitle: "Import external .md notes preserving folders and images",
            category: "Vault",
            systemImage: "square.and.arrow.down",
            shortcutHint: "⇧⌘I",
            keywords: ["import", "folder", "obsidian", "markdown"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.importMarkdown) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.refreshVault",
            title: "Refresh Vault",
            subtitle: "Re-index notes, tasks, and files from disk",
            category: "Vault",
            systemImage: "arrow.clockwise",
            shortcutHint: "⇧⌘R",
            keywords: ["reload", "sync", "reindex"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.refreshVault) }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.settings",
            title: "Open Settings...",
            subtitle: "Configure Vault, Appearance, and Plugins",
            category: "App",
            systemImage: "gearshape",
            shortcutHint: "⌘,",
            keywords: ["preferences", "ai", "brave", "theme", "keys", "plugins"],
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run { ctx.performAppAction(.openSettings) }
                return nil
            }
        ))
    }
}
