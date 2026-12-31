import AppKit
import BiseoCore
import Quartz
import SwiftUI
import UniformTypeIdentifiers

struct FilesVaultView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var selectedCategory: StoredFileCategory = .all
    @State private var selectedTagFilter: String? = nil
    @State private var selectedSubfolder: String = ""
    @State private var isDropTargeted = false
    @State private var newTagInput = ""
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""

    private var filteredFiles: [StoredFile] {
        let query = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return store.storedFiles.filter { file in
            if selectedCategory != .all && file.category != selectedCategory {
                return false
            }
            if !selectedSubfolder.isEmpty &&
                file.folderPath != selectedSubfolder &&
                !file.folderPath.hasPrefix(selectedSubfolder + "/") {
                return false
            }
            if let selectedTagFilter, !file.tags.contains(selectedTagFilter) {
                return false
            }
            if !query.isEmpty {
                let tagQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
                let matchesName = file.fileName.lowercased().contains(query)
                let matchesFolder = file.folderPath.lowercased().contains(query)
                let matchesTag = file.tags.contains { $0.contains(tagQuery) }
                if !(matchesName || matchesFolder || matchesTag) {
                    return false
                }
            }
            return true
        }
    }

    private var selectedFile: StoredFile? {
        guard let path = appState.selectedStoredFilePath else { return nil }
        return store.storedFiles.first { $0.relativePath == path }
    }

    var body: some View {
        @Bindable var state = appState

        HSplitView {
            VStack(spacing: 0) {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("File Storage")
                            .font(.title2.bold())
                        Text("Store documents, PDFs, media, and archives inside your vault with #tags")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        showNewFolderSheet = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }

                    Button {
                        appState.triggerFileVaultImport(using: store, subfolder: selectedSubfolder)
                    } label: {
                        Label("Import Files", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)

                Divider()

                // Category, Folder & Tag Filters
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Picker("Category", selection: $selectedCategory) {
                            ForEach(StoredFileCategory.allCases, id: \.self) { category in
                                Text(category.rawValue).tag(category)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 440)

                        if !store.fileFolders.isEmpty {
                            Picker("Folder", selection: $selectedSubfolder) {
                                Text("All Folders").tag("")
                                ForEach(store.fileFolders, id: \.self) { folder in
                                    Text(folder).tag(folder)
                                }
                            }
                            .frame(width: 160)
                        }

                        Spacer()
                    }

                    if !store.allFileTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                fileTagChip(label: "All Tags", tag: nil)
                                ForEach(store.allFileTags, id: \.self) { tag in
                                    fileTagChip(label: "#\(tag)", tag: tag)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(.bar)

                Divider()

                // File List with Drag-and-Drop Support
                ZStack {
                    if filteredFiles.isEmpty {
                        ContentUnavailableView {
                            Label("Drop Files Here", systemImage: "tray.and.arrow.down")
                        } description: {
                            Text("Drag and drop any files or folders here, or click Import Files to store them in your vault.")
                        } actions: {
                            Button("Import Files...") {
                                appState.triggerFileVaultImport(using: store, subfolder: selectedSubfolder)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(selection: $state.selectedStoredFilePath) {
                            ForEach(filteredFiles) { file in
                                StoredFileRowView(file: file, theme: appState.activeTheme)
                                    .tag(file.relativePath)
                                    .contextMenu {
                                        Button("Open with Default App") {
                                            NSWorkspace.shared.open(store.resolvedURL(for: file.relativePath))
                                        }
                                        Button("Reveal in Finder") {
                                            NSWorkspace.shared.activateFileViewerSelecting([store.resolvedURL(for: file.relativePath)])
                                        }
                                        Divider()
                                        Button("Delete File", role: .destructive) {
                                            if appState.selectedStoredFilePath == file.relativePath {
                                                appState.selectedStoredFilePath = nil
                                            }
                                            store.deleteStoredFile(at: file.relativePath)
                                        }
                                    }
                            }
                        }
                        .listStyle(.inset)
                    }

                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                Label("Drop to Store in Biseo Files", systemImage: "arrow.down.doc.fill")
                                    .font(.headline)
                                    .foregroundStyle(Color.accentColor)
                            }
                            .padding(12)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleFileDrop(providers)
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity)

            // File Preview & Tag Inspector
            if let file = selectedFile {
                fileDetailInspector(for: file)
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 460)
            } else {
                ContentUnavailableView {
                    Label("Select a File", systemImage: "doc.viewfinder")
                } description: {
                    Text("Preview files and manage tags here.")
                }
                .frame(minWidth: 260, idealWidth: 300)
            }
        }
        .sheet(isPresented: $showNewFolderSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Storage Folder")
                    .font(.headline)
                TextField("Folder name", text: $newFolderName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { createStorageFolder() }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        newFolderName = ""
                        showNewFolderSheet = false
                    }
                    Button("Create") { createStorageFolder() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(newFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 320)
        }
    }

    private func fileDetailInspector(for file: StoredFile) -> some View {
        let fileURL = store.resolvedURL(for: file.relativePath)
        return VStack(alignment: .leading, spacing: 0) {
            // QuickLook Preview
            QuickLookPreviewRepresentable(url: fileURL)
                .frame(minHeight: 220, maxHeight: 340)
                .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(file.fileName)
                        .font(.headline)
                        .textSelection(.enabled)

                    HStack(spacing: 12) {
                        Button {
                            NSWorkspace.shared.open(fileURL)
                        } label: {
                            Label("Open", systemImage: "arrow.up.forward.app")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                        } label: {
                            Label("Finder", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button(role: .destructive) {
                            appState.selectedStoredFilePath = nil
                            store.deleteStoredFile(at: file.relativePath)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Divider()

                    // Tags editor
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Tags")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        if file.tags.isEmpty {
                            Text("No tags assigned yet.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            FlowWrapHStack(tags: file.tags) { tag in
                                HStack(spacing: 4) {
                                    Text("#\(tag)")
                                        .font(.caption)
                                    Button {
                                        store.removeTag(tag, fromStoredFile: file.relativePath)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(appState.activeTheme.tagBackground.color, in: Capsule())
                                .foregroundStyle(appState.activeTheme.tagText.color)
                            }
                        }

                        HStack {
                            TextField("Add tag...", text: $newTagInput)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addTag(to: file) }
                            Button("Add") { addTag(to: file) }
                                .disabled(newTagInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }

                    Divider()

                    // Metadata
                    VStack(alignment: .leading, spacing: 6) {
                        Text("File Details")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LabeledContent("Category", value: file.category.rawValue)
                        LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
                        LabeledContent("Location", value: file.folderPath.isEmpty ? "files/" : "files/\(file.folderPath)")
                        LabeledContent("Modified", value: file.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    .font(.caption)
                }
                .padding(16)
            }
        }
    }

    private func fileTagChip(label: String, tag: String?) -> some View {
        let isSelected = selectedTagFilter == tag
        return Button {
            selectedTagFilter = tag
        } label: {
            Text(label)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    isSelected ? appState.activeTheme.accent.color : appState.activeTheme.tagBackground.color,
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? appState.activeTheme.accentContrast.color : appState.activeTheme.tagText.color)
        }
        .buttonStyle(.plain)
    }

    private func addTag(to file: StoredFile) {
        let norm = TagNormalizer.normalize(newTagInput)
        guard !norm.isEmpty else { return }
        store.addTag(norm, toStoredFile: file.relativePath)
        newTagInput = ""
    }

    private func createStorageFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.createStoredFileFolder(named: name, inSubfolder: selectedSubfolder)
        newFolderName = ""
        showNewFolderSheet = false
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                let subfolder = selectedSubfolder
                let activeTag = selectedTagFilter
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = item as? URL
                    }
                    guard let fileURL = url else { return }
                    Task { @MainActor in
                        let initialTags = activeTag.map { [$0] } ?? []
                        store.importStoredFiles(from: [fileURL], intoSubfolder: subfolder, tags: initialTags)
                    }
                }
            }
        }
        return handled
    }
}

private struct StoredFileRowView: View {
    let file: StoredFile
    let theme: BiseoTheme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName(for: file.category))
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(file.fileName)
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !file.folderPath.isEmpty {
                        Label(file.folderPath, systemImage: "folder")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(file.tags.prefix(4), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(theme.tagBackground.color, in: Capsule())
                            .foregroundStyle(theme.tagText.color)
                    }
                }
            }

            Spacer()

            Text(file.modifiedAt, style: .date)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private func iconName(for category: StoredFileCategory) -> String {
        switch category {
        case .documents: return "doc.richtext"
        case .images: return "photo"
        case .media: return "play.rectangle"
        case .archives: return "archivebox"
        case .all, .other: return "doc"
        }
    }
}

/// Simple wrapping tag display using horizontal scroll/grid for macOS 14 compatibility.
private struct FlowWrapHStack<Content: View>: View {
    let tags: [String]
    let content: (String) -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                content(tag)
            }
        }
    }
}

/// Native macOS QuickLook preview inside SwiftUI.
private struct QuickLookPreviewRepresentable: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ nsView: QLPreviewView, context: Context) {
        nsView.previewItem = url as NSURL
    }
}
