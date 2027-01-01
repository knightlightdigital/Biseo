import AppKit
import BiseoCore
import SwiftUI

/// Separate app-wide Command Palette feature triggered by `⇧⌘P` (Command+Shift+P).
/// Operates exclusively on `CommandPaletteRegistry` — independent from inline Slash Commands (`/`).
struct CommandPaletteOverlay: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState
    @Environment(\.openSettings) private var openSettings

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var pendingInputCommand: PaletteCommandDefinition?
    @State private var commandInput: String = ""
    @State private var isExecuting: Bool = false
    @State private var errorMessage: String?

    @FocusState private var isSearchFocused: Bool
    @FocusState private var isInputFocused: Bool

    private var hasActiveNote: Bool {
        if let path = appState.selectedNotePath {
            return store.note(at: path) != nil
        }
        return false
    }

    private var filteredCommands: [PaletteCommandDefinition] {
        appState.pluginManager.paletteCommands.search(query: query, hasActiveNote: hasActiveNote)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    dismiss()
                }

            VStack(spacing: 0) {
                if let pending = pendingInputCommand {
                    inputPromptView(for: pending)
                } else {
                    commandSearchView
                }
            }
            .frame(width: 560)
            .background(appState.activeTheme.background.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(appState.activeTheme.border.color, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.26), radius: 24, y: 12)
            .padding(.top, 72)
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onKeyPress(.escape) {
            if pendingInputCommand != nil && !isExecuting {
                pendingInputCommand = nil
                commandInput = ""
                errorMessage = nil
                isSearchFocused = true
                return .handled
            }
            dismiss()
            return .handled
        }
    }

    // MARK: - Search Mode

    private var commandSearchView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(appState.activeTheme.accent.color)

                TextField("Type a command...", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isSearchFocused)
                    .onChange(of: query) { _, _ in
                        selectedIndex = 0
                        errorMessage = nil
                    }
                    .onSubmit {
                        activateSelectedCommand()
                    }

                if isExecuting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("⇧⌘P")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.08))
                Divider()
            }

            if filteredCommands.isEmpty {
                VStack(spacing: 6) {
                    Text("No matching commands")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(
                        appState.isAIPluginActive
                            ? "Try searching for \"New Note\", \"AI\", \"Mode\", or \"Settings\"."
                            : "Try searching for \"New Note\", \"Mode\", \"Tasks\", or \"Settings\"."
                    )
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filteredCommands.enumerated()), id: \.element.id) { index, command in
                                commandRow(command, isSelected: index == selectedIndex)
                                    .id(command.id)
                                    .onTapGesture {
                                        selectedIndex = index
                                        activateSelectedCommand()
                                    }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 340)
                    .onChange(of: selectedIndex) { _, newIdx in
                        if filteredCommands.indices.contains(newIdx) {
                            proxy.scrollTo(filteredCommands[newIdx].id, anchor: .center)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 14) {
                Label("Navigate", systemImage: "arrow.up.arrow.down")
                Label("Run", systemImage: "return")
                Label("Close", systemImage: "escape")
                Spacer()
                Text("\(filteredCommands.count) commands")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .onKeyPress(.downArrow) {
            guard !filteredCommands.isEmpty else { return .ignored }
            selectedIndex = (selectedIndex + 1) % filteredCommands.count
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !filteredCommands.isEmpty else { return .ignored }
            selectedIndex = (selectedIndex - 1 + filteredCommands.count) % filteredCommands.count
            return .handled
        }
    }

    private func commandRow(_ command: PaletteCommandDefinition, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: command.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(isSelected ? appState.activeTheme.accent.color : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(command.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(appState.activeTheme.text.color)
                Text(command.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(command.category)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(appState.activeTheme.backgroundSecondary.color, in: Capsule())

            if let shortcut = command.shortcutHint {
                Text(shortcut)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .frame(minWidth: 32, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? appState.activeTheme.accent.color.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    // MARK: - Input Mode (for palette commands requiring a prompt)

    private func inputPromptView(for command: PaletteCommandDefinition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    pendingInputCommand = nil
                    commandInput = ""
                    errorMessage = nil
                    isSearchFocused = true
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .disabled(isExecuting)

                Image(systemName: command.systemImage)
                    .foregroundStyle(appState.activeTheme.accent.color)

                Text(command.title)
                    .font(.headline)

                Spacer()

                if isExecuting {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            TextField(command.inputPrompt ?? "Enter input...", text: $commandInput)
                .textFieldStyle(.roundedBorder)
                .focused($isInputFocused)
                .disabled(isExecuting)
                .onSubmit {
                    execute(command, input: commandInput)
                }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            HStack {
                Text("Press Return to run · Esc to go back")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Run") {
                    execute(command, input: commandInput)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isExecuting)
            }
        }
        .padding(16)
        .onAppear {
            isInputFocused = true
        }
    }

    // MARK: - Execution

    private func activateSelectedCommand() {
        guard !isExecuting, filteredCommands.indices.contains(selectedIndex) else { return }
        let command = filteredCommands[selectedIndex]
        if command.inputPrompt != nil {
            pendingInputCommand = command
            commandInput = ""
            errorMessage = nil
            isInputFocused = true
        } else {
            execute(command, input: "")
        }
    }

    private func execute(_ command: PaletteCommandDefinition, input: String) {
        isExecuting = true
        errorMessage = nil

        let activeNote = appState.selectedNotePath.flatMap { store.note(at: $0) }
        let attachmentManager = store.attachmentManager
        let aiClient = AIAgentClient(keyStorage: appState.apiKeyStorage)

        let context = PaletteCommandContext(
            hasActiveNote: activeNote != nil,
            noteTitle: activeNote?.title,
            noteBody: activeNote?.body,
            noteRelativePath: activeNote?.relativePath,
            input: input,
            aiConfiguration: appState.aiConfiguration,
            aiClient: aiClient,
            saveAttachment: { [store] data, ext, name in
                let path = try attachmentManager.saveImageData(data, fileExtension: ext, preferredName: name)
                Task { @MainActor in
                    store.refreshStoredFiles()
                }
                return path
            },
            performAppAction: { action in
                self.perform(action)
            }
        )

        Task {
            do {
                let status = try await command.handler(context)
                await MainActor.run {
                    isExecuting = false
                    if let status, !status.isEmpty {
                        appState.commandStatusMessage = status
                    }
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isExecuting = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func perform(_ action: PaletteAppAction) {
        switch action {
        case .newNote:
            if let created = store.createNote(inFolder: appState.activeNoteFolder) {
                appState.openNote(at: created.relativePath)
            }
        case .openAllNotes:
            appState.sidebarSelection = .allNotes
        case .openTasks:
            appState.sidebarSelection = .tasks
        case .openFiles:
            appState.sidebarSelection = .files
        case .setEditorMode(let mode):
            appState.editorMode = mode
            store.setPreferredEditorMode(mode)
        case .toggleInspector:
            appState.showInspector.toggle()
        case .toggleProSplitPreview:
            appState.showProSplitPreview.toggle()
        case .openAskAISheet:
            if appState.isAIPluginActive && appState.selectedNotePath != nil {
                appState.showAskAISheet = true
            }
        case .openUnsplashPicker:
            if appState.isPluginEnabled(UnsplashBiseoPlugin.pluginID) && appState.selectedNotePath != nil {
                appState.showUnsplashPickerSheet = true
            }
        case .openSettings:
            openSettings()
        case .importMarkdown:
            appState.triggerMarkdownImport(using: store)
        case .importFiles:
            appState.triggerFileVaultImport(using: store)
        case .refreshVault:
            store.refreshAll()
        case .syncReminders:
            appState.syncReminders(using: store)
        case .captureSelectedEmails:
            appState.captureSelectedEmails(using: store)
        case .syncWatchedMailbox:
            appState.syncWatchedMailbox(using: store)
        case .insertMarkdownInActiveNote(let markdown):
            appState.activeEditorInsertMarkdown?(markdown)
        case .insertImageInActiveNote(let relativePath, let alt):
            appState.activeEditorInsertImage?(relativePath, alt)
        }
    }

    private func dismiss() {
        appState.showCommandPalette = false
    }
}
