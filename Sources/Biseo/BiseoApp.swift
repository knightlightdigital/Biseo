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
                    }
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

    var body: some View {
        TabView {
            vaultSettingsTab
                .tabItem {
                    Label("Vault & Editor", systemImage: "folder.badge.gearshape")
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

            VaultEncryptionSettingsSection()

            Section("Upcoming Extensions (Architecture Ready)") {
                LabeledContent("Cloud Storage Sync") {
                    Text("Planned")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Email Integration") {
                    Text("Planned")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
