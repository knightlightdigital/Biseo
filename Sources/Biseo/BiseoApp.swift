import AppKit
import BiseoCore
import SwiftUI

@main
struct BiseoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var store = VaultStore()
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("Biseo") {
            ContentView()
                .environment(store)
                .environment(appState)
                .tint(appState.activeTheme.accent.color)
                .preferredColorScheme(appState.activeTheme.colorScheme)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear {
                    appDelegate.onWillTerminate = { [store] in
                        store.purgeDecryptedTemporaryFiles()
                    }
                    appState.editorMode = store.metadata.preferredEditorMode
                    appState.reloadThemes(vaultRootURL: store.vaultRootURL)
                    if !store.isLocked && appState.selectedNotePath == nil {
                        appState.selectedNotePath = store.notes.first?.relativePath
                    }
                    if !store.isLocked {
                        appState.configureRemindersAutoSync(using: store)
                        appState.configureMailAutoSync(using: store)
                        appState.configureTrashAutoPurge(using: store)
                    }
                    appState.configureCloudAutoSync(using: store, triggerInitialSyncIfEnabled: true)
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Biseo") {
                    openWindow(id: "about")
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("New Note") {
                    guard !store.isLocked else { return }
                    if let created = store.createNote(inFolder: appState.activeNoteFolder) {
                        appState.sidebarSelection = .allNotes
                        appState.selectedNotePath = created.relativePath
                    }
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(store.isLocked)

                Button("New Task") {
                    appState.sidebarSelection = .tasks
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(store.isLocked)

                Divider()

                Button("Import Markdown Files or Folder...") {
                    appState.triggerMarkdownImport(using: store)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(store.isLocked)

                Button("Import Files to Storage...") {
                    appState.triggerFileVaultImport(using: store)
                }
                .disabled(store.isLocked)

                if appState.isMailPluginEnabled {
                    Button("Capture Selected Email from Mail") {
                        appState.captureSelectedEmails(using: store)
                    }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(store.isLocked || appState.isCapturingMail)

                    if appState.mailConfiguration.hasWatchedMailbox {
                        Button("Sync Watched Mail Folder") {
                            appState.syncWatchedMailbox(using: store)
                        }
                        .disabled(store.isLocked || appState.isSyncingWatchedMailbox)
                    }
                }

                Divider()

                if store.isEncrypted && !store.isLocked {
                    Button("Lock Vault") {
                        appState.selectedNotePath = nil
                        appState.selectedStoredFilePath = nil
                        store.lockVault()
                    }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                }

                Button("Choose Vault Folder...") {
                    appState.chooseVaultFolder(using: store)
                }

                Button("Reveal Vault in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.vaultRootURL])
                }
            }

            CommandMenu("Editor") {
                Button("Command Palette...") {
                    appState.showCommandPalette.toggle()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Divider()

                Button("Easy Mode (Visual)") {
                    appState.editorMode = .easy
                    store.setPreferredEditorMode(.easy)
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Pro Mode (Markdown)") {
                    appState.editorMode = .pro
                    store.setPreferredEditorMode(.pro)
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Divider()

                Button("Toggle Inspector") {
                    appState.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                if appState.isAIPluginActive {
                    Button("Ask AI to Write...") {
                        if appState.selectedNotePath != nil {
                            appState.showAskAISheet = true
                        }
                    }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(appState.selectedNotePath == nil)
                }

                Button("Sync Vault Now") {
                    appState.syncCloudVault(using: store)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!appState.cloudSyncConfiguration.isEnabled || !appState.cloudSyncConfiguration.isConfigured || appState.isCloudSyncing)

                Button("Refresh Vault") {
                    store.refreshAll()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environment(store)
                .environment(appState)
                .tint(appState.activeTheme.accent.color)
                .preferredColorScheme(appState.activeTheme.colorScheme)
        }

        Window("About Biseo", id: "about") {
            AboutBiseoView()
                .environment(appState)
                .tint(appState.activeTheme.accent.color)
                .preferredColorScheme(appState.activeTheme.colorScheme)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (@MainActor () -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let iconURL = Bundle.module.url(forResource: "biseo_icon", withExtension: "png"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

struct SettingsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    private static let trashRetentionPresets: [Int] = [1, 3, 7, 14, 30, 60, 90, 0]
    @State private var useCustomTrashRetention: Bool = false
    @State private var customTrashDays: Int = VaultMetadata.defaultTrashRetentionDays
    @State private var showEmptyTrashConfirmation: Bool = false

    private enum TrashRetentionOption: Hashable {
        case preset(Int)
        case custom
    }

    private var selectedTrashOption: TrashRetentionOption {
        if useCustomTrashRetention || !Self.trashRetentionPresets.contains(store.trashRetentionDays) {
            return .custom
        }
        return .preset(store.trashRetentionDays)
    }

    var body: some View {
        TabView {
            vaultSettingsTab
                .tabItem {
                    Label("Vault & Editor", systemImage: "folder.badge.gearshape")
                }

            CloudSyncSettingsView()
                .tabItem {
                    Label("Cloud Sync", systemImage: "icloud")
                }

            AppearanceSettingsView()
                .tabItem {
                    Label("Appearance", systemImage: "paintpalette")
                }

            PluginsSettingsView()
                .tabItem {
                    Label("Plugins", systemImage: "puzzlepiece.extension")
                }
        }
        .frame(width: 760, height: 560)
    }

    private var vaultSettingsTab: some View {
        Form {
            Section("Vault Storage") {
                LabeledContent("Vault Location") {
                    Text(store.vaultRootURL.path)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack {
                    Button("Change Vault Folder...") {
                        appState.chooseVaultFolder(using: store)
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.vaultRootURL])
                    }
                }
            }

            Section("Editor") {
                Picker("Default Editor Mode", selection: Binding(
                    get: { appState.editorMode },
                    set: { newMode in
                        appState.editorMode = newMode
                        store.setPreferredEditorMode(newMode)
                    }
                )) {
                    ForEach(NoteEditorMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Trash") {
                Picker("Auto-Purge Deleted Documents", selection: Binding(
                    get: { selectedTrashOption },
                    set: { option in
                        switch option {
                        case .preset(let days):
                            useCustomTrashRetention = false
                            store.setTrashRetentionDays(days)
                        case .custom:
                            useCustomTrashRetention = true
                            let initial = store.trashRetentionDays > 0 ? store.trashRetentionDays : VaultMetadata.defaultTrashRetentionDays
                            customTrashDays = max(1, min(365, initial))
                            store.setTrashRetentionDays(customTrashDays)
                        }
                    }
                )) {
                    Text("After 1 Day").tag(TrashRetentionOption.preset(1))
                    Text("After 3 Days").tag(TrashRetentionOption.preset(3))
                    Text("After 7 Days (Default)").tag(TrashRetentionOption.preset(7))
                    Text("After 14 Days").tag(TrashRetentionOption.preset(14))
                    Text("After 30 Days").tag(TrashRetentionOption.preset(30))
                    Text("After 60 Days").tag(TrashRetentionOption.preset(60))
                    Text("After 90 Days").tag(TrashRetentionOption.preset(90))
                    Text("Never (Manual Only)").tag(TrashRetentionOption.preset(0))
                    Divider()
                    Text("Custom...").tag(TrashRetentionOption.custom)
                }
                .disabled(store.isLocked)

                if selectedTrashOption == .custom {
                    Stepper(
                        value: Binding(
                            get: { max(1, store.trashRetentionDays) },
                            set: { newValue in
                                let clamped = max(1, min(365, newValue))
                                customTrashDays = clamped
                                store.setTrashRetentionDays(clamped)
                            }
                        ),
                        in: 1...365
                    ) {
                        let days = max(1, store.trashRetentionDays)
                        Text("Purge after \(days) \(days == 1 ? "day" : "days")")
                    }
                    .disabled(store.isLocked)
                }

                HStack {
                    let count = store.trashedItems.count
                    Text(count == 0 ? "Trash is empty." : "\(count) \(count == 1 ? "item" : "items") currently in Trash.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Empty Trash...", role: .destructive) {
                        showEmptyTrashConfirmation = true
                    }
                    .disabled(store.isLocked || store.trashedItems.isEmpty)
                }
            }

            VaultEncryptionSettingsSection()
        }
        .formStyle(.grouped)
        .onAppear {
            let current = store.trashRetentionDays
            useCustomTrashRetention = !Self.trashRetentionPresets.contains(current)
            customTrashDays = current > 0 ? current : VaultMetadata.defaultTrashRetentionDays
        }
        .alert("Empty Trash", isPresented: $showEmptyTrashConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) {
                store.emptyTrash()
            }
        } message: {
            let count = store.trashedItems.count
            let label = count == 1 ? "1 item" : "\(count) items"
            Text("Permanently delete all \(label) in Trash? This action cannot be undone.")
        }
    }
}
