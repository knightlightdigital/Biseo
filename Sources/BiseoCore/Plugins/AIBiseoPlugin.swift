import Foundation

/// Built-in AI plugin implemented using the standard `BiseoPlugin` protocol.
///
/// Registers inline Slash Commands (`/ai`, `/quote`, `/image`, `/video`, `/summarize`, `/tasks`, `/continue`)
/// and separate Command Palette actions (`AI: ...`), using the configured AI provider plus optional
/// dedicated Image and Video API keys when present.
public struct AIBiseoPlugin: BiseoPlugin {
    public static let pluginID = "com.biseo.plugin.ai"

    public let manifest = BiseoPluginManifest(
        id: AIBiseoPlugin.pluginID,
        name: "Biseo AI",
        version: "1.0.0",
        summary: "Generate text, quotes, images, videos, summaries, and tasks using your configured AI provider.",
        author: "Biseo",
        systemImage: "sparkles",
        isCore: false,
        isBuiltIn: true
    )

    public init() {}

    public func register(into registrar: any BiseoPluginRegistrar) {
        registerSlashCommands(into: registrar)
        registerPaletteCommands(into: registrar)
    }

    // MARK: - Inline Slash Commands

    private func registerSlashCommands(into registrar: any BiseoPluginRegistrar) {
        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.ai",
            trigger: "ai",
            aliases: ["ask", "write"],
            title: "Ask AI",
            subtitle: "Generate text or Markdown at cursor using AI",
            systemImage: "sparkles",
            category: "AI",
            pluginID: Self.pluginID,
            argumentPrompt: "What would you like AI to write?",
            handler: { ctx in
                let prompt = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let noteCtx = AINoteContext(
                    noteTitle: ctx.noteTitle,
                    noteBody: ctx.noteBody,
                    selectedText: ctx.selectedText
                )
                let output = try await ctx.aiClient.generateContent(
                    prompt: prompt,
                    noteContext: noteCtx,
                    configuration: ctx.aiConfiguration
                )
                return .insertMarkdown(output)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.quote",
            trigger: "quote",
            aliases: ["q"],
            title: "AI Quote",
            subtitle: "Insert a relevant or themed quote as a blockquote",
            systemImage: "text.quote",
            category: "AI",
            pluginID: Self.pluginID,
            argumentPrompt: "Topic or theme for the quote (e.g. focus, creativity)",
            handler: { ctx in
                let topic = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let prompt: String
                if topic.isEmpty {
                    prompt = "Provide one memorable, authentic quote relevant to this note. Format it strictly as a single Markdown blockquote with attribution, e.g. `> \"Quote text\" — Author`."
                } else {
                    prompt = "Provide one memorable, authentic quote about \"\(topic)\". Format it strictly as a single Markdown blockquote with attribution, e.g. `> \"Quote text\" — Author`."
                }
                let noteCtx = AINoteContext(noteTitle: ctx.noteTitle, noteBody: ctx.noteBody)
                let output = try await ctx.aiClient.generateContent(
                    prompt: prompt,
                    noteContext: topic.isEmpty ? noteCtx : nil,
                    configuration: ctx.aiConfiguration
                )
                return .insertMarkdown(output)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.image",
            trigger: "image",
            aliases: ["img", "draw", "picture"],
            title: "AI Image",
            subtitle: "Generate an image (uses Image API key if set, else default)",
            systemImage: "photo.on.rectangle.angled",
            category: "AI",
            pluginID: Self.pluginID,
            argumentPrompt: "Describe the image to generate",
            handler: { ctx in
                let prompt = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let generated = try await ctx.aiClient.generateImage(
                    prompt: prompt,
                    configuration: ctx.aiConfiguration
                )
                let relativePath = try ctx.saveAttachment(generated.data, generated.fileExtension, "ai-image")
                return .insertImage(relativePath: relativePath, alt: prompt)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.video",
            trigger: "video",
            aliases: ["vid"],
            title: "AI Video",
            subtitle: "Generate a video (uses Video API key if set, else default)",
            systemImage: "film",
            category: "AI",
            pluginID: Self.pluginID,
            argumentPrompt: "Describe the video to generate",
            handler: { ctx in
                let prompt = ctx.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                let generated = try await ctx.aiClient.generateVideo(
                    prompt: prompt,
                    configuration: ctx.aiConfiguration
                )
                let markdown = try Self.formatVideoMarkdown(generated, prompt: prompt, saveAttachment: ctx.saveAttachment)
                return .insertMarkdown(markdown)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.summarize",
            trigger: "summarize",
            aliases: ["summary", "tldr"],
            title: "AI Summarize Note",
            subtitle: "Insert a concise bullet-point summary of this note",
            systemImage: "text.alignleft",
            category: "AI",
            pluginID: Self.pluginID,
            handler: { ctx in
                let noteCtx = AINoteContext(noteTitle: ctx.noteTitle, noteBody: ctx.noteBody)
                let output = try await ctx.aiClient.generateContent(
                    prompt: "Write a concise summary of this note as clear Markdown bullet points.",
                    noteContext: noteCtx,
                    configuration: ctx.aiConfiguration
                )
                return .insertMarkdown(output)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.tasks",
            trigger: "tasks",
            aliases: ["actions", "extract-tasks"],
            title: "AI Extract Tasks",
            subtitle: "Extract actionable tasks (`- [ ]`) from this note",
            systemImage: "checklist",
            category: "AI",
            pluginID: Self.pluginID,
            handler: { ctx in
                let noteCtx = AINoteContext(noteTitle: ctx.noteTitle, noteBody: ctx.noteBody)
                let output = try await ctx.aiClient.generateContent(
                    prompt: "Extract actionable next steps from this note as a Markdown task checklist (`- [ ] ...`).",
                    noteContext: noteCtx,
                    configuration: ctx.aiConfiguration
                )
                return .insertMarkdown(output)
            }
        ))

        registrar.registerSlashCommand(SlashCommandDefinition(
            id: "\(Self.pluginID).slash.continue",
            trigger: "continue",
            aliases: ["next"],
            title: "AI Continue Writing",
            subtitle: "Continue writing naturally from the current note",
            systemImage: "text.append",
            category: "AI",
            pluginID: Self.pluginID,
            handler: { ctx in
                let noteCtx = AINoteContext(noteTitle: ctx.noteTitle, noteBody: ctx.noteBody)
                let output = try await ctx.aiClient.generateContent(
                    prompt: "Continue writing naturally from where this note leaves off, matching its tone and structure.",
                    noteContext: noteCtx,
                    configuration: ctx.aiConfiguration
                )
                return .insertMarkdown(output)
            }
        ))
    }

    // MARK: - Command Palette Commands

    private func registerPaletteCommands(into registrar: any BiseoPluginRegistrar) {
        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.askAI",
            title: "AI: Ask AI to Write...",
            subtitle: "Open the AI writing assistant for the current note",
            category: "AI",
            systemImage: "sparkles",
            shortcutHint: "⌘K",
            keywords: ["ai", "write", "prompt", "assistant", "generate"],
            requiresActiveNote: true,
            pluginID: Self.pluginID,
            handler: { ctx in
                await MainActor.run {
                    ctx.performAppAction(.openAskAISheet)
                }
                return nil
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.quote",
            title: "AI: Generate Quote...",
            subtitle: "Ask AI for a quote and insert it into the active note",
            category: "AI",
            systemImage: "text.quote",
            keywords: ["ai", "quote", "blockquote", "inspiration"],
            requiresActiveNote: true,
            inputPrompt: "Topic or theme for the quote...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let topic = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let prompt = topic.isEmpty
                    ? "Provide one memorable, authentic quote formatted as a single Markdown blockquote with attribution."
                    : "Provide one memorable, authentic quote about \"\(topic)\" formatted as a single Markdown blockquote with attribution."
                let noteCtx = ctx.noteTitle.map { AINoteContext(noteTitle: $0, noteBody: ctx.noteBody ?? "") }
                let output = try await ctx.aiClient.generateContent(
                    prompt: prompt,
                    noteContext: topic.isEmpty ? noteCtx : nil,
                    configuration: ctx.aiConfiguration
                )
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(output))
                }
                return "Inserted AI quote."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.image",
            title: "AI: Generate Image...",
            subtitle: "Generate an AI image and embed it into the active note",
            category: "AI",
            systemImage: "photo.on.rectangle.angled",
            keywords: ["ai", "image", "picture", "draw", "illustration"],
            requiresActiveNote: true,
            inputPrompt: "Describe the image to generate...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let prompt = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let generated = try await ctx.aiClient.generateImage(
                    prompt: prompt,
                    configuration: ctx.aiConfiguration
                )
                let relativePath = try ctx.saveAttachment(generated.data, generated.fileExtension, "ai-image")
                await MainActor.run {
                    ctx.performAppAction(.insertImageInActiveNote(relativePath: relativePath, alt: prompt))
                }
                return "Embedded AI image."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.video",
            title: "AI: Generate Video...",
            subtitle: "Generate an AI video and insert it into the active note",
            category: "AI",
            systemImage: "film",
            keywords: ["ai", "video", "clip", "sora", "movie"],
            requiresActiveNote: true,
            inputPrompt: "Describe the video to generate...",
            pluginID: Self.pluginID,
            handler: { ctx in
                let prompt = ctx.input.trimmingCharacters(in: .whitespacesAndNewlines)
                let generated = try await ctx.aiClient.generateVideo(
                    prompt: prompt,
                    configuration: ctx.aiConfiguration
                )
                let markdown = try Self.formatVideoMarkdown(generated, prompt: prompt, saveAttachment: ctx.saveAttachment)
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(markdown))
                }
                return "Inserted AI video."
            }
        ))

        registrar.registerPaletteCommand(PaletteCommandDefinition(
            id: "\(Self.pluginID).palette.summarize",
            title: "AI: Summarize Current Note",
            subtitle: "Generate a bullet-point summary and insert it into this note",
            category: "AI",
            systemImage: "text.alignleft",
            keywords: ["ai", "summarize", "summary", "tldr"],
            requiresActiveNote: true,
            pluginID: Self.pluginID,
            handler: { ctx in
                let noteCtx = AINoteContext(noteTitle: ctx.noteTitle ?? "Untitled", noteBody: ctx.noteBody ?? "")
                let output = try await ctx.aiClient.generateContent(
                    prompt: "Write a concise summary of this note as clear Markdown bullet points.",
                    noteContext: noteCtx,
                    configuration: ctx.aiConfiguration
                )
                await MainActor.run {
                    ctx.performAppAction(.insertMarkdownInActiveNote(output))
                }
                return "Inserted note summary."
            }
        ))
    }

    private static func formatVideoMarkdown(
        _ generated: AIGeneratedVideo,
        prompt: String,
        saveAttachment: (Data, String, String) throws -> String
    ) throws -> String {
        if let data = generated.data {
            let relPath = try saveAttachment(data, generated.fileExtension, "ai-video")
            return "[🎬 \(prompt)](\(relPath))"
        }
        if let remoteURL = generated.remoteURL {
            return "[🎬 \(prompt)](\(remoteURL.absoluteString))"
        }
        if let status = generated.statusMessage {
            return "> 🎬 **AI Video (\(prompt))**: \(status)"
        }
        return "> 🎬 AI Video requested for: \(prompt)"
    }
}
