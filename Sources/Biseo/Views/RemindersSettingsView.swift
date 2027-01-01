import AppKit
import BiseoCore
import SwiftUI

struct RemindersSettingsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var isRequestingAccess: Bool = false

    private static let intervalOptions = [1, 5, 15, 30, 60]

    var body: some View {
        Form {
            Section("Reminders.app Connection") {
                HStack(spacing: 8) {
                    Image(systemName: statusIconName)
                        .foregroundStyle(statusColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.remindersAuthState.displayName)
                            .font(.callout.weight(.medium))
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    if appState.remindersAuthState == .denied || appState.remindersAuthState == .restricted {
                        Button("Open System Settings") {
                            openRemindersPrivacySettings()
                        }
                    } else if !appState.remindersAuthState.isAuthorized {
                        Button {
                            connectReminders()
                        } label: {
                            if isRequestingAccess {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("Connect to Reminders", systemImage: "checklist")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isRequestingAccess)
                    } else {
                        Button {
                            appState.syncReminders(using: store)
                        } label: {
                            if appState.isRemindersSyncing {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Syncing...")
                                }
                            } else {
                                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.isRemindersSyncing)
                    }
                }

                if let message = appState.remindersStatusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(appState.remindersStatusIsError ? .red : .green)
                        .textSelection(.enabled)
                }

                if let report = appState.lastRemindersSyncReport {
                    LabeledContent("Last Sync") {
                        Text(report.syncedAt, style: .relative)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Sync Behavior") {
                Picker("Sync Direction", selection: Binding(
                    get: { appState.remindersConfiguration.syncDirection },
                    set: { newValue in
                        appState.remindersConfiguration.syncDirection = newValue
                        appState.saveRemindersConfiguration(vaultStore: store)
                    }
                )) {
                    ForEach(RemindersSyncDirection.allCases) { direction in
                        Text(direction.displayName).tag(direction)
                    }
                }

                Text(appState.remindersConfiguration.syncDirection.detailDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Picker("Reminders List", selection: Binding<String>(
                        get: { appState.remindersConfiguration.selectedListID ?? "__default__" },
                        set: { newValue in
                            appState.remindersConfiguration.selectedListID = (newValue == "__default__") ? nil : newValue
                            appState.saveRemindersConfiguration(vaultStore: store)
                        }
                    )) {
                        Text(appState.remindersConfiguration.syncAllLists ? "All Lists (Push to Default)" : "Default Reminders List")
                            .tag("__default__")
                        ForEach(appState.remindersLists) { list in
                            Text(list.isDefault ? "\(list.title) (Default)" : list.title)
                                .tag(list.id)
                        }
                    }

                    Button {
                        appState.refreshRemindersAuthorizationAndLists()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh lists from Reminders.app")
                    .disabled(!appState.remindersAuthState.isAuthorized)
                }

                if appState.remindersConfiguration.selectedListID == nil {
                    Toggle("Pull from all Reminders lists", isOn: Binding(
                        get: { appState.remindersConfiguration.syncAllLists },
                        set: { newValue in
                            appState.remindersConfiguration.syncAllLists = newValue
                            appState.saveRemindersConfiguration(vaultStore: store)
                        }
                    ))
                }

                Picker("Import New Reminders Into", selection: Binding(
                    get: { appState.remindersConfiguration.resolvedTargetNotePath },
                    set: { newValue in
                        appState.remindersConfiguration.targetNotePath = newValue
                        appState.saveRemindersConfiguration(vaultStore: store)
                    }
                )) {
                    Text("Tasks.md (Inbox)").tag(VaultPaths.defaultTasksNote)
                    ForEach(store.notes.filter { $0.relativePath != VaultPaths.defaultTasksNote }) { note in
                        Text(note.title).tag(note.relativePath)
                    }
                }

                Toggle("Sync tasks across all vault notes", isOn: Binding(
                    get: { appState.remindersConfiguration.syncAllVaultNotes },
                    set: { newValue in
                        appState.remindersConfiguration.syncAllVaultNotes = newValue
                        appState.saveRemindersConfiguration(vaultStore: store)
                    }
                ))

                Toggle("Include completed reminders on initial import", isOn: Binding(
                    get: { appState.remindersConfiguration.includeCompletedOnImport },
                    set: { newValue in
                        appState.remindersConfiguration.includeCompletedOnImport = newValue
                        appState.saveRemindersConfiguration(vaultStore: store)
                    }
                ))

                Toggle("Tag imported reminders with #reminders", isOn: Binding(
                    get: { appState.remindersConfiguration.addRemindersTagOnImport },
                    set: { newValue in
                        appState.remindersConfiguration.addRemindersTagOnImport = newValue
                        appState.saveRemindersConfiguration(vaultStore: store)
                    }
                ))
            }

            Section("Automatic Sync") {
                Toggle("Auto-sync in the background", isOn: Binding(
                    get: { appState.remindersConfiguration.autoSyncEnabled },
                    set: { newValue in
                        appState.remindersConfiguration.autoSyncEnabled = newValue
                        appState.saveRemindersConfiguration(vaultStore: store)
                    }
                ))

                if appState.remindersConfiguration.autoSyncEnabled {
                    Picker("Sync Interval", selection: Binding(
                        get: { appState.remindersConfiguration.clampedAutoSyncIntervalMinutes },
                        set: { newValue in
                            appState.remindersConfiguration.autoSyncIntervalMinutes = newValue
                            appState.saveRemindersConfiguration(vaultStore: store)
                        }
                    )) {
                        ForEach(Self.intervalOptions, id: \.self) { minutes in
                            Text(minutes == 1 ? "Every 1 minute" : "Every \(minutes) minutes")
                                .tag(minutes)
                        }
                    }
                }
            }

            Section("Plugin Commands") {
                LabeledContent("/remind <task>") {
                    Text("Create a reminder in Reminders.app and insert it in the note")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("/reminders") {
                    Text("Insert open reminders from Reminders.app as a checklist")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("⇧⌘P → Reminders") {
                    Text("Sync Now, Create Reminder, or Insert Open Reminders")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            appState.refreshRemindersAuthorizationAndLists()
        }
    }

    private var statusIconName: String {
        switch appState.remindersAuthState {
        case .fullAccess: return "checkmark.circle.fill"
        case .denied, .restricted: return "exclamationmark.triangle.fill"
        case .notDetermined, .writeOnly: return "checklist"
        }
    }

    private var statusColor: Color {
        switch appState.remindersAuthState {
        case .fullAccess: return .green
        case .denied, .restricted: return .red
        case .notDetermined, .writeOnly: return .orange
        }
    }

    private var statusSubtitle: String {
        switch appState.remindersAuthState {
        case .fullAccess:
            let count = appState.remindersLists.count
            return count > 0
                ? "Full access granted (\(count) list\(count == 1 ? "" : "s") available)."
                : "Full access granted to macOS Reminders.app."
        case .denied:
            return "Allow Biseo under System Settings → Privacy & Security → Reminders."
        case .restricted:
            return "Reminders access is restricted on this Mac."
        case .writeOnly:
            return "Full Reminders access is required for two-way sync."
        case .notDetermined:
            return "Grant access to sync tasks between Biseo and macOS Reminders.app."
        }
    }

    private func connectReminders() {
        isRequestingAccess = true
        Task {
            await appState.requestRemindersAccess()
            await MainActor.run {
                isRequestingAccess = false
            }
        }
    }

    private func openRemindersPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }
}
