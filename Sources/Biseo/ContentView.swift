import AppKit
import BiseoCore
import SwiftUI

struct ContentView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""

    var body: some View {
        @Bindable var state = appState

        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            mainWorkspace
        }
        .overlay {
            if appState.showCommandPalette {
                CommandPaletteOverlay()
                    .transition(.opacity)
            }
        }
        .searchable(text: $state.searchQuery, placement: .toolbar, prompt: "Search notes, tasks, files, or #tags")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    if let created = store.createNote(inFolder: appState.activeNoteFolder) {
                        appState.openNote(at: created.relativePath)
                    }
                } label: {
                    Label("New Note", systemImage: "square.and.pencil")
                }
                .help("Create a new Markdown note (⌘N)")

                Button {
                    appState.triggerMarkdownImport(using: store)
                } label: {
                    Label("Import Markdown", systemImage: "square.and.arrow.down")
                }
                .help("Import Markdown files or folders (⇧⌘I)")
            }
        }
        .alert(
            "Import Complete",
            isPresented: Binding(
                get: { appState.importAlertMessage != nil },
                set: { if !$0 { appState.importAlertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { appState.importAlertMessage = nil }
        } message: {
            Text(appState.importAlertMessage ?? "")
        }
        .alert(
            "Vault Error",
            isPresented: Binding(
                get: { store.lastErrorMessage != nil },
                set: { if !$0 { store.lastErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { store.lastErrorMessage = nil }
        } message: {
            Text(store.lastErrorMessage ?? "")
        }
        .sheet(isPresented: $showNewFolderSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Note Folder")
                    .font(.headline)
                TextField("Folder name", text: $newFolderName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { createFolder() }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        newFolderName = ""
                        showNewFolderSheet = false
                    }
                    Button("Create") { createFolder() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(newFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 320)
        }
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.createNoteFolder(named: name, parentFolder: appState.activeNoteFolder)
        newFolderName = ""
        showNewFolderSheet = false
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        @Bindable var state = appState

        return List(selection: $state.sidebarSelection) {
            Section("Workspace") {
                Label {
                    HStack {
                        Text("All Notes")
                        Spacer()
                        Text("\(store.notes.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "doc.text")
                }
                .tag(SidebarSelection.allNotes)

                Label {
                    HStack {
                        Text("Tasks")
                        Spacer()
                        if store.openTasksCount > 0 {
                            Text("\(store.openTasksCount)")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                        }
                    }
                } icon: {
                    Image(systemName: "checklist")
                }
                .tag(SidebarSelection.tasks)

                Label {
                    HStack {
                        Text("Files")
                        Spacer()
                        Text("\(store.storedFiles.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "folder.fill")
                }
                .tag(SidebarSelection.files)
            }

            Section {
                if store.noteFolders.isEmpty {
                    Text("No subfolders yet")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(store.noteFolders, id: \.self) { folder in
                        Label(folder, systemImage: "folder")
                            .tag(SidebarSelection.noteFolder(folder))
                    }
                }
            } header: {
                HStack {
                    Text("Folders")
                    Spacer()
                    Button {
                        showNewFolderSheet = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help("New Note Folder")
                }
            }

            if !store.allTagsWithCounts.isEmpty {
                Section("Tags") {
                    ForEach(store.allTagsWithCounts, id: \.tag) { item in
                        Label {
                            HStack {
                                Text("#\(item.tag)")
                                Spacer()
                                Text("\(item.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "tag")
                                .foregroundStyle(appState.activeTheme.tagText.color)
                        }
                        .tag(SidebarSelection.tag(item.tag))
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: - Main Workspace

    @ViewBuilder
    private var mainWorkspace: some View {
        switch appState.sidebarSelection {
        case .tasks:
            TasksView()
        case .files:
            FilesVaultView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .allNotes, .noteFolder, .tag:
            HSplitView {
                notesListPane
                    .frame(minWidth: 230, idealWidth: 270, maxWidth: 360)

                if let selectedPath = appState.selectedNotePath,
                   let note = store.note(at: selectedPath) {
                    NoteEditorWorkspace(note: note)
                        .id(note.relativePath)
                        .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("No Note Selected", systemImage: "doc.text")
                    } description: {
                        Text("Select a note from the list or create a new Markdown note.")
                    } actions: {
                        Button("New Note") {
                            if let created = store.createNote(inFolder: appState.activeNoteFolder) {
                                appState.openNote(at: created.relativePath)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    // MARK: - Notes List Column

    private var filteredNotes: [NoteDocument] {
        let base: [NoteDocument]
        switch appState.sidebarSelection {
        case .allNotes:
            base = store.notes
        case .noteFolder(let folder):
            base = store.notes.filter {
                $0.folderPath == folder || $0.folderPath.hasPrefix(folder + "/")
            }
        case .tag(let tag):
            base = store.notes.filter { $0.allTags.contains(tag) }
        default:
            base = store.notes
        }

        let query = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return base }

        let strippedTagQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
        return base.filter { note in
            note.title.lowercased().contains(query) ||
            note.body.lowercased().contains(query) ||
            note.allTags.contains { $0.contains(strippedTagQuery) }
        }
    }

    private var notesListPane: some View {
        @Bindable var state = appState

        return VStack(spacing: 0) {
            HStack {
                Text(notesListHeaderTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text("\(filteredNotes.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if filteredNotes.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "note.text")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("No matching notes")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Create Note") {
                        if let created = store.createNote(inFolder: appState.activeNoteFolder) {
                            appState.openNote(at: created.relativePath)
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(selection: $state.selectedNotePath) {
                    ForEach(filteredNotes) { note in
                        NoteRowView(note: note, theme: appState.activeTheme)
                            .tag(note.relativePath)
                            .contextMenu {
                                Button("Reveal in Finder") {
                                    let url = store.resolvedURL(for: note.relativePath)
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                                Button("Open in Default Markdown App") {
                                    let url = store.resolvedURL(for: note.relativePath)
                                    NSWorkspace.shared.open(url)
                                }
                                Divider()
                                Button("Delete Note", role: .destructive) {
                                    if appState.selectedNotePath == note.relativePath {
                                        appState.selectedNotePath = nil
                                    }
                                    store.deleteNote(at: note.relativePath)
                                }
                            }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var notesListHeaderTitle: String {
        switch appState.sidebarSelection {
        case .allNotes: return "All Notes"
        case .noteFolder(let folder): return folder
        case .tag(let tag): return "#\(tag)"
        default: return "Notes"
        }
    }
}

private struct NoteRowView: View {
    let note: NoteDocument
    let theme: BiseoTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(note.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(note.modifiedAt, style: .date)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if !note.folderPath.isEmpty {
                Label(note.folderPath, systemImage: "folder")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if !note.previewSnippet.isEmpty {
                Text(note.previewSnippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if !note.allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(note.allTags.prefix(4), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(theme.tagBackground.color, in: Capsule())
                                .foregroundStyle(theme.tagText.color)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
