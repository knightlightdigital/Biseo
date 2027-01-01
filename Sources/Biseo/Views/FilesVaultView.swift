import AppKit
import BiseoCore
import ImageIO
import Quartz
import SwiftUI
import UniformTypeIdentifiers

private enum FilesViewMode: String, CaseIterable {
    case list
    case grid
}

private enum FilesSortField: String, CaseIterable, Identifiable {
    case modified = "Date Modified"
    case name = "Name"
    case size = "Size"
    case kind = "Kind"

    var id: String { rawValue }
}

struct FilesVaultView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var selectedCategory: StoredFileCategory = .all
    @State private var selectedTagFilter: String? = nil
    @State private var selectedSubfolder: String = ""
    @State private var viewMode: FilesViewMode = .list
    @State private var sortField: FilesSortField = .modified
    @State private var sortAscending: Bool = false

    @AppStorage("biseo.files.inspectorWidth") private var storedInspectorWidth: Double = 330
    @AppStorage("biseo.files.showInspector") private var showInspector: Bool = true
    @State private var dragStartInspectorWidth: CGFloat? = nil

    @State private var isDropTargeted = false
    @State private var newTagInput = ""
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var hoveredFilePath: String? = nil
    @State private var pendingFileDeletion: StoredFile? = nil

    private let minBrowserWidth: CGFloat = 320
    private let minInspectorWidth: CGFloat = 250
    private let maxInspectorWidthLimit: CGFloat = 540
    private let defaultInspectorWidth: CGFloat = 330

    private var theme: BiseoTheme {
        appState.activeTheme
    }

    private var hasActiveFilters: Bool {
        selectedCategory != .all
            || !selectedSubfolder.isEmpty
            || selectedTagFilter != nil
            || !appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredFiles: [StoredFile] {
        let query = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = store.storedFiles.filter { file in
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
                let matchesExt = file.fileExtension.lowercased().contains(query)
                let matchesTag = file.tags.contains { $0.contains(tagQuery) }
                if !(matchesName || matchesFolder || matchesExt || matchesTag) {
                    return false
                }
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            let ordered: Bool
            switch sortField {
            case .name:
                let cmp = lhs.fileName.localizedStandardCompare(rhs.fileName)
                ordered = cmp == .orderedAscending
            case .modified:
                ordered = lhs.modifiedAt < rhs.modifiedAt
            case .size:
                if lhs.fileSize != rhs.fileSize {
                    ordered = lhs.fileSize < rhs.fileSize
                } else {
                    ordered = lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
                }
            case .kind:
                if lhs.fileExtension.caseInsensitiveCompare(rhs.fileExtension) != .orderedSame {
                    ordered = lhs.fileExtension.localizedStandardCompare(rhs.fileExtension) == .orderedAscending
                } else {
                    ordered = lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
                }
            }
            return sortAscending ? ordered : !ordered
        }
    }

    private var totalFilteredSize: Int64 {
        filteredFiles.reduce(0) { $0 + $1.fileSize }
    }

    private var totalVaultFilesSize: Int64 {
        store.storedFiles.reduce(0) { $0 + $1.fileSize }
    }

    private var selectedFile: StoredFile? {
        guard let path = appState.selectedStoredFilePath else { return nil }
        return store.storedFiles.first { $0.relativePath == path }
    }

    private func fileCount(for category: StoredFileCategory) -> Int {
        if category == .all {
            return store.storedFiles.count
        }
        return store.storedFiles.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }

    var body: some View {
        GeometryReader { geometry in
            let totalWidth = max(geometry.size.width, 1)
            let canShowInspector = showInspector && totalWidth >= (minBrowserWidth + minInspectorWidth + 16)
            let maxInspector = max(minInspectorWidth, min(maxInspectorWidthLimit, totalWidth - minBrowserWidth))
            let effectiveInspectorWidth = min(max(CGFloat(storedInspectorWidth), minInspectorWidth), maxInspector)

            HStack(spacing: 0) {
                fileBrowserPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if canShowInspector {
                    SplitDividerHandle(
                        theme: theme,
                        onDragChanged: { translationWidth in
                            if dragStartInspectorWidth == nil {
                                dragStartInspectorWidth = effectiveInspectorWidth
                            }
                            let start = dragStartInspectorWidth ?? effectiveInspectorWidth
                            let proposed = start - translationWidth
                            let clamped = min(max(proposed, minInspectorWidth), maxInspector)
                            storedInspectorWidth = Double(clamped)
                        },
                        onDragEnded: {
                            dragStartInspectorWidth = nil
                        },
                        onDoubleClick: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                storedInspectorWidth = Double(min(defaultInspectorWidth, maxInspector))
                            }
                        }
                    )

                    inspectorPane
                        .frame(width: effectiveInspectorWidth)
                        .frame(maxHeight: .infinity)
                }
            }
            .coordinateSpace(name: "filesSplitContainer")
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background.color)
        .sheet(isPresented: $showNewFolderSheet) {
            newFolderSheet
        }
        .alert(
            "Move File to Trash",
            isPresented: Binding(
                get: { pendingFileDeletion != nil },
                set: { if !$0 { pendingFileDeletion = nil } }
            ),
            presenting: pendingFileDeletion
        ) { file in
            Button("Cancel", role: .cancel) {
                pendingFileDeletion = nil
            }
            Button("Move to Trash", role: .destructive) {
                if appState.selectedStoredFilePath == file.relativePath {
                    appState.selectedStoredFilePath = nil
                }
                store.deleteStoredFile(at: file.relativePath)
                pendingFileDeletion = nil
            }
        } message: { file in
            let days = store.trashRetentionDays
            if days <= 0 {
                Text("Move '\(file.fileName)' to Trash? You can restore it later from the Trash folder.")
            } else {
                let unit = days == 1 ? "day" : "days"
                Text("Move '\(file.fileName)' to Trash? It will be permanently deleted after \(days) \(unit).")
            }
        }
    }

    // MARK: - Left Pane: File Browser

    private var fileBrowserPane: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle()
                .fill(theme.border.color)
                .frame(height: 1)

            filterBar
            Rectangle()
                .fill(theme.border.color)
                .frame(height: 1)

            // File Content Area (guaranteed to fill all remaining height & width)
            ZStack {
                if store.storedFiles.isEmpty {
                    emptyVaultDropState
                } else if filteredFiles.isEmpty {
                    emptyFilteredState
                } else if viewMode == .list {
                    fileListView
                } else {
                    fileGridView
                }

                if isDropTargeted {
                    dropOverlay
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleFileDrop(providers)
            }

            Rectangle()
                .fill(theme.border.color)
                .frame(height: 1)

            statusFooterBar
        }
        .background(theme.background.color)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Files")
                        .font(.title2.bold())
                        .foregroundStyle(theme.text.color)

                    if !selectedSubfolder.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.textMuted.color)
                            Label(selectedSubfolder, systemImage: "folder.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.accent.color)
                                .lineLimit(1)
                            Button {
                                selectedSubfolder = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(theme.textMuted.color)
                            }
                            .buttonStyle(.plain)
                            .help("Show all folders")
                        }
                    }
                }

                Text("Store documents, PDFs, media, and archives inside your vault with #tags")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary.color)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // View Mode Toggle (List / Grid)
            HStack(spacing: 2) {
                viewModeButton(mode: .list, icon: "list.bullet", help: "List view")
                viewModeButton(mode: .grid, icon: "square.grid.2x2", help: "Grid view")
            }
            .padding(2)
            .background(theme.background.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.border.color, lineWidth: 1)
            )

            // Sort Menu
            Menu {
                ForEach(FilesSortField.allCases) { field in
                    Button {
                        if sortField == field {
                            sortAscending.toggle()
                        } else {
                            sortField = field
                            sortAscending = (field == .name || field == .kind)
                        }
                    } label: {
                        HStack {
                            Text(field.rawValue)
                            if sortField == field {
                                Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                            }
                        }
                    }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
                    .labelStyle(.iconOnly)
                    .frame(width: 26, height: 22)
            }
            .menuStyle(.borderlessButton)
            .help("Sort files (\(sortField.rawValue))")

            Button {
                showNewFolderSheet = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button {
                appState.triggerFileVaultImport(using: store, subfolder: selectedSubfolder)
            } label: {
                Label("Import", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(showInspector ? theme.accent.color : theme.textSecondary.color)
            }
            .buttonStyle(.borderless)
            .help(showInspector ? "Hide Inspector" : "Show Inspector")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(theme.backgroundSecondary.color)
    }

    private func viewModeButton(mode: FilesViewMode, icon: String, help: String) -> some View {
        let isSelected = viewMode == mode
        return Button {
            viewMode = mode
        } label: {
            Image(systemName: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(isSelected ? theme.accentContrast.color : theme.textSecondary.color)
                .frame(width: 24, height: 20)
                .background(
                    isSelected ? theme.accent.color : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(StoredFileCategory.allCases, id: \.self) { category in
                            categoryPill(for: category)
                        }
                    }
                    .padding(.vertical, 1)
                }

                if !store.fileFolders.isEmpty {
                    Menu {
                        Button {
                            selectedSubfolder = ""
                        } label: {
                            HStack {
                                Text("All Folders")
                                if selectedSubfolder.isEmpty {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }

                        Divider()

                        ForEach(store.fileFolders, id: \.self) { folder in
                            Button {
                                selectedSubfolder = folder
                            } label: {
                                HStack {
                                    Label(folder, systemImage: "folder")
                                    if selectedSubfolder == folder {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder")
                                .font(.caption)
                                .foregroundStyle(selectedSubfolder.isEmpty ? theme.textSecondary.color : theme.accent.color)
                            Text(selectedSubfolder.isEmpty ? "All Folders" : selectedSubfolder)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(theme.text.color)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(theme.textMuted.color)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(theme.surface.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(theme.border.color, lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }

            if !store.allFileTags.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "tag")
                        .font(.caption2)
                        .foregroundStyle(theme.textMuted.color)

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
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(theme.backgroundSecondary.color.opacity(0.65))
    }

    private func categoryPill(for category: StoredFileCategory) -> some View {
        let isSelected = selectedCategory == category
        let count = fileCount(for: category)

        return Button {
            selectedCategory = category
        } label: {
            HStack(spacing: 5) {
                Image(systemName: categoryIconName(for: category))
                    .font(.caption2.weight(.semibold))
                Text(category.rawValue)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                if count > 0 || category == .all {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .opacity(isSelected ? 0.85 : 0.65)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected ? theme.accent.color : theme.surface.color,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : theme.border.color, lineWidth: 1)
            )
            .foregroundStyle(isSelected ? theme.accentContrast.color : theme.textSecondary.color)
        }
        .buttonStyle(.plain)
    }

    // MARK: - File List & Grid Views

    private var fileListView: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(filteredFiles) { file in
                    let isSelected = appState.selectedStoredFilePath == file.relativePath
                    let isHovered = hoveredFilePath == file.relativePath

                    StoredFileListRow(
                        file: file,
                        fileURL: store.readableFileURL(for: file.relativePath),
                        theme: theme,
                        isSelected: isSelected,
                        isHovered: isHovered,
                        onOpen: {
                            NSWorkspace.shared.open(store.readableFileURL(for: file.relativePath))
                        },
                        onReveal: {
                            NSWorkspace.shared.activateFileViewerSelecting([store.resolvedURL(for: file.relativePath)])
                        },
                        onSelectTag: { tag in
                            selectedTagFilter = (selectedTagFilter == tag) ? nil : tag
                        }
                    )
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            hoveredFilePath = file.relativePath
                        } else if hoveredFilePath == file.relativePath {
                            hoveredFilePath = nil
                        }
                    }
                    .onTapGesture(count: 2) {
                        appState.selectedStoredFilePath = file.relativePath
                        NSWorkspace.shared.open(store.readableFileURL(for: file.relativePath))
                    }
                    .onTapGesture {
                        appState.selectedStoredFilePath = file.relativePath
                    }
                    .contextMenu {
                        fileContextMenu(for: file)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fileGridView: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155, maximum: 205), spacing: 12)],
                spacing: 12
            ) {
                ForEach(filteredFiles) { file in
                    let isSelected = appState.selectedStoredFilePath == file.relativePath
                    let isHovered = hoveredFilePath == file.relativePath

                    StoredFileGridCard(
                        file: file,
                        fileURL: store.readableFileURL(for: file.relativePath),
                        theme: theme,
                        isSelected: isSelected,
                        isHovered: isHovered
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onHover { hovering in
                        if hovering {
                            hoveredFilePath = file.relativePath
                        } else if hoveredFilePath == file.relativePath {
                            hoveredFilePath = nil
                        }
                    }
                    .onTapGesture(count: 2) {
                        appState.selectedStoredFilePath = file.relativePath
                        NSWorkspace.shared.open(store.readableFileURL(for: file.relativePath))
                    }
                    .onTapGesture {
                        appState.selectedStoredFilePath = file.relativePath
                    }
                    .contextMenu {
                        fileContextMenu(for: file)
                    }
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func fileContextMenu(for file: StoredFile) -> some View {
        Button("Open with Default App") {
            NSWorkspace.shared.open(store.readableFileURL(for: file.relativePath))
        }
        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([store.resolvedURL(for: file.relativePath)])
        }
        Button("Copy Vault Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(file.relativePath, forType: .string)
        }
        Divider()
        Button("Delete File", role: .destructive) {
            pendingFileDeletion = file
        }
    }

    // MARK: - Empty & Drop States

    private var emptyVaultDropState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(theme.accent.color.opacity(0.12))
                    .frame(width: 64, height: 64)
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(theme.accent.color)
            }

            VStack(spacing: 6) {
                Text("Drop Files Into Your Vault")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.text.color)
                Text("Drag and drop PDFs, documents, images, or folders here to keep everything organized locally with #tags.")
                    .font(.callout)
                    .foregroundStyle(theme.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            HStack(spacing: 10) {
                Button {
                    appState.triggerFileVaultImport(using: store, subfolder: selectedSubfolder)
                } label: {
                    Label("Import Files...", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showNewFolderSheet = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(36)
        .frame(maxWidth: 460)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.surface.color.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border.color, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyFilteredState: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(theme.textMuted.color)

            Text("No Matching Files")
                .font(.headline)
                .foregroundStyle(theme.text.color)

            Text("Try adjusting your category, folder, tag, or search filter.")
                .font(.callout)
                .foregroundStyle(theme.textSecondary.color)

            if hasActiveFilters {
                Button("Clear Filters") {
                    selectedCategory = .all
                    selectedSubfolder = ""
                    selectedTagFilter = nil
                    appState.searchQuery = ""
                }
                .buttonStyle(.bordered)
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(theme.accent.color, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
            .background(theme.accent.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(theme.accent.color)
                    Text(selectedSubfolder.isEmpty ? "Drop to Store in Files" : "Drop to Store in files/\(selectedSubfolder)")
                        .font(.headline)
                        .foregroundStyle(theme.accent.color)
                }
            }
            .padding(14)
    }

    // MARK: - Status Footer Bar

    private var statusFooterBar: some View {
        HStack(spacing: 10) {
            let countLabel = filteredFiles.count == 1 ? "1 item" : "\(filteredFiles.count) items"
            let sizeLabel = ByteCountFormatter.string(fromByteCount: totalFilteredSize, countStyle: .file)

            if hasActiveFilters {
                Text("\(countLabel) of \(store.storedFiles.count) · \(sizeLabel)")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary.color)
            } else {
                Text("\(countLabel) · \(sizeLabel)")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary.color)
            }

            Spacer()

            Text("Drop files anywhere to import")
                .font(.caption2)
                .foregroundStyle(theme.textMuted.color)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(theme.backgroundSecondary.color.opacity(0.75))
    }

    // MARK: - Right Pane: Inspector

    private var inspectorPane: some View {
        Group {
            if let file = selectedFile {
                fileDetailInspector(for: file)
            } else {
                emptyInspectorView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundSecondary.color)
    }

    private var emptyInspectorView: some View {
        VStack(spacing: 18) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.surface.color)
                    .frame(width: 56, height: 56)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(theme.border.color, lineWidth: 1)
                    )
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(theme.accent.color)
            }

            VStack(spacing: 5) {
                Text("No File Selected")
                    .font(.headline)
                    .foregroundStyle(theme.text.color)
                Text("Select a file from the list to preview it, inspect metadata, and organize #tags.")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 210)
            }

            VStack(spacing: 8) {
                inspectorSummaryRow(label: "Stored Files", value: "\(store.storedFiles.count)")
                inspectorSummaryRow(label: "Total Size", value: ByteCountFormatter.string(fromByteCount: totalVaultFilesSize, countStyle: .file))
                inspectorSummaryRow(label: "Folders", value: "\(store.fileFolders.count)")
                inspectorSummaryRow(label: "Tags", value: "\(store.allFileTags.count)")
            }
            .padding(12)
            .background(theme.surface.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(theme.border.color, lineWidth: 1)
            )
            .padding(.horizontal, 18)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inspectorSummaryRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(theme.textSecondary.color)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.text.color)
        }
    }

    private func fileDetailInspector(for file: StoredFile) -> some View {
        let fileURL = store.readableFileURL(for: file.relativePath)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // QuickLook Preview Card (strictly constrained so QLPreviewView never breaks layout)
                QuickLookPreviewRepresentable(url: fileURL)
                    .id(file.relativePath)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .background(theme.surface.color)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(theme.border.color, lineWidth: 1)
                    )

                // File Title & Extension
                VStack(alignment: .leading, spacing: 6) {
                    Text(file.fileName)
                        .font(.headline)
                        .foregroundStyle(theme.text.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        if !file.fileExtension.isEmpty {
                            Text(file.fileExtension.uppercased())
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(categoryTint(for: file.category).opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(categoryTint(for: file.category))
                        }

                        Text(ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(theme.textSecondary.color)
                    }
                }

                // Quick Actions
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.open(fileURL)
                    } label: {
                        Label("Open", systemImage: "arrow.up.forward.app")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    } label: {
                        Label("Finder", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(role: .destructive) {
                        pendingFileDeletion = file
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Delete file from vault")
                }

                Rectangle()
                    .fill(theme.border.color)
                    .frame(height: 1)

                // Tags Section
                VStack(alignment: .leading, spacing: 10) {
                    Label("Tags", systemImage: "tag")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.textSecondary.color)

                    if file.tags.isEmpty {
                        Text("No tags assigned yet.")
                            .font(.caption)
                            .foregroundStyle(theme.textMuted.color)
                    } else {
                        FlowLayout(spacing: 6) {
                            ForEach(file.tags, id: \.self) { tag in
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
                                .background(theme.tagBackground.color, in: Capsule())
                                .foregroundStyle(theme.tagText.color)
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        TextField("Add tag...", text: $newTagInput)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .onSubmit { addTag(to: file) }
                        Button("Add") { addTag(to: file) }
                            .controlSize(.small)
                            .disabled(newTagInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Rectangle()
                    .fill(theme.border.color)
                    .frame(height: 1)

                // Metadata Details Card
                VStack(alignment: .leading, spacing: 8) {
                    Label("Information", systemImage: "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.textSecondary.color)

                    VStack(spacing: 8) {
                        inspectorDetailRow(label: "Category", value: file.category.rawValue)
                        inspectorDetailRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
                        inspectorDetailRow(label: "Location", value: file.folderPath.isEmpty ? "files/" : "files/\(file.folderPath)")
                        inspectorDetailRow(label: "Created", value: file.createdAt.formatted(date: .abbreviated, time: .shortened))
                        inspectorDetailRow(label: "Modified", value: file.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    .padding(10)
                    .background(theme.surface.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(theme.border.color, lineWidth: 1)
                    )
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inspectorDetailRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(theme.textSecondary.color)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption)
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    // MARK: - New Folder Sheet

    private var newFolderSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Storage Folder")
                .font(.headline)
            Text("Creates a top-level folder inside files/.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
        .frame(width: 340)
    }

    // MARK: - Helpers

    private func fileTagChip(label: String, tag: String?) -> some View {
        let isSelected = selectedTagFilter == tag
        return Button {
            selectedTagFilter = tag
        } label: {
            Text(label)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    isSelected ? theme.accent.color : theme.tagBackground.color,
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? theme.accentContrast.color : theme.tagText.color)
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
        store.createStoredFileFolder(named: name, inSubfolder: "")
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

// MARK: - Resizable Split Divider Handle

private struct SplitDividerHandle: View {
    let theme: BiseoTheme
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onDoubleClick: () -> Void

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var cursorPushed = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isDragging || isHovering ? theme.accent.color : theme.border.color)
                .frame(width: isDragging || isHovering ? 2 : 1)

            if isHovering || isDragging {
                Capsule()
                    .fill(theme.accent.color)
                    .frame(width: 4, height: 32)
            }
        }
        .frame(width: 9)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            updateCursor(active: hovering || isDragging)
        }
        .onDisappear {
            updateCursor(active: false)
        }
        .onTapGesture(count: 2) {
            onDoubleClick()
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("filesSplitContainer"))
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        updateCursor(active: true)
                    }
                    onDragChanged(value.translation.width)
                }
                .onEnded { _ in
                    isDragging = false
                    updateCursor(active: isHovering)
                    onDragEnded()
                }
        )
        .help("Drag to resize · Double-click to reset")
    }

    private func updateCursor(active: Bool) {
        if active && !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !active && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}

// MARK: - File List Row

private struct StoredFileListRow: View {
    let file: StoredFile
    let fileURL: URL
    let theme: BiseoTheme
    let isSelected: Bool
    let isHovered: Bool
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onSelectTag: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            FileThumbnailBadge(file: file, fileURL: fileURL, theme: theme, size: 38)

            VStack(alignment: .leading, spacing: 4) {
                Text(file.fileName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 7) {
                    if !file.fileExtension.isEmpty {
                        Text(file.fileExtension.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(categoryTint(for: file.category))
                    }

                    Text(ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary.color)

                    if !file.folderPath.isEmpty {
                        Label(file.folderPath, systemImage: "folder")
                            .font(.caption)
                            .foregroundStyle(theme.textSecondary.color)
                            .lineLimit(1)
                    }

                    ForEach(file.tags.prefix(4), id: \.self) { tag in
                        Button {
                            onSelectTag(tag)
                        } label: {
                            Text("#\(tag)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(theme.tagBackground.color, in: Capsule())
                                .foregroundStyle(theme.tagText.color)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 8)

            if isHovered || isSelected {
                HStack(spacing: 4) {
                    Button(action: onOpen) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.caption)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Open with Default App")

                    Button(action: onReveal) {
                        Image(systemName: "folder")
                            .font(.caption)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Reveal in Finder")
                }
            }

            Text(file.modifiedAt.formatted(date: .abbreviated, time: .omitted))
                .font(.caption)
                .foregroundStyle(theme.textMuted.color)
                .monospacedDigit()
                .frame(minWidth: 74, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(rowBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isSelected ? theme.accent.color.opacity(0.65) : Color.clear, lineWidth: 1.25)
        )
    }

    private var rowBackgroundColor: Color {
        if isSelected {
            return theme.accent.color.opacity(0.14)
        }
        if isHovered {
            return theme.surface.color.opacity(0.85)
        }
        return Color.clear
    }
}

// MARK: - File Grid Card

private struct StoredFileGridCard: View {
    let file: StoredFile
    let fileURL: URL
    let theme: BiseoTheme
    let isSelected: Bool
    let isHovered: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.backgroundSecondary.color)

                FileThumbnailBadge(file: file, fileURL: fileURL, theme: theme, size: 76, fillContainer: true)
            }
            .frame(height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(file.fileName)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary.color)

                    Spacer()

                    if !file.fileExtension.isEmpty {
                        Text(file.fileExtension.uppercased())
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(categoryTint(for: file.category))
                    }
                }

                if !file.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(file.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(theme.tagBackground.color, in: Capsule())
                                .foregroundStyle(theme.tagText.color)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isSelected ? theme.accent.color.opacity(0.13) : theme.surface.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(
                    isSelected ? theme.accent.color : (isHovered ? theme.accent.color.opacity(0.45) : theme.border.color),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
    }
}

// MARK: - Thumbnail & Category Icon Badge

private struct FileThumbnailBadge: View {
    let file: StoredFile
    let fileURL: URL
    let theme: BiseoTheme
    let size: CGFloat
    var fillContainer: Bool = false

    @State private var thumbnail: NSImage? = nil

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(
                        maxWidth: fillContainer ? .infinity : size,
                        maxHeight: fillContainer ? .infinity : size
                    )
                    .frame(width: fillContainer ? nil : size, height: fillContainer ? nil : size)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(theme.border.color.opacity(0.7), lineWidth: 0.5)
                    )
            } else {
                let tint = categoryTint(for: file.category)
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.13))
                    Image(systemName: categoryIconName(for: file.category))
                        .font(.system(size: fillContainer ? 28 : 17, weight: .medium))
                        .foregroundStyle(tint)
                }
                .frame(width: fillContainer ? 54 : size, height: fillContainer ? 54 : size)
            }
        }
        .task(id: file.relativePath) {
            guard file.category == .images else {
                thumbnail = nil
                return
            }
            thumbnail = await FileThumbnailLoader.shared.thumbnail(for: fileURL, maxPixelSize: Int(size * 3))
        }
    }
}

@MainActor
private final class FileThumbnailLoader {
    static let shared = FileThumbnailLoader()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 150
    }

    func thumbnail(for url: URL, maxPixelSize: Int) async -> NSImage? {
        let cacheKey = "\(url.path)#\(maxPixelSize)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let cgImage: CGImage? = await Task.detached(priority: .utility) {
            let options: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
                return nil
            }
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
        }.value

        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: cacheKey)
        return image
    }
}

private func categoryIconName(for category: StoredFileCategory) -> String {
    switch category {
    case .all: return "square.grid.2x2"
    case .documents: return "doc.richtext"
    case .images: return "photo"
    case .media: return "play.rectangle"
    case .archives: return "archivebox"
    case .other: return "doc"
    }
}

private func categoryTint(for category: StoredFileCategory) -> Color {
    switch category {
    case .all: return .secondary
    case .documents: return Color(red: 0.27, green: 0.51, blue: 0.78)
    case .images: return Color(red: 0.34, green: 0.62, blue: 0.45)
    case .media: return Color(red: 0.72, green: 0.42, blue: 0.64)
    case .archives: return Color(red: 0.78, green: 0.55, blue: 0.26)
    case .other: return Color(red: 0.54, green: 0.54, blue: 0.58)
    }
}

// MARK: - True Wrapping Flow Layout for Tags

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(
            width: proposal.width ?? max(currentX - spacing, 0),
            height: currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Safe QuickLook Preview Wrapper

/// Wraps QLPreviewView inside a container NSView with no intrinsic content size
/// so AppKit QuickLook never forces unexpected layout compression on SwiftUI panes.
final class QuickLookContainerNSView: NSView {
    let previewView: QLPreviewView

    override init(frame frameRect: NSRect) {
        self.previewView = QLPreviewView(frame: frameRect, style: .normal) ?? QLPreviewView()
        super.init(frame: frameRect)
        previewView.autostarts = true
        previewView.autoresizingMask = [.width, .height]
        previewView.frame = bounds
        addSubview(previewView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
}

struct QuickLookPreviewRepresentable: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QuickLookContainerNSView {
        let container = QuickLookContainerNSView(frame: .zero)
        container.previewView.previewItem = url as NSURL
        return container
    }

    func updateNSView(_ nsView: QuickLookContainerNSView, context: Context) {
        let item = url as NSURL
        if nsView.previewView.previewItem?.previewItemURL != url {
            nsView.previewView.previewItem = item
            nsView.previewView.refreshPreviewItem()
        }
    }
}
