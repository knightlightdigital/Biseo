import AppKit
import AVFoundation
import AVKit
import BiseoCore
import SwiftUI
import UniformTypeIdentifiers

enum MarkdownFormatAction {
    case heading1
    case heading2
    case heading3
    case bold
    case italic
    case strikethrough
    case inlineCode
    case bulletList
    case numberedList
    case checklist
    case blockquote
    case wikiLink(String)
    case externalLink(text: String, url: String)
    case insertImage(relativePath: String, alt: String)
    case insertMarkdown(String)
    case removeRange(NSRange)
}

/// Controller bridge so SwiftUI toolbar buttons can invoke formatting operations on the active NSTextView.
@MainActor
final class EditorActionController {
    var applyAction: ((MarkdownFormatAction) -> Void)?
    var getSelectedText: (() -> String)?
}

struct NoteEditorWorkspace: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    let note: NoteDocument

    @State private var draftBody: String
    @State private var draftTitle: String
    @FocusState private var isTitleFocused: Bool
    @State private var newTagInput: String = ""
    @State private var showAddTagPopover = false
    @State private var showWikiLinkSheet = false
    @State private var wikiLinkDraft = ""
    @State private var showExternalLinkSheet = false
    @State private var externalLinkTextDraft = ""
    @State private var externalLinkURLDraft = ""
    @State private var actionController = EditorActionController()
    @State private var slashSession = SlashCommandSession()
    @State private var saveWorkItem: DispatchWorkItem?
    @State private var showDeleteNoteConfirmation = false

    init(note: NoteDocument) {
        self.note = note
        _draftBody = State(initialValue: note.body)
        _draftTitle = State(initialValue: note.title)
    }

    var body: some View {
        @Bindable var state = appState

        HSplitView {
            VStack(spacing: 0) {
                headerBar
                Divider()
                formattingBar
                Divider()
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        editorContent

                        if slashSession.isPresented {
                            SlashCommandMenuOverlay(
                                session: slashSession,
                                theme: appState.activeTheme,
                                containerSize: geo.size,
                                onSelect: { cmd in
                                    executeSlashCommand(
                                        cmd,
                                        triggerRange: slashSession.triggerMatch?.range,
                                        inlineArguments: slashSession.triggerMatch?.inlineArguments ?? ""
                                    )
                                }
                            )
                            .zIndex(20)
                        }

                        if slashSession.isExecuting || slashSession.errorMessage != nil {
                            slashStatusBanner
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                .padding(14)
                                .zIndex(25)
                        }
                    }
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

            if appState.showInspector {
                noteInspector
                    .frame(minWidth: 210, idealWidth: 240, maxWidth: 300)
            }
        }
        .onChange(of: note.body) { _, externalBody in
            // Keep editor synchronized when a task is toggled or file is refreshed externally.
            if externalBody != draftBody {
                draftBody = externalBody
            }
        }
        .onChange(of: note.title) { _, externalTitle in
            if !isTitleFocused && externalTitle != draftTitle {
                draftTitle = externalTitle
            }
        }
        .onChange(of: isTitleFocused) { _, focused in
            if !focused {
                commitTitleRename()
            }
        }
        .onAppear {
            bindActiveEditorCallbacks()
        }
        .onDisappear {
            flushPendingSave()
            commitTitleRename()
            appState.activeEditorInsertMarkdown = nil
            appState.activeEditorInsertImage = nil
        }
        .sheet(isPresented: $showWikiLinkSheet) {
            wikiLinkSheetView
        }
        .sheet(isPresented: $showExternalLinkSheet) {
            externalLinkSheetView
        }
        .sheet(item: Binding(
            get: { slashSession.pendingPromptCommand },
            set: { if $0 == nil { slashSession.pendingPromptCommand = nil } }
        )) { command in
            SlashCommandPromptSheet(
                command: command,
                input: $slashSession.promptInput,
                onCancel: {
                    slashSession.pendingPromptCommand = nil
                    slashSession.pendingPromptRange = nil
                    slashSession.promptInput = ""
                },
                onSubmit: {
                    let input = slashSession.promptInput
                    let range = slashSession.pendingPromptRange
                    slashSession.pendingPromptCommand = nil
                    slashSession.pendingPromptRange = nil
                    slashSession.promptInput = ""
                    runSlashCommand(command, triggerRange: range, arguments: input)
                }
            )
        }
        .sheet(isPresented: $state.showAskAISheet) {
            AskAISheet(
                noteTitle: note.title,
                noteBody: draftBody,
                onInsert: { markdown, placement in
                    insertAIGeneratedMarkdown(markdown, placement: placement)
                }
            )
        }
        .sheet(isPresented: $state.showUnsplashPickerSheet) {
            UnsplashPickerSheet(
                onInsertMarkdown: { markdown in
                    insertAIGeneratedMarkdown(markdown, placement: .atCursor)
                }
            )
        }
        .alert("Move Note to Trash", isPresented: $showDeleteNoteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) {
                flushPendingSave()
                appState.selectedNotePath = nil
                store.deleteNote(at: note.relativePath)
            }
        } message: {
            let days = store.trashRetentionDays
            if days <= 0 {
                Text("Move '\(note.title)' to Trash? You can restore it later from the Trash folder.")
            } else {
                let unit = days == 1 ? "day" : "days"
                Text("Move '\(note.title)' to Trash? It will be permanently deleted after \(days) \(unit).")
            }
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        @Bindable var state = appState

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                TextField("Note Title", text: $draftTitle)
                    .font(.title2.bold())
                    .textFieldStyle(.plain)
                    .focused($isTitleFocused)
                    .onSubmit {
                        commitTitleRename()
                    }

                Spacer()

                Picker("Mode", selection: Binding(
                    get: { appState.editorMode },
                    set: { newMode in
                        flushPendingSave()
                        appState.editorMode = newMode
                        store.setPreferredEditorMode(newMode)
                    }
                )) {
                    Text("Easy").tag(NoteEditorMode.easy)
                    Text("Pro").tag(NoteEditorMode.pro)
                }
                .pickerStyle(.segmented)
                .frame(width: 130)
                .help("Switch between Easy (visual formatted) and Pro (raw Markdown) editing")

                if appState.editorMode == .pro {
                    Toggle(isOn: $state.showProSplitPreview) {
                        Image(systemName: "rectangle.split.2x1")
                    }
                    .toggleStyle(.button)
                    .help("Toggle live side-by-side preview")
                }

                Menu {
                    Button("Reveal Markdown File in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.resolvedURL(for: note.relativePath)])
                    }
                    Button("Open in Default External App") {
                        NSWorkspace.shared.open(store.readableFileURL(for: note.relativePath))
                    }
                    Divider()
                    Button("Delete Note", role: .destructive) {
                        showDeleteNoteConfirmation = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)

                Button {
                    appState.showInspector.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .buttonStyle(.borderless)
                .help("Toggle Backlinks & Tasks Inspector")
            }

            // Tags & file path row
            HStack(spacing: 6) {
                Text(note.relativePath)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(note.allTags, id: \.self) { tag in
                            HStack(spacing: 3) {
                                Text("#\(tag)")
                                    .font(.caption)
                                if note.frontmatterTags.contains(tag) {
                                    Button {
                                        store.removeTag(tag, fromNote: note.relativePath)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(appState.activeTheme.tagBackground.color, in: Capsule())
                            .foregroundStyle(appState.activeTheme.tagText.color)
                        }

                        Button {
                            showAddTagPopover = true
                        } label: {
                            Label("Add Tag", systemImage: "plus")
                                .font(.caption)
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .popover(isPresented: $showAddTagPopover) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Add Tag to Note")
                                    .font(.headline)
                                TextField("e.g. project, work", text: $newTagInput)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 180)
                                    .onSubmit { addTagToNote() }
                                HStack {
                                    Spacer()
                                    Button("Add") { addTagToNote() }
                                        .keyboardShortcut(.defaultAction)
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(appState.activeTheme.backgroundSecondary.color)
    }

    // MARK: - Formatting Bar (Shown in BOTH Easy and Pro Modes)

    private var formattingBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                formatButton("H1", help: "Heading 1") { actionController.applyAction?(.heading1) }
                formatButton("H2", help: "Heading 2") { actionController.applyAction?(.heading2) }
                formatButton("H3", help: "Heading 3") { actionController.applyAction?(.heading3) }

                Divider().frame(height: 16).padding(.horizontal, 4)

                formatIconButton("bold", help: "Bold") { actionController.applyAction?(.bold) }
                formatIconButton("italic", help: "Italic") { actionController.applyAction?(.italic) }
                formatIconButton("strikethrough", help: "Strikethrough") { actionController.applyAction?(.strikethrough) }
                formatIconButton("chevron.left.forwardslash.chevron.right", help: "Inline Code") { actionController.applyAction?(.inlineCode) }

                Divider().frame(height: 16).padding(.horizontal, 4)

                formatIconButton("list.bullet", help: "Bullet List") { actionController.applyAction?(.bulletList) }
                formatIconButton("list.number", help: "Numbered List") { actionController.applyAction?(.numberedList) }
                formatIconButton("checklist", help: "Task Checkbox") { actionController.applyAction?(.checklist) }
                formatIconButton("text.quote", help: "Blockquote") { actionController.applyAction?(.blockquote) }

                Divider().frame(height: 16).padding(.horizontal, 4)

                Button {
                    wikiLinkDraft = ""
                    showWikiLinkSheet = true
                } label: {
                    Label("Link Note", systemImage: "link")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Insert a [[Wiki-Link]] to another note (creates it automatically if new)")

                Button {
                    presentExternalLinkSheet()
                } label: {
                    Label("Web Link", systemImage: "globe")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Insert an external Markdown link [text](url) — works with highlighted text or empty selection")

                Button {
                    insertImageViaPanel()
                } label: {
                    Label("Image", systemImage: "photo.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Insert an image (automatically stored in attachments/)")

                if appState.isAIPluginActive {
                    Button {
                        appState.showAskAISheet = true
                    } label: {
                        Label("Ask AI", systemImage: "sparkles")
                            .font(.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Ask your AI agent to write content in this note (⌘K)")
                }

                Spacer(minLength: 8)

                Text(appState.editorMode == .easy ? "Easy Mode · Visual" : "Pro Mode · Markdown")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(appState.activeTheme.backgroundSecondary.color)
    }

    private func formatButton(_ label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(minWidth: 24, minHeight: 20)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func formatIconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption.weight(.medium))
                .frame(width: 24, height: 20)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    // MARK: - Editor Area

    @ViewBuilder
    private var editorContent: some View {
        if appState.editorMode == .easy {
            EasyMarkdownEditorRepresentable(
                markdown: $draftBody,
                vaultRootURL: store.vaultRootURL,
                fileSystem: store.fileSystem,
                theme: appState.activeTheme,
                actionController: actionController,
                slashSession: slashSession,
                slashRegistry: appState.pluginManager.slashCommands,
                onTextChanged: { scheduleSave($0) },
                onOpenWikiLink: { target in
                    flushPendingSave()
                    appState.openOrCreateWikiLink(target, using: store)
                },
                onEmbedImage: { image in
                    store.embedImage(image)
                },
                onEmbedImageURL: { url in
                    store.embedImageFile(from: url)
                },
                onExecuteSlashCommand: { cmd, range, args in
                    executeSlashCommand(cmd, triggerRange: range, inlineArguments: args)
                }
            )
            .id("easy-\(note.relativePath)-\(appState.activeTheme.id)")
        } else {
            if appState.showProSplitPreview {
                HSplitView {
                    proEditorView
                    proPreviewPane
                        .frame(minWidth: 220)
                }
            } else {
                proEditorView
            }
        }
    }

    private var proEditorView: some View {
        ProMarkdownEditorRepresentable(
            markdown: $draftBody,
            theme: appState.activeTheme,
            actionController: actionController,
            slashSession: slashSession,
            slashRegistry: appState.pluginManager.slashCommands,
            onTextChanged: { scheduleSave($0) },
            onOpenWikiLink: { target in
                flushPendingSave()
                appState.openOrCreateWikiLink(target, using: store)
            },
            onEmbedImage: { image in
                store.embedImage(image)
            },
            onEmbedImageURL: { url in
                store.embedImageFile(from: url)
            },
            onExecuteSlashCommand: { cmd, range, args in
                executeSlashCommand(cmd, triggerRange: range, inlineArguments: args)
            }
        )
        .id("pro-\(note.relativePath)-\(appState.activeTheme.id)")
    }

    private var proPreviewPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.activeTheme.textSecondary.color)
                    .padding(.bottom, 4)

                AttributedTextPreview(
                    attributedString: MarkdownRichTextConverter.attributedString(
                        from: draftBody,
                        vaultRootURL: store.vaultRootURL,
                        fileSystem: store.fileSystem,
                        theme: appState.activeTheme
                    )
                )
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(appState.activeTheme.background.color)
    }

    // MARK: - Inspector (Links, Backlinks, Tasks in Note)

    private var noteInspector: some View {
        let backlinks = store.backlinks(for: note)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Outgoing Wiki-Links
                VStack(alignment: .leading, spacing: 6) {
                    Label("Outgoing Links (\(note.outgoingLinks.count))", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if note.outgoingLinks.isEmpty {
                        Text("Use [[Note Name]] to link or auto-create notes.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(note.outgoingLinks, id: \.self) { link in
                            let exists = store.resolveNote(matching: link.target) != nil
                            Button {
                                flushPendingSave()
                                appState.openOrCreateWikiLink(link.target, using: store)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: exists ? "doc.text" : "plus.circle.dashed")
                                        .foregroundStyle(exists ? Color.accentColor : Color.orange)
                                    Text(link.displayText)
                                        .lineLimit(1)
                                    Spacer()
                                    if !exists {
                                        Text("Create")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .font(.caption)
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                // Backlinks
                VStack(alignment: .leading, spacing: 6) {
                    Label("Backlinks (\(backlinks.count))", systemImage: "arrow.down.left.square")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if backlinks.isEmpty {
                        Text("No other notes link here yet.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(backlinks) { source in
                            Button {
                                flushPendingSave()
                                appState.openNote(at: source.relativePath)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .foregroundStyle(.secondary)
                                    Text(source.title)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .font(.caption)
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                // Tasks inside this note
                VStack(alignment: .leading, spacing: 6) {
                    Label("Tasks in Note (\(note.tasks.count))", systemImage: "checklist")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if note.tasks.isEmpty {
                        Text("Add `- [ ] Task` to track tasks inside this note.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(note.tasks) { task in
                            Button {
                                flushPendingSave()
                                store.toggleTask(task)
                            } label: {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(task.isCompleted ? Color.green : Color.secondary)
                                    Text(task.text)
                                        .font(.caption)
                                        .strikethrough(task.isCompleted)
                                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(appState.activeTheme.backgroundSecondary.color)
    }

    // MARK: - Wiki-Link Sheet

    private var wikiLinkSheetView: some View {
        let matching = store.notes.filter {
            wikiLinkDraft.isEmpty || $0.title.localizedCaseInsensitiveContains(wikiLinkDraft)
        }

        return VStack(alignment: .leading, spacing: 12) {
            Text("Insert Note Link")
                .font(.headline)
            Text("Choose an existing note or type a new name. If the note doesn't exist yet, it will be created automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Note name (e.g. Project Roadmap)", text: $wikiLinkDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { insertWikiLinkAndCreateIfNeeded() }

            List(matching.prefix(8)) { existing in
                Button {
                    wikiLinkDraft = existing.title
                    insertWikiLinkAndCreateIfNeeded()
                } label: {
                    HStack {
                        Image(systemName: "doc.text")
                        Text(existing.title)
                        Spacer()
                        if !existing.folderPath.isEmpty {
                            Text(existing.folderPath)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(height: 150)

            HStack {
                Spacer()
                Button("Cancel") { showWikiLinkSheet = false }
                Button("Insert Link") { insertWikiLinkAndCreateIfNeeded() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(wikiLinkDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    // MARK: - External Link Sheet

    private var externalLinkSheetView: some View {
        let trimmedURL = externalLinkURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Insert External Link")
                .font(.headline)
            Text("Add a Markdown web or email link. Highlighted text is pre-filled automatically, or enter both fields below.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Link Text")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("Display text (optional — defaults to URL)", text: $externalLinkTextDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { insertExternalLink() }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("URL")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("https://example.com", text: $externalLinkURLDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { insertExternalLink() }
            }

            HStack {
                Spacer()
                Button("Cancel") { showExternalLinkSheet = false }
                Button("Insert Link") { insertExternalLink() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedURL.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    // MARK: - Slash Command Execution & Status

    private var slashStatusBanner: some View {
        HStack(spacing: 8) {
            if slashSession.isExecuting {
                ProgressView()
                    .controlSize(.small)
                Text(slashSession.executingLabel)
                    .font(.caption)
            } else if let err = slashSession.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                Button {
                    slashSession.errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(appState.activeTheme.border.color, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private func bindActiveEditorCallbacks() {
        appState.activeEditorInsertMarkdown = { markdown in
            insertAIGeneratedMarkdown(markdown, placement: .atCursor)
        }
        appState.activeEditorInsertImage = { relativePath, alt in
            actionController.applyAction?(.insertImage(relativePath: relativePath, alt: alt))
        }
    }

    private func executeSlashCommand(
        _ command: SlashCommandDefinition,
        triggerRange: NSRange?,
        inlineArguments: String
    ) {
        slashSession.dismissMenu()
        slashSession.errorMessage = nil

        let trimmedArgs = inlineArguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if command.argumentPrompt != nil && trimmedArgs.isEmpty {
            slashSession.pendingPromptCommand = command
            slashSession.pendingPromptRange = triggerRange
            slashSession.promptInput = ""
            return
        }

        runSlashCommand(command, triggerRange: triggerRange, arguments: trimmedArgs)
    }

    private func runSlashCommand(
        _ command: SlashCommandDefinition,
        triggerRange: NSRange?,
        arguments: String
    ) {
        if let triggerRange {
            actionController.applyAction?(.removeRange(triggerRange))
        }

        let attachmentManager = store.attachmentManager
        let aiClient = AIAgentClient(keyStorage: appState.apiKeyStorage)
        let context = SlashCommandContext(
            noteTitle: note.title,
            noteBody: draftBody,
            noteRelativePath: note.relativePath,
            selectedText: nil,
            arguments: arguments,
            aiConfiguration: appState.aiConfiguration,
            aiClient: aiClient,
            saveAttachment: { [store] data, ext, name in
                let path = try attachmentManager.saveImageData(data, fileExtension: ext, preferredName: name)
                Task { @MainActor in
                    store.refreshStoredFiles()
                }
                return path
            }
        )

        slashSession.isExecuting = true
        slashSession.executingLabel = "Running \(command.displayTrigger)..."
        slashSession.errorMessage = nil

        Task {
            do {
                let result = try await command.handler(context)
                await MainActor.run {
                    slashSession.isExecuting = false
                    applySlashCommandResult(result)
                }
            } catch {
                await MainActor.run {
                    slashSession.isExecuting = false
                    slashSession.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applySlashCommandResult(_ result: SlashCommandResult) {
        switch result {
        case .insertMarkdown(let markdown):
            insertAIGeneratedMarkdown(markdown, placement: .atCursor)
        case .insertImage(let relativePath, let alt):
            actionController.applyAction?(.insertImage(relativePath: relativePath, alt: alt))
        case .applyFormat(let format):
            switch format {
            case .heading1: actionController.applyAction?(.heading1)
            case .heading2: actionController.applyAction?(.heading2)
            case .heading3: actionController.applyAction?(.heading3)
            case .bold: actionController.applyAction?(.bold)
            case .italic: actionController.applyAction?(.italic)
            case .strikethrough: actionController.applyAction?(.strikethrough)
            case .bulletList: actionController.applyAction?(.bulletList)
            case .numberedList: actionController.applyAction?(.numberedList)
            case .checklist: actionController.applyAction?(.checklist)
            case .blockquote: actionController.applyAction?(.blockquote)
            case .inlineCode: actionController.applyAction?(.inlineCode)
            case .wikiLinkPrompt:
                wikiLinkDraft = ""
                showWikiLinkSheet = true
            case .externalLinkPrompt:
                presentExternalLinkSheet()
            case .imagePicker:
                insertImageViaPanel()
            case .unsplashPicker:
                appState.showUnsplashPickerSheet = true
            }
        case .message(let msg):
            appState.commandStatusMessage = msg
        case .none:
            break
        }
    }

    // MARK: - Helpers

    private func insertWikiLinkAndCreateIfNeeded() {
        let target = wikiLinkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }

        // Requirement 1: Notes can be created by default just by making the link!
        if store.resolveNote(matching: target) == nil {
            store.openOrCreateLinkedNote(target: target, defaultFolder: note.folderPath)
        }
        actionController.applyAction?(.wikiLink(target))
        showWikiLinkSheet = false
    }

    private func presentExternalLinkSheet() {
        let selected = (actionController.getSelectedText?() ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = selected.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") || lower.hasPrefix("mailto:") {
            externalLinkTextDraft = ""
            externalLinkURLDraft = selected
        } else {
            externalLinkTextDraft = selected
            externalLinkURLDraft = ""
        }
        showExternalLinkSheet = true
    }

    private func insertExternalLink() {
        let normalizedURL = MarkdownRichTextConverter.normalizedExternalURLString(externalLinkURLDraft)
        guard !normalizedURL.isEmpty else { return }
        let trimmedText = externalLinkTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmedText.isEmpty ? externalLinkURLDraft.trimmingCharacters(in: .whitespacesAndNewlines) : trimmedText
        actionController.applyAction?(.externalLink(text: label, url: normalizedURL))
        showExternalLinkSheet = false
    }

    private func insertImageViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "Insert Image"
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let relPath = store.embedImageFile(from: url) {
            let alt = url.deletingPathExtension().lastPathComponent
            actionController.applyAction?(.insertImage(relativePath: relPath, alt: alt))
        }
    }

    private func insertAIGeneratedMarkdown(_ markdown: String, placement: AIInsertionPlacement) {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switch placement {
        case .atCursor:
            actionController.applyAction?(.insertMarkdown(trimmed))
        case .appendToEnd:
            let separator = draftBody.isEmpty || draftBody.hasSuffix("\n\n")
                ? ""
                : (draftBody.hasSuffix("\n") ? "\n" : "\n\n")
            let updated = draftBody + separator + trimmed + "\n"
            draftBody = updated
            store.saveNoteBody(updated, for: note.relativePath)
        case .replaceNote:
            draftBody = trimmed + "\n"
            store.saveNoteBody(draftBody, for: note.relativePath)
        }
    }

    private func addTagToNote() {
        let cleaned = TagNormalizer.normalize(newTagInput)
        guard !cleaned.isEmpty else { return }
        store.addTag(cleaned, toNote: note.relativePath)
        newTagInput = ""
        showAddTagPopover = false
    }

    private func commitTitleRename() {
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            draftTitle = note.title
            return
        }
        guard let currentNote = store.note(at: note.relativePath) else { return }
        guard trimmed != currentNote.title else {
            if draftTitle != currentNote.title {
                draftTitle = currentNote.title
            }
            return
        }

        flushPendingSave()
        let updatedBody = MarkdownParser.replacingLeadingHeading(in: draftBody, with: trimmed)
        if updatedBody != draftBody {
            draftBody = updatedBody
        }
        let wasSelected = appState.selectedNotePath == note.relativePath
        if let newPath = store.renameNote(at: note.relativePath, toNewTitle: trimmed) {
            if wasSelected {
                appState.selectedNotePath = newPath
            }
        } else {
            draftTitle = currentNote.title
        }
    }

    private func scheduleSave(_ newBody: String) {
        if let heading = MarkdownParser.extractLeadingHeading(from: newBody), !isTitleFocused {
            draftTitle = heading
        }
        saveWorkItem?.cancel()
        let path = note.relativePath
        let item = DispatchWorkItem { [store] in
            Task { @MainActor in
                store.saveNoteBody(newBody, for: path)
            }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func flushPendingSave() {
        guard let item = saveWorkItem else { return }
        item.cancel()
        saveWorkItem = nil
        store.saveNoteBody(draftBody, for: note.relativePath)
    }
}

// MARK: - Easy Mode Rich Text Editor (NSTextView)

private struct EasyMarkdownEditorRepresentable: NSViewRepresentable {
    @Binding var markdown: String
    let vaultRootURL: URL
    let fileSystem: VaultFileSystem
    let theme: BiseoTheme
    let actionController: EditorActionController
    let slashSession: SlashCommandSession
    let slashRegistry: SlashCommandRegistry
    let onTextChanged: (String) -> Void
    let onOpenWikiLink: (String) -> Void
    let onEmbedImage: (NSImage) -> String?
    let onEmbedImageURL: (URL) -> String?
    let onExecuteSlashCommand: (SlashCommandDefinition, NSRange?, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = theme.background.nsColor

        let textView = BiseoImageDropTextView()
        textView.delegate = context.coordinator
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.font = MarkdownRichTextConverter.bodyFont
        textView.textColor = theme.text.nsColor
        textView.insertionPointColor = theme.accent.nsColor
        textView.backgroundColor = theme.background.nsColor
        textView.linkTextAttributes = [
            .foregroundColor: theme.link.nsColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        textView.onPasteOrDropImage = { [weak coordinator = context.coordinator] image in
            coordinator?.handleImageInsert(image)
        }
        textView.onDropImageURL = { [weak coordinator = context.coordinator] url in
            coordinator?.handleImageFileInsert(url)
        }
        textView.onSlashMenuKeyDown = { [weak coordinator = context.coordinator] event in
            coordinator?.handleSlashMenuKeyDown(event) ?? false
        }
        textView.onLayoutDidChange = { [weak coordinator = context.coordinator] in
            coordinator?.scheduleVideoPlayerSync()
        }

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.loadMarkdown(markdown)

        actionController.applyAction = { [weak coordinator = context.coordinator] action in
            coordinator?.apply(action)
        }
        actionController.getSelectedText = { [weak coordinator = context.coordinator] in
            coordinator?.selectedText() ?? ""
        }

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.isUpdatingFromUser && context.coordinator.lastSyncedMarkdown != markdown {
            context.coordinator.loadMarkdown(markdown)
        } else {
            context.coordinator.scheduleVideoPlayerSync()
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EasyMarkdownEditorRepresentable
        weak var scrollView: NSScrollView?
        weak var textView: BiseoImageDropTextView?
        var isUpdatingFromUser = false
        var lastSyncedMarkdown = ""
        private var videoPlayerViews: [String: AVPlayerView] = [:]
        private nonisolated(unsafe) var remoteImageObserver: NSObjectProtocol?

        init(parent: EasyMarkdownEditorRepresentable) {
            self.parent = parent
            super.init()
            remoteImageObserver = NotificationCenter.default.addObserver(
                forName: MarkdownRichTextConverter.remoteImageDidLoadNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let urlString = notification.object as? String else { return }
                Task { @MainActor [weak self] in
                    guard let textView = self?.textView else { return }
                    MarkdownRichTextConverter.refreshRemoteImageAttachments(in: textView, loadedURL: urlString)
                }
            }
        }

        deinit {
            if let observer = remoteImageObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            let views = videoPlayerViews
            Task { @MainActor in
                for playerView in views.values {
                    playerView.player?.pause()
                    playerView.removeFromSuperview()
                }
            }
        }

        func teardown() {
            if let observer = remoteImageObserver {
                NotificationCenter.default.removeObserver(observer)
                remoteImageObserver = nil
            }
            for playerView in videoPlayerViews.values {
                playerView.player?.pause()
                playerView.removeFromSuperview()
            }
            videoPlayerViews.removeAll()
            textView?.clearUndoHistory()
            textView?.delegate = nil
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            (view as? BiseoImageDropTextView)?.dedicatedUndoManager
        }

        func loadMarkdown(_ md: String) {
            guard let textView else { return }
            let rendered = MarkdownRichTextConverter.attributedString(
                from: md,
                vaultRootURL: parent.vaultRootURL,
                fileSystem: parent.fileSystem,
                theme: parent.theme
            )
            textView.clearUndoHistory()
            textView.textStorage?.setAttributedString(rendered)
            lastSyncedMarkdown = md
            scheduleVideoPlayerSync()
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, let storage = textView.textStorage else { return }
            isUpdatingFromUser = true
            let md = MarkdownRichTextConverter.markdown(from: storage)
            lastSyncedMarkdown = md
            parent.markdown = md
            parent.onTextChanged(md)
            isUpdatingFromUser = false
            updateSlashTrigger()
            scheduleVideoPlayerSync()
        }

        func scheduleVideoPlayerSync() {
            DispatchQueue.main.async { [weak self] in
                self?.syncVideoPlayerViews()
            }
        }

        func syncVideoPlayerViews() {
            guard let textView,
                  let storage = textView.textStorage,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return
            }

            layoutManager.ensureLayout(for: textContainer)
            let origin = textView.textContainerOrigin
            var activeKeys = Set<String>()
            var pathCounts: [String: Int] = [:]

            storage.enumerateAttribute(.biseoVideoRelativePath, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
                guard let relativePath = value as? String, !relativePath.isEmpty else { return }
                let occurrence = pathCounts[relativePath, default: 0]
                pathCounts[relativePath] = occurrence + 1
                let key = "\(relativePath)#\(occurrence)"
                activeKeys.insert(key)

                let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                var rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                rect.origin.x += origin.x
                rect.origin.y += origin.y
                let targetSize = MarkdownRichTextConverter.videoAttachmentSize
                if rect.width < 40 || rect.height < 40 {
                    rect.size = targetSize
                }

                let playerView: AVPlayerView
                if let existing = videoPlayerViews[key] {
                    playerView = existing
                } else {
                    let pv = AVPlayerView()
                    pv.controlsStyle = .inline
                    pv.showsFullScreenToggleButton = true
                    pv.wantsLayer = true
                    pv.layer?.cornerRadius = 8
                    pv.layer?.masksToBounds = true
                    pv.layer?.backgroundColor = NSColor.black.cgColor

                    let videoURL: URL?
                    if relativePath.lowercased().hasPrefix("http://") || relativePath.lowercased().hasPrefix("https://") {
                        videoURL = URL(string: relativePath)
                    } else {
                        videoURL = parent.fileSystem.readableFileURL(forRelativePath: relativePath)
                    }
                    if let videoURL {
                        pv.player = AVPlayer(url: videoURL)
                    }
                    videoPlayerViews[key] = pv
                    playerView = pv
                }

                playerView.frame = rect
                if playerView.superview !== textView {
                    textView.addSubview(playerView)
                }
            }

            for (key, playerView) in videoPlayerViews where !activeKeys.contains(key) {
                playerView.player?.pause()
                playerView.removeFromSuperview()
                videoPlayerViews.removeValue(forKey: key)
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateSlashTrigger()
        }

        private func updateSlashTrigger() {
            guard let textView else { return }
            let sel = textView.selectedRange()
            guard sel.length == 0 else {
                parent.slashSession.dismissMenu()
                return
            }
            if let match = SlashCommandParser.detectTrigger(
                in: textView.string,
                cursorUTF16Offset: sel.location,
                registry: parent.slashRegistry
            ) {
                let commands = parent.slashRegistry.matching(query: match.rawQuery)
                let anchor = caretAnchorPoint(in: textView, scrollView: scrollView, at: sel.location)
                parent.slashSession.update(match: match, commands: commands, anchor: anchor)
            } else {
                parent.slashSession.dismissMenu()
            }
        }

        func handleSlashMenuKeyDown(_ event: NSEvent) -> Bool {
            guard parent.slashSession.isPresented else { return false }
            switch event.keyCode {
            case 125: // Down Arrow
                parent.slashSession.moveSelectionDown()
                return true
            case 126: // Up Arrow
                parent.slashSession.moveSelectionUp()
                return true
            case 36, 76, 48: // Return, Enter, Tab
                if let cmd = parent.slashSession.selectedCommand {
                    parent.onExecuteSlashCommand(
                        cmd,
                        parent.slashSession.triggerMatch?.range,
                        parent.slashSession.triggerMatch?.inlineArguments ?? ""
                    )
                    return true
                }
                return false
            case 53: // Escape
                parent.slashSession.dismissMenu()
                return true
            default:
                return false
            }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let storage = textView.textStorage,
               charIndex < storage.length,
               let target = storage.attribute(.biseoWikiLinkTarget, at: charIndex, effectiveRange: nil) as? String {
                parent.onOpenWikiLink(target)
                return true
            }
            if let url = link as? URL, url.scheme == "biseo-note" {
                let target = url.host?.removingPercentEncoding ?? url.absoluteString.replacingOccurrences(of: "biseo-note://", with: "")
                parent.onOpenWikiLink(target)
                return true
            }
            if let storage = textView.textStorage,
               charIndex < storage.length,
               let rawURL = storage.attribute(.biseoExternalLinkURL, at: charIndex, effectiveRange: nil) as? String,
               let url = MarkdownRichTextConverter.safeExternalURL(from: rawURL) {
                NSWorkspace.shared.open(url)
                return true
            }
            return false
        }

        func selectedText() -> String {
            guard let textView else { return "" }
            let range = textView.selectedRange()
            guard range.length > 0 else { return "" }
            return (textView.string as NSString).substring(with: range)
        }

        func handleImageInsert(_ image: NSImage) {
            guard let relPath = parent.onEmbedImage(image) else { return }
            apply(.insertImage(relativePath: relPath, alt: "image"))
        }

        func handleImageFileInsert(_ url: URL) {
            guard let relPath = parent.onEmbedImageURL(url) else { return }
            let alt = url.deletingPathExtension().lastPathComponent
            apply(.insertImage(relativePath: relPath, alt: alt))
        }

        func apply(_ action: MarkdownFormatAction) {
            guard let textView, let storage = textView.textStorage else { return }
            let selectedRange = textView.selectedRange()
            let nsString = storage.string as NSString
            let lineRange = nsString.lineRange(for: selectedRange)

            switch action {
            case .heading1:
                applyBlockStyle(.heading1, font: MarkdownRichTextConverter.h1Font, to: lineRange, in: storage)
            case .heading2:
                applyBlockStyle(.heading2, font: MarkdownRichTextConverter.h2Font, to: lineRange, in: storage)
            case .heading3:
                applyBlockStyle(.heading3, font: MarkdownRichTextConverter.h3Font, to: lineRange, in: storage)
            case .bold:
                toggleFontTrait(.boldFontMask, range: selectedRange, in: textView)
            case .italic:
                toggleFontTrait(.italicFontMask, range: selectedRange, in: textView)
            case .strikethrough:
                if selectedRange.length > 0 {
                    let current = storage.attribute(.strikethroughStyle, at: selectedRange.location, effectiveRange: nil) as? Int ?? 0
                    storage.addAttribute(.strikethroughStyle, value: current == 0 ? NSUnderlineStyle.single.rawValue : 0, range: selectedRange)
                }
            case .inlineCode:
                if selectedRange.length > 0 {
                    storage.addAttributes([
                        .font: MarkdownRichTextConverter.monoFont,
                        .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.35),
                        .biseoCodeInline: true
                    ], range: selectedRange)
                }
            case .bulletList:
                prefixLine("• ", blockType: .bulletList, lineRange: lineRange, in: textView)
            case .numberedList:
                prefixLine("1. ", blockType: .numberedList, lineRange: lineRange, in: textView)
            case .checklist:
                prefixLine("☐ ", blockType: .taskOpen, lineRange: lineRange, in: textView)
            case .blockquote:
                applyBlockStyle(.blockquote, font: MarkdownRichTextConverter.italicFont, color: .secondaryLabelColor, to: lineRange, in: storage)
            case .wikiLink(let target):
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: MarkdownRichTextConverter.bodyFont,
                    .foregroundColor: NSColor.controlAccentColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .biseoWikiLinkTarget: target
                ]
                if let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                   let url = URL(string: "biseo-note://\(encoded)") {
                    attrs[.link] = url
                }
                let linkStr = NSAttributedString(string: target, attributes: attrs)
                storage.replaceCharacters(in: selectedRange, with: linkStr)
                textView.setSelectedRange(NSRange(location: selectedRange.location + linkStr.length, length: 0))
            case .externalLink(let text, let urlString):
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: MarkdownRichTextConverter.bodyFont,
                    .foregroundColor: parent.theme.link.nsColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .biseoExternalLinkURL: urlString
                ]
                if let url = URL(string: MarkdownRichTextConverter.normalizedExternalURLString(urlString)) {
                    attrs[.link] = url
                }
                let linkStr = NSAttributedString(string: text, attributes: attrs)
                storage.replaceCharacters(in: selectedRange, with: linkStr)
                textView.setSelectedRange(NSRange(location: selectedRange.location + linkStr.length, length: 0))
            case .insertImage(let relativePath, let alt):
                let attachmentStr = MarkdownRichTextConverter.makeImageAttachmentString(
                    alt: alt,
                    relativePath: relativePath,
                    vaultRootURL: parent.vaultRootURL,
                    fileSystem: parent.fileSystem
                )
                let insertion = NSMutableAttributedString(string: "\n")
                insertion.append(attachmentStr)
                insertion.append(NSAttributedString(string: "\n", attributes: [.font: MarkdownRichTextConverter.bodyFont, .foregroundColor: NSColor.labelColor]))
                storage.replaceCharacters(in: selectedRange, with: insertion)
                textView.setSelectedRange(NSRange(location: selectedRange.location + insertion.length, length: 0))
            case .insertMarkdown(let markdown):
                let rendered = MarkdownRichTextConverter.attributedString(
                    from: markdown,
                    vaultRootURL: parent.vaultRootURL,
                    fileSystem: parent.fileSystem,
                    theme: parent.theme
                )
                let insertion = NSMutableAttributedString()
                if selectedRange.location > 0 {
                    insertion.append(NSAttributedString(string: "\n", attributes: [.font: MarkdownRichTextConverter.bodyFont, .foregroundColor: parent.theme.text.nsColor]))
                }
                insertion.append(rendered)
                insertion.append(NSAttributedString(string: "\n", attributes: [.font: MarkdownRichTextConverter.bodyFont, .foregroundColor: parent.theme.text.nsColor]))
                storage.replaceCharacters(in: selectedRange, with: insertion)
                textView.setSelectedRange(NSRange(location: selectedRange.location + insertion.length, length: 0))
            case .removeRange(let range):
                let clampedLoc = min(max(0, range.location), storage.length)
                let clampedLen = min(max(0, range.length), storage.length - clampedLoc)
                let safeRange = NSRange(location: clampedLoc, length: clampedLen)
                storage.replaceCharacters(in: safeRange, with: "")
                textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            }

            textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
        }

        private func applyBlockStyle(
            _ blockType: BiseoBlockType,
            font: NSFont,
            color: NSColor = .labelColor,
            to range: NSRange,
            in storage: NSTextStorage
        ) {
            storage.addAttributes([
                .font: font,
                .foregroundColor: color,
                .biseoBlockType: blockType.rawValue
            ], range: range)
        }

        private func toggleFontTrait(_ trait: NSFontTraitMask, range: NSRange, in textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            if range.length == 0 {
                var attrs = textView.typingAttributes
                let currentFont = (attrs[.font] as? NSFont) ?? MarkdownRichTextConverter.bodyFont
                let hasTrait = NSFontManager.shared.traits(of: currentFont).contains(trait)
                attrs[.font] = hasTrait
                    ? NSFontManager.shared.convert(currentFont, toNotHaveTrait: trait)
                    : NSFontManager.shared.convert(currentFont, toHaveTrait: trait)
                textView.typingAttributes = attrs
                return
            }

            storage.enumerateAttribute(.font, in: range, options: []) { value, subRange, _ in
                let font = (value as? NSFont) ?? MarkdownRichTextConverter.bodyFont
                let hasTrait = NSFontManager.shared.traits(of: font).contains(trait)
                let updated = hasTrait
                    ? NSFontManager.shared.convert(font, toNotHaveTrait: trait)
                    : NSFontManager.shared.convert(font, toHaveTrait: trait)
                storage.addAttribute(.font, value: updated, range: subRange)
            }
        }

        private func prefixLine(_ prefix: String, blockType: BiseoBlockType, lineRange: NSRange, in textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: MarkdownRichTextConverter.bodyFont,
                .foregroundColor: NSColor.labelColor,
                .biseoBlockType: blockType.rawValue
            ]
            storage.insert(NSAttributedString(string: prefix, attributes: attrs), at: lineRange.location)
            storage.addAttribute(.biseoBlockType, value: blockType.rawValue, range: NSRange(location: lineRange.location, length: lineRange.length + prefix.count))
        }
    }
}

// MARK: - Pro Mode Raw Markdown Editor (NSTextView)

private struct ProMarkdownEditorRepresentable: NSViewRepresentable {
    @Binding var markdown: String
    let theme: BiseoTheme
    let actionController: EditorActionController
    let slashSession: SlashCommandSession
    let slashRegistry: SlashCommandRegistry
    let onTextChanged: (String) -> Void
    let onOpenWikiLink: (String) -> Void
    let onEmbedImage: (NSImage) -> String?
    let onEmbedImageURL: (URL) -> String?
    let onExecuteSlashCommand: (SlashCommandDefinition, NSRange?, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = theme.background.nsColor

        let textView = BiseoImageDropTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.textColor = theme.text.nsColor
        textView.insertionPointColor = theme.accent.nsColor
        textView.backgroundColor = theme.background.nsColor
        textView.linkTextAttributes = [
            .foregroundColor: theme.link.nsColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        textView.onPasteOrDropImage = { [weak coordinator = context.coordinator] image in
            coordinator?.handleImageInsert(image)
        }
        textView.onDropImageURL = { [weak coordinator = context.coordinator] url in
            coordinator?.handleImageFileInsert(url)
        }
        textView.onSlashMenuKeyDown = { [weak coordinator = context.coordinator] event in
            coordinator?.handleSlashMenuKeyDown(event) ?? false
        }

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.loadMarkdown(markdown)

        actionController.applyAction = { [weak coordinator = context.coordinator] action in
            coordinator?.apply(action)
        }
        actionController.getSelectedText = { [weak coordinator = context.coordinator] in
            coordinator?.selectedText() ?? ""
        }

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.isUpdatingFromUser && context.coordinator.lastSyncedMarkdown != markdown {
            context.coordinator.loadMarkdown(markdown)
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ProMarkdownEditorRepresentable
        weak var scrollView: NSScrollView?
        weak var textView: BiseoImageDropTextView?
        var isUpdatingFromUser = false
        var lastSyncedMarkdown = ""

        init(parent: ProMarkdownEditorRepresentable) {
            self.parent = parent
        }

        func teardown() {
            textView?.clearUndoHistory()
            textView?.delegate = nil
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            (view as? BiseoImageDropTextView)?.dedicatedUndoManager
        }

        func loadMarkdown(_ md: String) {
            guard let textView, let storage = textView.textStorage else { return }
            let prevSelection = textView.selectedRange()
            textView.clearUndoHistory()
            storage.setAttributedString(NSAttributedString(string: md))
            MarkdownRichTextConverter.applyProSyntaxHighlighting(to: storage, theme: parent.theme)
            let clampedLoc = min(prevSelection.location, (md as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            lastSyncedMarkdown = md
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, let storage = textView.textStorage else { return }
            isUpdatingFromUser = true
            let selection = textView.selectedRange()
            let md = storage.string
            MarkdownRichTextConverter.applyProSyntaxHighlighting(to: storage, theme: parent.theme)
            textView.setSelectedRange(selection)
            lastSyncedMarkdown = md
            parent.markdown = md
            parent.onTextChanged(md)
            isUpdatingFromUser = false
            updateSlashTrigger()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateSlashTrigger()
        }

        private func updateSlashTrigger() {
            guard let textView else { return }
            let sel = textView.selectedRange()
            guard sel.length == 0 else {
                parent.slashSession.dismissMenu()
                return
            }
            if let match = SlashCommandParser.detectTrigger(
                in: textView.string,
                cursorUTF16Offset: sel.location,
                registry: parent.slashRegistry
            ) {
                let commands = parent.slashRegistry.matching(query: match.rawQuery)
                let anchor = caretAnchorPoint(in: textView, scrollView: scrollView, at: sel.location)
                parent.slashSession.update(match: match, commands: commands, anchor: anchor)
            } else {
                parent.slashSession.dismissMenu()
            }
        }

        func handleSlashMenuKeyDown(_ event: NSEvent) -> Bool {
            guard parent.slashSession.isPresented else { return false }
            switch event.keyCode {
            case 125: // Down Arrow
                parent.slashSession.moveSelectionDown()
                return true
            case 126: // Up Arrow
                parent.slashSession.moveSelectionUp()
                return true
            case 36, 76, 48: // Return, Enter, Tab
                if let cmd = parent.slashSession.selectedCommand {
                    parent.onExecuteSlashCommand(
                        cmd,
                        parent.slashSession.triggerMatch?.range,
                        parent.slashSession.triggerMatch?.inlineArguments ?? ""
                    )
                    return true
                }
                return false
            case 53: // Escape
                parent.slashSession.dismissMenu()
                return true
            default:
                return false
            }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let storage = textView.textStorage,
               charIndex < storage.length,
               let target = storage.attribute(.biseoWikiLinkTarget, at: charIndex, effectiveRange: nil) as? String {
                parent.onOpenWikiLink(target)
                return true
            }
            if let url = link as? URL, url.scheme == "biseo-note" {
                let target = url.host?.removingPercentEncoding ?? url.absoluteString.replacingOccurrences(of: "biseo-note://", with: "")
                parent.onOpenWikiLink(target)
                return true
            }
            if let storage = textView.textStorage,
               charIndex < storage.length,
               let rawURL = storage.attribute(.biseoExternalLinkURL, at: charIndex, effectiveRange: nil) as? String,
               let url = MarkdownRichTextConverter.safeExternalURL(from: rawURL) {
                NSWorkspace.shared.open(url)
                return true
            }
            return false
        }

        func selectedText() -> String {
            guard let textView else { return "" }
            let range = textView.selectedRange()
            guard range.length > 0 else { return "" }
            return (textView.string as NSString).substring(with: range)
        }

        func handleImageInsert(_ image: NSImage) {
            guard let relPath = parent.onEmbedImage(image) else { return }
            apply(.insertImage(relativePath: relPath, alt: "image"))
        }

        func handleImageFileInsert(_ url: URL) {
            guard let relPath = parent.onEmbedImageURL(url) else { return }
            let alt = url.deletingPathExtension().lastPathComponent
            apply(.insertImage(relativePath: relPath, alt: alt))
        }

        func apply(_ action: MarkdownFormatAction) {
            guard let textView else { return }
            let range = textView.selectedRange()
            let nsText = textView.string as NSString
            let selected = nsText.substring(with: range)

            switch action {
            case .heading1: insertLinePrefix("# ", in: textView)
            case .heading2: insertLinePrefix("## ", in: textView)
            case .heading3: insertLinePrefix("### ", in: textView)
            case .bold: wrapSelection(prefix: "**", suffix: "**", placeholder: "bold text", selected: selected, range: range, in: textView)
            case .italic: wrapSelection(prefix: "*", suffix: "*", placeholder: "italic text", selected: selected, range: range, in: textView)
            case .strikethrough: wrapSelection(prefix: "~~", suffix: "~~", placeholder: "strikethrough", selected: selected, range: range, in: textView)
            case .inlineCode: wrapSelection(prefix: "`", suffix: "`", placeholder: "code", selected: selected, range: range, in: textView)
            case .bulletList: insertLinePrefix("- ", in: textView)
            case .numberedList: insertLinePrefix("1. ", in: textView)
            case .checklist: insertLinePrefix("- [ ] ", in: textView)
            case .blockquote: insertLinePrefix("> ", in: textView)
            case .wikiLink(let target):
                let insertion = "[[\(target)]]"
                textView.insertText(insertion, replacementRange: range)
            case .externalLink(let text, let urlString):
                let insertion = "[\(text)](\(urlString))"
                textView.insertText(insertion, replacementRange: range)
            case .insertImage(let relativePath, let alt):
                let insertion = "\n![\(alt)](\(relativePath))\n"
                textView.insertText(insertion, replacementRange: range)
            case .insertMarkdown(let markdown):
                let prefix = range.location > 0 ? "\n" : ""
                textView.insertText("\(prefix)\(markdown)\n", replacementRange: range)
            case .removeRange(let removeRange):
                let len = (textView.string as NSString).length
                let clampedLoc = min(max(0, removeRange.location), len)
                let clampedLen = min(max(0, removeRange.length), len - clampedLoc)
                textView.insertText("", replacementRange: NSRange(location: clampedLoc, length: clampedLen))
            }
        }

        private func wrapSelection(prefix: String, suffix: String, placeholder: String, selected: String, range: NSRange, in textView: NSTextView) {
            let content = selected.isEmpty ? placeholder : selected
            textView.insertText("\(prefix)\(content)\(suffix)", replacementRange: range)
        }

        private func insertLinePrefix(_ prefix: String, in textView: NSTextView) {
            let nsText = textView.string as NSString
            let lineRange = nsText.lineRange(for: textView.selectedRange())
            textView.insertText(prefix, replacementRange: NSRange(location: lineRange.location, length: 0))
        }
    }
}

/// Computes the top-left SwiftUI coordinate inside the editor scrollView immediately below the caret.
@MainActor
private func caretAnchorPoint(in textView: NSTextView, scrollView: NSScrollView?, at utf16Offset: Int) -> CGPoint {
    guard let layoutManager = textView.layoutManager,
          let textContainer = textView.textContainer else {
        return CGPoint(x: 32, y: 48)
    }

    let length = (textView.string as NSString).length
    let glyphRect: NSRect
    if length == 0 {
        glyphRect = NSRect(x: 0, y: 0, width: 2, height: 18)
    } else {
        let clampedChar = min(max(0, utf16Offset - 1), length - 1)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: clampedChar)
        glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
    }

    let origin = textView.textContainerOrigin
    let pointInTextView = NSPoint(x: glyphRect.maxX + origin.x, y: glyphRect.maxY + origin.y)

    if let scrollView {
        let visibleOrigin = scrollView.contentView.bounds.origin
        return CGPoint(
            x: max(12, pointInTextView.x - visibleOrigin.x),
            y: max(12, pointInTextView.y - visibleOrigin.y)
        )
    }
    return CGPoint(x: max(12, pointInTextView.x), y: max(12, pointInTextView.y))
}

// MARK: - Custom NSTextView Supporting Image Paste, Drag-and-Drop, & Slash Command Navigation

final class BiseoImageDropTextView: NSTextView {
    var onPasteOrDropImage: ((NSImage) -> Void)?
    var onDropImageURL: ((URL) -> Void)?
    var onSlashMenuKeyDown: ((NSEvent) -> Bool)?
    var onLayoutDidChange: (() -> Void)?

    /// Dedicated per-editor undo manager so undo actions never dangle in the shared window
    /// `NSUndoManager` after SwiftUI dismantles/recreates the `NSTextView` (e.g. note switch or mode toggle).
    let dedicatedUndoManager = UndoManager()

    override var undoManager: UndoManager? {
        dedicatedUndoManager
    }

    func clearUndoHistory() {
        dedicatedUndoManager.removeAllActions()
    }

    private static let supportedImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"]

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onLayoutDidChange?()
    }

    override func keyDown(with event: NSEvent) {
        if onSlashMenuKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let imageURL = urls.first(where: { Self.supportedImageExtensions.contains($0.pathExtension.lowercased()) }) {
            onDropImageURL?(imageURL)
            return
        }
        if let image = NSImage(pasteboard: pb) {
            onPasteOrDropImage?(image)
            return
        }
        super.paste(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            let imageURLs = urls.filter { Self.supportedImageExtensions.contains($0.pathExtension.lowercased()) }
            if !imageURLs.isEmpty {
                for url in imageURLs {
                    onDropImageURL?(url)
                }
                return true
            }
        }
        if let image = NSImage(pasteboard: pb) {
            onPasteOrDropImage?(image)
            return true
        }
        return super.performDragOperation(sender)
    }
}

// MARK: - Read-only Attributed Text Preview for Pro Split Mode

private struct AttributedTextPreview: NSViewRepresentable {
    let attributedString: NSAttributedString

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSTextView {
        let tv = NSTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.textStorage?.setAttributedString(attributedString)
        context.coordinator.attach(to: tv)
        return tv
    }

    func updateNSView(_ tv: NSTextView, context: Context) {
        tv.textStorage?.setAttributedString(attributedString)
    }

    @MainActor
    final class Coordinator {
        private weak var textView: NSTextView?
        private nonisolated(unsafe) var observer: NSObjectProtocol?

        func attach(to textView: NSTextView) {
            self.textView = textView
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: MarkdownRichTextConverter.remoteImageDidLoadNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let urlString = notification.object as? String else { return }
                Task { @MainActor [weak self] in
                    guard let tv = self?.textView else { return }
                    MarkdownRichTextConverter.refreshRemoteImageAttachments(in: tv, loadedURL: urlString)
                }
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
