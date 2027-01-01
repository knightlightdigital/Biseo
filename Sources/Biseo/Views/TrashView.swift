import AppKit
import BiseoCore
import SwiftUI

private enum TrashFilterKind: String, CaseIterable, Identifiable {
    case all = "All"
    case notes = "Notes"
    case files = "Files"

    var id: String { rawValue }
}

struct TrashView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var filterKind: TrashFilterKind = .all
    @State private var selectedItemID: String?
    @State private var pendingPermanentDelete: TrashedItem?
    @State private var showEmptyTrashConfirmation = false

    private var theme: BiseoTheme {
        appState.activeTheme
    }

    private var filteredItems: [TrashedItem] {
        let query = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return store.trashedItems.filter { item in
            switch filterKind {
            case .all:
                break
            case .notes:
                if item.kind != .note { return false }
            case .files:
                if item.kind != .file { return false }
            }

            if !query.isEmpty {
                let matchesTitle = item.title.lowercased().contains(query)
                let matchesPath = item.originalRelativePath.lowercased().contains(query)
                let matchesTag = item.storedFileRecord?.tags.contains { $0.contains(query) } ?? false
                if !(matchesTitle || matchesPath || matchesTag) {
                    return false
                }
            }
            return true
        }
    }

    private var selectedItem: TrashedItem? {
        guard let selectedItemID else { return nil }
        return store.trashedItem(id: selectedItemID)
    }

    private var retentionSubtitle: String {
        let days = store.trashRetentionDays
        if days <= 0 {
            return "Auto-purge is off — deleted documents stay here until you empty Trash"
        }
        let unit = days == 1 ? "day" : "days"
        return "Deleted documents are automatically purged after \(days) \(unit)"
    }

    private func count(for filter: TrashFilterKind) -> Int {
        switch filter {
        case .all: return store.trashedItems.count
        case .notes: return store.trashedItems.filter { $0.kind == .note }.count
        case .files: return store.trashedItems.filter { $0.kind == .file }.count
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if store.trashedItems.isEmpty {
                emptyTrashState
            } else {
                HSplitView {
                    trashListPane
                        .frame(minWidth: 250, idealWidth: 300, maxWidth: 400)

                    detailPane
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(theme.background.color)
        .onAppear {
            store.purgeExpiredTrashItems()
            if selectedItemID == nil {
                selectedItemID = filteredItems.first?.id
            }
        }
        .alert(
            "Delete Permanently",
            isPresented: Binding(
                get: { pendingPermanentDelete != nil },
                set: { if !$0 { pendingPermanentDelete = nil } }
            ),
            presenting: pendingPermanentDelete
        ) { item in
            Button("Cancel", role: .cancel) {
                pendingPermanentDelete = nil
            }
            Button("Delete Permanently", role: .destructive) {
                if selectedItemID == item.id {
                    selectedItemID = nil
                }
                store.permanentlyDeleteTrashedItem(id: item.id)
                pendingPermanentDelete = nil
            }
        } message: { item in
            Text("Permanently delete '\(item.title)'? This action cannot be undone.")
        }
        .alert(
            "Empty Trash",
            isPresented: $showEmptyTrashConfirmation
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) {
                selectedItemID = nil
                store.emptyTrash()
            }
        } message: {
            let count = store.trashedItems.count
            let label = count == 1 ? "1 item" : "\(count) items"
            Text("Permanently delete all \(label) in Trash? This action cannot be undone.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Trash")
                    .font(.title2.bold())
                    .foregroundStyle(theme.text.color)
                Text(retentionSubtitle)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary.color)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ForEach(TrashFilterKind.allCases) { filter in
                    filterPill(for: filter)
                }
            }

            Button(role: .destructive) {
                showEmptyTrashConfirmation = true
            } label: {
                Label("Empty Trash", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .disabled(store.trashedItems.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(theme.backgroundSecondary.color)
    }

    private func filterPill(for filter: TrashFilterKind) -> some View {
        let isSelected = filterKind == filter
        let total = count(for: filter)
        return Button {
            filterKind = filter
        } label: {
            HStack(spacing: 4) {
                Text(filter.rawValue)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                Text("\(total)")
                    .font(.caption2.monospacedDigit())
                    .opacity(isSelected ? 0.85 : 0.65)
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

    // MARK: - List Pane

    private var trashListPane: some View {
        VStack(spacing: 0) {
            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                    Text("No matching items in Trash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(selection: $selectedItemID) {
                    ForEach(filteredItems) { item in
                        TrashedItemRow(
                            item: item,
                            retentionDays: store.trashRetentionDays,
                            theme: theme
                        )
                        .tag(item.id)
                        .contextMenu {
                            Button {
                                restore(item)
                            } label: {
                                Label("Restore", systemImage: "arrow.uturn.backward")
                            }
                            Divider()
                            Button(role: .destructive) {
                                pendingPermanentDelete = item
                            } label: {
                                Label("Delete Permanently", systemImage: "trash.slash")
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: - Detail / Preview Pane

    @ViewBuilder
    private var detailPane: some View {
        if let item = selectedItem {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: item.kind == .note ? "doc.text" : "doc")
                        .font(.title2)
                        .foregroundStyle(theme.accent.color)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.headline)
                            .foregroundStyle(theme.text.color)
                            .lineLimit(1)
                        Text("Original location: \(item.originalFolderDisplay)")
                            .font(.caption)
                            .foregroundStyle(theme.textSecondary.color)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        restore(item)
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)

                    Button(role: .destructive) {
                        pendingPermanentDelete = item
                    } label: {
                        Label("Delete Permanently", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(theme.backgroundSecondary.color)

                Divider()

                // Metadata strip
                HStack(spacing: 16) {
                    Label(item.kind.displayName, systemImage: item.kind == .note ? "note.text" : "folder")
                    Label(
                        "Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .shortened))",
                        systemImage: "clock"
                    )
                    if let expiresAt = item.expirationDate(retentionDays: store.trashRetentionDays) {
                        Label(
                            "Purges \(expiresAt.formatted(date: .abbreviated, time: .omitted))",
                            systemImage: "calendar.badge.clock"
                        )
                        .foregroundStyle(.orange)
                    } else {
                        Label("Manual purge", systemImage: "infinity")
                    }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(theme.textSecondary.color)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(theme.surface.color.opacity(0.6))

                Divider()

                // Content preview
                if item.kind == .note {
                    ScrollView {
                        let markdown = store.previewMarkdown(for: item) ?? ""
                        Text(markdown.isEmpty ? "(Empty note)" : markdown)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(theme.text.color)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.background.color)
                } else {
                    let previewURL = store.readableFileURL(for: item.trashRelativePath)
                    QuickLookPreviewRepresentable(url: previewURL)
                        .id(item.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(16)
                        .background(theme.background.color)
                }
            }
        } else {
            ContentUnavailableView {
                Label("No Item Selected", systemImage: "trash")
            } description: {
                Text("Select a deleted note or file to preview, restore, or permanently delete it.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyTrashState: some View {
        ContentUnavailableView {
            Label("Trash is Empty", systemImage: "trash")
        } description: {
            Text(retentionSubtitle + ". You can change the purge timeframe in Settings → Vault & Editor.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func restore(_ item: TrashedItem) {
        if selectedItemID == item.id {
            selectedItemID = nil
        }
        store.restoreTrashedItem(id: item.id)
    }
}

private struct TrashedItemRow: View {
    let item: TrashedItem
    let retentionDays: Int
    let theme: BiseoTheme

    private var remainingLabel: String {
        guard let days = item.daysRemaining(retentionDays: retentionDays) else {
            return "Kept indefinitely"
        }
        if days == 0 {
            return "Purges today"
        }
        return days == 1 ? "Purges in 1 day" : "Purges in \(days) days"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: item.kind == .note ? "doc.text" : "doc.fill")
                    .font(.caption)
                    .foregroundStyle(theme.accent.color)
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(item.kind.displayName)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(theme.surface.color, in: Capsule())
                    .foregroundStyle(theme.textSecondary.color)
            }

            HStack(spacing: 6) {
                Label(item.originalFolderDisplay, systemImage: "folder")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(remainingLabel)
                    .font(.caption2)
                    .foregroundStyle(retentionDays > 0 ? Color.orange : Color.secondary)
            }

            Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}
