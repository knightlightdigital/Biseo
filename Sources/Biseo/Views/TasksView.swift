import BiseoCore
import SwiftUI

enum TaskStatusFilter: String, CaseIterable {
    case open = "Open"
    case completed = "Completed"
    case all = "All"
}

struct TasksView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var newTaskText: String = ""
    @State private var newTaskTags: String = ""
    @State private var targetNotePath: String = VaultPaths.defaultTasksNote
    @State private var statusFilter: TaskStatusFilter = .open
    @State private var selectedTagFilter: String? = nil

    private var filteredTasks: [TaskItem] {
        let query = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return store.allTasks.filter { task in
            switch statusFilter {
            case .open:
                if task.isCompleted { return false }
            case .completed:
                if !task.isCompleted { return false }
            case .all:
                break
            }

            if let selectedTagFilter, !task.allTags.contains(selectedTagFilter) {
                return false
            }

            if !query.isEmpty {
                let tagQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
                let matchesText = task.text.lowercased().contains(query)
                let matchesNote = task.noteTitle.lowercased().contains(query)
                let matchesTag = task.allTags.contains { $0.contains(tagQuery) }
                if !(matchesText || matchesNote || matchesTag) {
                    return false
                }
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header + Status Filter
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tasks")
                        .font(.title2.bold())
                    Text("Automatically gathered from all Markdown notes and direct task entries")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if appState.isRemindersPluginEnabled {
                    Button {
                        appState.syncReminders(using: store)
                    } label: {
                        if appState.isRemindersSyncing {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Syncing...")
                            }
                        } else {
                            Label("Sync Reminders", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .controlSize(.small)
                    .disabled(appState.isRemindersSyncing)
                    .help(appState.lastRemindersSyncReport?.summaryText ?? "Sync tasks with macOS Reminders.app")
                }

                Picker("Status", selection: $statusFilter) {
                    ForEach(TaskStatusFilter.allCases, id: \.self) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            // Direct Task Input Bar
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    TextField("Add a new task (supports inline #tags and @YYYY-MM-DD)...", text: $newTaskText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addTask() }

                    TextField("Tags (e.g. work, urgent)", text: $newTaskTags)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .onSubmit { addTask() }

                    Picker("Target Note", selection: $targetNotePath) {
                        Text("Tasks.md (Inbox)").tag(VaultPaths.defaultTasksNote)
                        ForEach(store.notes.filter { $0.relativePath != VaultPaths.defaultTasksNote }) { note in
                            Text(note.title).tag(note.relativePath)
                        }
                    }
                    .frame(width: 170)

                    Button("Add Task") { addTask() }
                        .buttonStyle(.borderedProminent)
                        .disabled(newTaskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Auto Tag Filter Bar
                if !store.allTaskTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            tagFilterChip(label: "All Tags", tag: nil)
                            ForEach(store.allTaskTags, id: \.self) { tag in
                                tagFilterChip(label: "#\(tag)", tag: tag)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            // Tasks List
            if filteredTasks.isEmpty {
                ContentUnavailableView {
                    Label("No Tasks Found", systemImage: "checkmark.circle")
                } description: {
                    Text("Add a task above, or write `- [ ] Task` inside any Markdown note.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filteredTasks) { task in
                        HStack(alignment: .center, spacing: 12) {
                            Button {
                                store.toggleTask(task)
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(task.isCompleted ? appState.activeTheme.success.color : appState.activeTheme.textMuted.color)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.text)
                                    .strikethrough(task.isCompleted)
                                    .foregroundStyle(task.isCompleted ? .secondary : .primary)

                                HStack(spacing: 6) {
                                    Button {
                                        appState.openNote(at: task.noteRelativePath)
                                    } label: {
                                        Label(task.noteTitle, systemImage: "doc.text")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.link)

                                    if let due = task.dueDate {
                                        Label(due, systemImage: "calendar")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }

                                    ForEach(task.allTags, id: \.self) { tag in
                                        Button {
                                            selectedTagFilter = (selectedTagFilter == tag) ? nil : tag
                                        } label: {
                                            Text("#\(tag)")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(appState.activeTheme.tagBackground.color, in: Capsule())
                                                .foregroundStyle(appState.activeTheme.tagText.color)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func tagFilterChip(label: String, tag: String?) -> some View {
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

    private func addTask() {
        let trimmed = newTaskText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var tags = newTaskTags
            .components(separatedBy: CharacterSet(charactersIn: ", "))
            .map(TagNormalizer.normalize)
            .filter { !$0.isEmpty }
        if let activeTag = selectedTagFilter, !tags.contains(activeTag) {
            tags.append(activeTag)
        }

        store.createTask(text: trimmed, tags: tags, inNoteRelativePath: targetNotePath)
        newTaskText = ""
        newTaskTags = ""
    }
}
