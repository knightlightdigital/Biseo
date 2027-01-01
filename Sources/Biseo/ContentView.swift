import AppKit
import BiseoCore
import SwiftUI

struct ContentView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var newFolderParentPath = ""
    @State private var activeDropTarget: SidebarDropTarget?
    @State private var activeNoteReorderTarget: String?
    @State private var pendingFolderDeletion: String?
    @State private var pendingTagDeletion: String?
    @State private var pendingNoteDeletion: NoteDocument?

    private enum SidebarDropTarget: Hashable {
        case root
        case folder(String)
        case tag(String)
        case trash
    }

    var body: some View {
        if store.isLocked {
            VaultLockView()
        } else {
            unlockedContentView
        }
    }

    private var unlockedContentView: some View {
        @Bindable var state = appState

        return NavigationSplitView {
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
                    newFolderParentPath = ""
                    newFolderName = ""
                    showNewFolderSheet = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .help("Create a new top-level folder")

                Button {
                    appState.triggerMarkdownImport(using: store)
                } label: {
                    Label("Import Markdown", systemImage: "square.and.arrow.down")
                }
                .help("Import Markdown files or folders (⇧⌘I)")

                if appState.cloudSyncConfiguration.isEnabled && appState.cloudSyncConfiguration.isConfigured {
                    Button {
                        appState.syncCloudVault(using: store)
                    } label: {
                        if appState.isCloudSyncing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label(
                                "Sync Now",
                                systemImage: appState.cloudSyncStatusIsError
                                    ? "exclamationmark.icloud"
                                    : "arrow.triangle.2.circlepath.icloud"
                            )
                        }
                    }
                    .disabled(appState.isCloudSyncing)
                    .help(appState.cloudSyncStatusMessage ?? "Sync vault with \(appState.cloudSyncConfiguration.provider.displayName) (⇧⌘S)")
                }

                if store.isEncrypted && !store.isLocked {
                    Button {
                        appState.selectedNotePath = nil
                        appState.selectedStoredFilePath = nil
                        store.lockVault()
                    } label: {
                        Label("Lock Vault", systemImage: "lock.fill")
                    }
                    .help("Lock encrypted vault (⇧⌘L)")
                }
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
        .alert(
            "Delete Folder",
            isPresented: Binding(
                get: { pendingFolderDeletion != nil },
                set: { if !$0 { pendingFolderDeletion = nil } }
            ),
            presenting: pendingFolderDeletion
        ) { folder in
            Button("Cancel", role: .cancel) {
                pendingFolderDeletion = nil
            }
            Button("Delete Folder", role: .destructive) {
                deleteFolder(folder)
                pendingFolderDeletion = nil
            }
        } message: { folder in
            let parent = (folder as NSString).deletingLastPathComponent
            let destinationLabel = parent.isEmpty ? "All Notes" : "'\(parent)'"
            Text("Delete folder '\(folder)'? Any notes inside will be kept and moved to \(destinationLabel).")
        }
        .alert(
            "Delete Tag",
            isPresented: Binding(
                get: { pendingTagDeletion != nil },
                set: { if !$0 { pendingTagDeletion = nil } }
            ),
            presenting: pendingTagDeletion
        ) { tag in
            Button("Cancel", role: .cancel) {
                pendingTagDeletion = nil
            }
            Button("Delete Tag", role: .destructive) {
                deleteTag(tag)
                pendingTagDeletion = nil
            }
        } message: { tag in
            Text("Remove #\(tag) from all notes and files? Your notes and files will not be deleted.")
        }
        .alert(
            "Move Note to Trash",
            isPresented: Binding(
                get: { pendingNoteDeletion != nil },
                set: { if !$0 { pendingNoteDeletion = nil } }
            ),
            presenting: pendingNoteDeletion
        ) { note in
            Button("Cancel", role: .cancel) {
                pendingNoteDeletion = nil
            }
            Button("Move to Trash", role: .destructive) {
                if appState.selectedNotePath == note.relativePath {
                    appState.selectedNotePath = nil
                }
                store.deleteNote(at: note.relativePath)
                pendingNoteDeletion = nil
            }
        } message: { note in
            let days = store.trashRetentionDays
            if days <= 0 {
                Text("Move '\(note.title)' to Trash? You can restore it later from the Trash folder.")
            } else {
                let unit = days == 1 ? "day" : "days"
                Text("Move '\(note.title)' to Trash? It will be permanently deleted after \(days) \(unit).")
            }
        }
        .sheet(isPresented: $showNewFolderSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text(newFolderParentPath.isEmpty ? "New Note Folder" : "New Subfolder")
                    .font(.headline)
                Text(newFolderParentPath.isEmpty
                     ? "Creates a new top-level folder."
                     : "Creates a subfolder inside '\(newFolderParentPath)'.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Folder name", text: $newFolderName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { createFolder() }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        newFolderName = ""
                        newFolderParentPath = ""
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
        store.createNoteFolder(named: name, parentFolder: newFolderParentPath)
        newFolderName = ""
        newFolderParentPath = ""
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.vertical, 2)
                .padding(.horizontal, 4)
                .background(dropTargetBackground(isTargeted: activeDropTarget == .root))
                .overlay(dropTargetOverlay(isTargeted: activeDropTarget == .root))
                .tag(SidebarSelection.allNotes)
                .dropDestination(for: String.self) { items, _ in
                    handleNoteDrop(items, intoFolder: "")
                } isTargeted: { isTargeted in
                    updateDropTarget(.root, isTargeted: isTargeted)
                }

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

                Label {
                    HStack {
                        Text("Trash")
                        Spacer()
                        if !store.trashedItems.isEmpty {
                            Text("\(store.trashedItems.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: store.trashedItems.isEmpty ? "trash" : "trash.fill")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.vertical, 2)
                .padding(.horizontal, 4)
                .background(dropTargetBackground(isTargeted: activeDropTarget == .trash))
                .overlay(dropTargetOverlay(isTargeted: activeDropTarget == .trash))
                .tag(SidebarSelection.trash)
                .dropDestination(for: String.self) { items, _ in
                    handleNoteDropToTrash(items)
                } isTargeted: { isTargeted in
                    updateDropTarget(.trash, isTargeted: isTargeted)
                }
            }

            Section("Folders") {
                if store.noteFolders.isEmpty {
                    Text("No folders yet")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(store.noteFolders, id: \.self) { folder in
                        let target = SidebarDropTarget.folder(folder)
                        let isTargeted = activeDropTarget == target
                        Label(folder, systemImage: isTargeted ? "folder.fill" : "folder")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .padding(.vertical, 2)
                            .padding(.horizontal, 4)
                            .background(dropTargetBackground(isTargeted: isTargeted))
                            .overlay(dropTargetOverlay(isTargeted: isTargeted))
                            .tag(SidebarSelection.noteFolder(folder))
                            .dropDestination(for: String.self) { items, _ in
                                handleNoteDrop(items, intoFolder: folder)
                            } isTargeted: { targeted in
                                updateDropTarget(target, isTargeted: targeted)
                            }
                            .contextMenu {
                                Button("New Folder Here...") {
                                    newFolderParentPath = folder
                                    newFolderName = ""
                                    showNewFolderSheet = true
                                }
                                Divider()
                                Button("Delete Folder", role: .destructive) {
                                    pendingFolderDeletion = folder
                                }
                            }
                    }
                }
            }

            if !store.allTagsWithCounts.isEmpty {
                Section("Tags") {
                    ForEach(store.allTagsWithCounts, id: \.tag) { item in
                        let target = SidebarDropTarget.tag(item.tag)
                        let isTargeted = activeDropTarget == target
                        Label {
                            HStack {
                                Text("#\(item.tag)")
                                Spacer()
                                Text("\(item.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: isTargeted ? "tag.fill" : "tag")
                                .foregroundStyle(appState.activeTheme.tagText.color)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background(dropTargetBackground(isTargeted: isTargeted))
                        .overlay(dropTargetOverlay(isTargeted: isTargeted))
                        .tag(SidebarSelection.tag(item.tag))
                        .dropDestination(for: String.self) { items, _ in
                            handleNoteDrop(items, ontoTag: item.tag)
                        } isTargeted: { targeted in
                            updateDropTarget(target, isTargeted: targeted)
                        }
                        .contextMenu {
                            Button("Delete Tag", role: .destructive) {
                                pendingTagDeletion = item.tag
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Button {
                        newFolderParentPath = ""
                        newFolderName = ""
                        showNewFolderSheet = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .help("Create a new top-level folder")
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(.bar)
        }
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
        case .trash:
            TrashView()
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

    private var currentNoteSortScope: String? {
        switch appState.sidebarSelection {
        case .allNotes:
            return ""
        case .noteFolder(let folder):
            return folder
        default:
            return nil
        }
    }

    private var canReorderNotes: Bool {
        currentNoteSortScope != nil && appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredNotes: [NoteDocument] {
        let base: [NoteDocument]
        switch appState.sidebarSelection {
        case .allNotes:
            base = store.sortedNotes(store.notes, inScope: "")
        case .noteFolder(let folder):
            let folderNotes = store.notes.filter {
                $0.folderPath == folder || $0.folderPath.hasPrefix(folder + "/")
            }
            base = store.sortedNotes(folderNotes, inScope: folder)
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
            HStack(spacing: 6) {
                Text(notesListHeaderTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if let scope = currentNoteSortScope {
                    let hasCustomOrder = store.hasCustomNoteOrder(inScope: scope)
                    Menu {
                        Text(hasCustomOrder ? "Sort: Custom (Drag & Drop)" : "Sort: Date Modified")
                        Divider()
                        Button("Reset to Date Modified") {
                            store.resetNoteOrder(inScope: scope)
                        }
                        .disabled(!hasCustomOrder)
                    } label: {
                        Image(systemName: hasCustomOrder ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down")
                            .font(.caption)
                            .foregroundStyle(hasCustomOrder ? appState.activeTheme.accent.color : .secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(hasCustomOrder ? "Custom drag-and-drop order active (click to reset)" : "Drag notes to reorder manually")
                }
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
                        let isReorderTargeted = activeNoteReorderTarget == note.relativePath
                        let isPinned = store.isNotePinned(note.relativePath)
                        NoteRowView(note: note, theme: appState.activeTheme, isPinned: isPinned)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .padding(.horizontal, 4)
                            .background(dropTargetBackground(isTargeted: isReorderTargeted))
                            .overlay(dropTargetOverlay(isTargeted: isReorderTargeted))
                            .tag(note.relativePath)
                            .draggable(note.relativePath) {
                                Label(note.title, systemImage: "doc.text")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .dropDestination(for: String.self) { items, _ in
                                handleNoteReorderDrop(items, onto: note.relativePath)
                            } isTargeted: { targeted in
                                guard canReorderNotes else {
                                    activeNoteReorderTarget = nil
                                    return
                                }
                                if targeted {
                                    activeNoteReorderTarget = note.relativePath
                                } else if activeNoteReorderTarget == note.relativePath {
                                    activeNoteReorderTarget = nil
                                }
                            }
                            .contextMenu {
                                Button {
                                    store.toggleNotePinned(at: note.relativePath)
                                } label: {
                                    Label(isPinned ? "Unpin Note" : "Pin Note", systemImage: isPinned ? "pin.slash" : "pin")
                                }
                                Divider()
                                Button("Reveal in Finder") {
                                    let url = store.resolvedURL(for: note.relativePath)
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                                Button("Open in Default Markdown App") {
                                    let url = store.readableFileURL(for: note.relativePath)
                                    NSWorkspace.shared.open(url)
                                }
                                if !store.noteFolders.isEmpty || !note.folderPath.isEmpty {
                                    Menu("Move to Folder") {
                                        if !note.folderPath.isEmpty {
                                            Button {
                                                _ = moveNote(at: note.relativePath, toFolder: "")
                                            } label: {
                                                Label("All Notes (Root)", systemImage: "tray")
                                            }
                                            if !store.noteFolders.isEmpty {
                                                Divider()
                                            }
                                        }
                                        ForEach(store.noteFolders, id: \.self) { folder in
                                            Button {
                                                _ = moveNote(at: note.relativePath, toFolder: folder)
                                            } label: {
                                                Label(folder, systemImage: "folder")
                                            }
                                            .disabled(note.folderPath == folder)
                                        }
                                    }
                                }
                                if !store.allTagsWithCounts.isEmpty {
                                    Menu("Add Tag") {
                                        ForEach(store.allTagsWithCounts, id: \.tag) { item in
                                            Button {
                                                store.addTag(item.tag, toNote: note.relativePath)
                                            } label: {
                                                Label("#\(item.tag)", systemImage: "tag")
                                            }
                                            .disabled(note.allTags.contains(item.tag))
                                        }
                                    }
                                }
                                Divider()
                                Button("Delete Note", role: .destructive) {
                                    pendingNoteDeletion = note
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

    // MARK: - Note Drag & Drop

    private func updateDropTarget(_ target: SidebarDropTarget, isTargeted: Bool) {
        if isTargeted {
            activeDropTarget = target
        } else if activeDropTarget == target {
            activeDropTarget = nil
        }
    }

    @ViewBuilder
    private func dropTargetBackground(isTargeted: Bool) -> some View {
        if isTargeted {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(0.18))
        }
    }

    @ViewBuilder
    private func dropTargetOverlay(isTargeted: Bool) -> some View {
        if isTargeted {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.accentColor, lineWidth: 1.5)
        }
    }

    private func handleNoteDrop(_ items: [String], intoFolder targetFolder: String) -> Bool {
        activeDropTarget = nil
        activeNoteReorderTarget = nil
        var movedAny = false
        for sourcePath in items {
            if moveNote(at: sourcePath, toFolder: targetFolder) {
                movedAny = true
            }
        }
        return movedAny
    }

    private func handleNoteReorderDrop(_ items: [String], onto targetPath: String) -> Bool {
        activeNoteReorderTarget = nil
        guard canReorderNotes, let scope = currentNoteSortScope else { return false }
        let visiblePaths = filteredNotes.map(\.relativePath)
        var reordered = false
        for sourcePath in items {
            guard sourcePath != targetPath, visiblePaths.contains(sourcePath) else { continue }
            store.reorderNote(
                sourcePath: sourcePath,
                targetPath: targetPath,
                inScope: scope,
                currentOrder: visiblePaths
            )
            reordered = true
        }
        return reordered
    }

    private func handleNoteDrop(_ items: [String], ontoTag tag: String) -> Bool {
        activeDropTarget = nil
        var taggedAny = false
        for sourcePath in items {
            guard let note = store.note(at: sourcePath) else { continue }
            if !note.allTags.contains(tag) {
                store.addTag(tag, toNote: sourcePath)
            }
            taggedAny = true
        }
        return taggedAny
    }

    private func handleNoteDropToTrash(_ items: [String]) -> Bool {
        activeDropTarget = nil
        activeNoteReorderTarget = nil
        guard let firstPath = items.first, let note = store.note(at: firstPath) else {
            return false
        }
        pendingNoteDeletion = note
        return true
    }

    private func moveNote(at sourcePath: String, toFolder targetFolder: String) -> Bool {
        guard store.note(at: sourcePath) != nil else { return false }
        guard let newPath = store.moveNote(at: sourcePath, toFolder: targetFolder) else {
            return false
        }
        if appState.selectedNotePath == sourcePath {
            appState.selectedNotePath = newPath
        }
        return true
    }

    private func deleteFolder(_ folder: String) {
        let parent = (folder as NSString).deletingLastPathComponent
        let movedPaths = store.deleteNoteFolder(folder)
        if let selected = appState.selectedNotePath, let updated = movedPaths[selected] {
            appState.selectedNotePath = updated
        }
        if case .noteFolder(let current) = appState.sidebarSelection,
           current == folder || current.hasPrefix(folder + "/") {
            appState.sidebarSelection = parent.isEmpty ? .allNotes : .noteFolder(parent)
        }
    }

    private func deleteTag(_ tag: String) {
        store.deleteTag(tag)
        if appState.sidebarSelection == .tag(tag) {
            appState.sidebarSelection = .allNotes
        }
    }
}

private struct NoteRowView: View {
    let note: NoteDocument
    let theme: BiseoTheme
    var isPinned: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(theme.accent.color)
                }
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
