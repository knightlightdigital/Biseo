import AppKit
import BiseoCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSelection: Hashable {
    case allNotes
    case noteFolder(String)
    case tasks
    case files
    case tag(String)
}

@MainActor
@Observable
final class AppState {
    var sidebarSelection: SidebarSelection = .allNotes
    var selectedNotePath: String?
    var selectedStoredFilePath: String?
    var searchQuery: String = ""
    var editorMode: NoteEditorMode = .easy
    var showProSplitPreview: Bool = false
    var showInspector: Bool = true
    var importAlertMessage: String?
    var aiConfiguration: AIAgentConfiguration = AIAgentSettingsStore.loadConfiguration()
    var showAskAISheet: Bool = false
    var showCommandPalette: Bool = false
    var apiKeyRevision: Int = 0
    let apiKeyStorage: APIKeyStorage = DefaultAPIKeyStorage()
    let pluginManager: BiseoPluginManager = BiseoPluginManager.makeDefault()

    /// Callbacks bound by the currently active `NoteEditorWorkspace` so palette commands
    /// can insert generated Markdown or images directly at the cursor.
    var activeEditorInsertMarkdown: ((String) -> Void)?
    var activeEditorInsertImage: ((String, String) -> Void)?
    var commandStatusMessage: String?
    var commandErrorMessage: String?

    // CSS Theme State
    var availableThemes: [BiseoTheme] = ThemeLibrary.loadAllThemes()
    var activeTheme: BiseoTheme = .defaultHanji

    init() {
        reloadThemes(vaultRootURL: nil)
    }

    func reloadThemes(vaultRootURL: URL?) {
        let loaded = ThemeLibrary.loadAllThemes(vaultRootURL: vaultRootURL)
        availableThemes = loaded
        let savedID = UserDefaults.standard.string(forKey: ThemeLibrary.activeThemeDefaultsKey) ?? BiseoTheme.defaultHanji.id
        activeTheme = loaded.first(where: { $0.id == savedID }) ?? loaded.first ?? .defaultHanji
    }

    func selectTheme(_ theme: BiseoTheme) {
        activeTheme = theme
        UserDefaults.standard.set(theme.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
    }

    func importCSSTheme(vaultRootURL: URL?) {
        let panel = NSOpenPanel()
        panel.title = "Import CSS Color Scheme"
        panel.message = "Choose a Biseo .css color scheme file."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "css") ?? .plainText]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let imported = try? ThemeLibrary.importThemeCSS(from: url) {
            reloadThemes(vaultRootURL: vaultRootURL)
            selectTheme(imported)
        }
    }

    func saveAIConfiguration() {
        AIAgentSettingsStore.saveConfiguration(aiConfiguration)
    }

    func loadAPIKey(for preset: AIProviderPreset) -> String? {
        let account = AIAgentSettingsStore.keychainAccount(for: preset)
        return try? apiKeyStorage.loadAPIKey(for: account)
    }

    func hasAPIKey(for preset: AIProviderPreset) -> Bool {
        _ = apiKeyRevision
        guard let key = loadAPIKey(for: preset) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveAPIKey(_ key: String, for preset: AIProviderPreset) throws {
        let account = AIAgentSettingsStore.keychainAccount(for: preset)
        try apiKeyStorage.saveAPIKey(key, for: account)
        apiKeyRevision += 1
    }

    func deleteAPIKey(for preset: AIProviderPreset) throws {
        let account = AIAgentSettingsStore.keychainAccount(for: preset)
        try apiKeyStorage.deleteAPIKey(for: account)
        apiKeyRevision += 1
    }

    func loadMediaAPIKey(for capability: AIMediaCapability) -> String? {
        let account = AIAgentSettingsStore.mediaKeychainAccount(for: capability)
        return try? apiKeyStorage.loadAPIKey(for: account)
    }

    func hasMediaAPIKey(for capability: AIMediaCapability) -> Bool {
        _ = apiKeyRevision
        guard let key = loadMediaAPIKey(for: capability) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveMediaAPIKey(_ key: String, for capability: AIMediaCapability) throws {
        let account = AIAgentSettingsStore.mediaKeychainAccount(for: capability)
        try apiKeyStorage.saveAPIKey(key, for: account)
        apiKeyRevision += 1
    }

    func deleteMediaAPIKey(for capability: AIMediaCapability) throws {
        let account = AIAgentSettingsStore.mediaKeychainAccount(for: capability)
        try apiKeyStorage.deleteAPIKey(for: account)
        apiKeyRevision += 1
    }

    var activeNoteFolder: String {
        if case .noteFolder(let folder) = sidebarSelection {
            return folder
        }
        return ""
    }

    func openNote(at relativePath: String) {
        selectedNotePath = relativePath
        switch sidebarSelection {
        case .tasks, .files:
            sidebarSelection = .allNotes
        default:
            break
        }
    }

    func openOrCreateWikiLink(_ target: String, using store: VaultStore) {
        let defaultFolder: String
        if let currentPath = selectedNotePath,
           let current = store.note(at: currentPath) {
            defaultFolder = current.folderPath
        } else {
            defaultFolder = activeNoteFolder
        }
        if let note = store.openOrCreateLinkedNote(target: target, defaultFolder: defaultFolder) {
            openNote(at: note.relativePath)
        }
    }

    func triggerMarkdownImport(using store: VaultStore) {
        let panel = NSOpenPanel()
        panel.title = "Import Markdown Notes or Folder"
        panel.message = "Select Markdown files or a folder of notes. Folder structure, tags, and local images will be preserved."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "md") ?? .plainText,
            .folder
        ]

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        if let summary = store.importMarkdown(from: panel.urls, intoFolder: activeNoteFolder) {
            if let first = summary.importedNotePaths.first {
                openNote(at: first)
            }
            importAlertMessage = "Imported \(summary.importedNotesCount) note(s) and \(summary.importedAttachmentsCount) image attachment(s)."
        }
    }

    func triggerFileVaultImport(using store: VaultStore, subfolder: String = "") {
        let panel = NSOpenPanel()
        panel.title = "Import Files into Biseo Storage"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        store.importStoredFiles(from: panel.urls, intoSubfolder: subfolder)
        sidebarSelection = .files
    }

    func chooseVaultFolder(using store: VaultStore) {
        let panel = NSOpenPanel()
        panel.title = "Choose Vault Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.switchVault(to: url)
        selectedNotePath = store.notes.first?.relativePath
        selectedStoredFilePath = nil
    }
}
