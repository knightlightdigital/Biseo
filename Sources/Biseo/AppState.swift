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
    let pluginManager: BiseoPluginManager = BiseoPluginManager.makeDefault(includeAI: false)

    /// Callbacks bound by the currently active `NoteEditorWorkspace` so palette commands
    /// can insert generated Markdown or images directly at the cursor.
    var activeEditorInsertMarkdown: ((String) -> Void)?
    var activeEditorInsertImage: ((String, String) -> Void)?
    var commandStatusMessage: String?
    var commandErrorMessage: String?

    // CSS Theme State
    var availableThemes: [BiseoTheme] = ThemeLibrary.loadAllThemes()
    var themeFamilies: [BiseoThemeFamily] = ThemeLibrary.groupThemes(ThemeLibrary.loadAllThemes())
    var activeTheme: BiseoTheme = .defaultHanji
    var followSystemAppearance: Bool = UserDefaults.standard.bool(forKey: ThemeLibrary.followSystemAppearanceDefaultsKey)
    var systemAppearance: ThemeAppearance = AppState.detectSystemAppearance()
    var preferredLightVariants: [String: String] = (UserDefaults.standard.dictionary(forKey: ThemeLibrary.preferredLightVariantsDefaultsKey) as? [String: String]) ?? [:]
    var preferredDarkVariants: [String: String] = (UserDefaults.standard.dictionary(forKey: ThemeLibrary.preferredDarkVariantsDefaultsKey) as? [String: String]) ?? [:]

    @ObservationIgnored
    private nonisolated(unsafe) var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored
    private nonisolated(unsafe) var distributedAppearanceObserver: NSObjectProtocol?

    init() {
        reloadThemes(vaultRootURL: nil)
        startObservingSystemAppearance()
        syncAIPluginRegistration()
    }

    deinit {
        appearanceObservation?.invalidate()
        if let observer = distributedAppearanceObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    var activeThemeFamily: BiseoThemeFamily {
        themeFamilies.first(where: { family in
            family.themes.contains(where: { $0.id == activeTheme.id })
        }) ?? themeFamilies.first ?? BiseoThemeFamily(
            id: "biseo",
            name: "Biseo",
            author: "Biseo",
            isBuiltIn: true,
            themes: [.defaultHanji]
        )
    }

    var isFollowingSystemAppearance: Bool {
        followSystemAppearance && activeThemeFamily.supportsLightAndDark
    }

    func reloadThemes(vaultRootURL: URL?) {
        let loaded = ThemeLibrary.loadAllThemes(vaultRootURL: vaultRootURL)
        availableThemes = loaded
        themeFamilies = ThemeLibrary.groupThemes(loaded)
        systemAppearance = Self.detectSystemAppearance()

        let savedID = UserDefaults.standard.string(forKey: ThemeLibrary.activeThemeDefaultsKey) ?? BiseoTheme.defaultHanji.id
        let savedTheme = loaded.first(where: { $0.id == savedID }) ?? loaded.first ?? .defaultHanji

        if followSystemAppearance,
           let family = themeFamilies.first(where: { $0.themes.contains(where: { $0.id == savedTheme.id }) }),
           family.supportsLightAndDark {
            activeTheme = resolvedTheme(for: family, appearance: systemAppearance)
            UserDefaults.standard.set(activeTheme.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
        } else {
            activeTheme = savedTheme
        }

        // Attach KVO observer once NSApp is initialized (e.g. from onAppear)
        if appearanceObservation == nil, let app = NSApp {
            appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshSystemAppearance()
                }
            }
        }
    }

    func selectTheme(_ theme: BiseoTheme, disableFollowSystem: Bool = true) {
        if disableFollowSystem {
            followSystemAppearance = false
            UserDefaults.standard.set(false, forKey: ThemeLibrary.followSystemAppearanceDefaultsKey)
        }
        recordPreferredVariant(theme)
        activeTheme = theme
        UserDefaults.standard.set(theme.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
    }

    func selectThemeFamily(_ family: BiseoThemeFamily) {
        if followSystemAppearance && family.supportsLightAndDark {
            let resolved = resolvedTheme(for: family, appearance: systemAppearance)
            activeTheme = resolved
            UserDefaults.standard.set(resolved.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
        } else {
            let resolved = previewTheme(for: family)
            activeTheme = resolved
            UserDefaults.standard.set(resolved.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
        }
    }

    func setFollowSystemAppearance(_ enabled: Bool, for family: BiseoThemeFamily? = nil) {
        let targetFamily = family ?? activeThemeFamily
        guard targetFamily.supportsLightAndDark || !enabled else { return }

        followSystemAppearance = enabled
        UserDefaults.standard.set(enabled, forKey: ThemeLibrary.followSystemAppearanceDefaultsKey)

        if enabled {
            systemAppearance = Self.detectSystemAppearance()
            let resolved = resolvedTheme(for: targetFamily, appearance: systemAppearance)
            activeTheme = resolved
            UserDefaults.standard.set(resolved.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
        }
    }

    func previewTheme(for family: BiseoThemeFamily) -> BiseoTheme {
        if family.themes.contains(where: { $0.id == activeTheme.id }) {
            return activeTheme
        }
        let targetAppearance = (followSystemAppearance && family.supportsLightAndDark)
            ? systemAppearance
            : activeTheme.appearance
        return resolvedTheme(for: family, appearance: targetAppearance)
    }

    func resolvedTheme(for family: BiseoThemeFamily, appearance: ThemeAppearance) -> BiseoTheme {
        family.resolvedTheme(
            for: appearance,
            preferredLightID: preferredLightVariants[family.id],
            preferredDarkID: preferredDarkVariants[family.id]
        )
    }

    private func recordPreferredVariant(_ theme: BiseoTheme) {
        guard let family = themeFamilies.first(where: { $0.themes.contains(where: { $0.id == theme.id }) }) else {
            return
        }
        switch theme.appearance {
        case .light:
            preferredLightVariants[family.id] = theme.id
            UserDefaults.standard.set(preferredLightVariants, forKey: ThemeLibrary.preferredLightVariantsDefaultsKey)
        case .dark:
            preferredDarkVariants[family.id] = theme.id
            UserDefaults.standard.set(preferredDarkVariants, forKey: ThemeLibrary.preferredDarkVariantsDefaultsKey)
        }
    }

    private func startObservingSystemAppearance() {
        distributedAppearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSystemAppearance()
            }
        }

        if let app = NSApp {
            appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshSystemAppearance()
                }
            }
        }
    }

    func refreshSystemAppearance() {
        let detected = Self.detectSystemAppearance()
        guard detected != systemAppearance else { return }
        systemAppearance = detected

        if followSystemAppearance && activeThemeFamily.supportsLightAndDark {
            let resolved = resolvedTheme(for: activeThemeFamily, appearance: detected)
            if resolved.id != activeTheme.id {
                activeTheme = resolved
                UserDefaults.standard.set(resolved.id, forKey: ThemeLibrary.activeThemeDefaultsKey)
            }
        }
    }

    private static func detectSystemAppearance() -> ThemeAppearance {
        if let app = NSApp, app.appearance == nil {
            let match = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? .dark : .light
        }
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        return style?.caseInsensitiveCompare("Dark") == .orderedSame ? .dark : .light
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

    var isAIConfigured: Bool {
        _ = apiKeyRevision
        return aiConfiguration.isConfigured(using: apiKeyStorage)
    }

    func syncAIPluginRegistration() {
        if isAIConfigured {
            pluginManager.register(AIBiseoPlugin())
        } else {
            pluginManager.unregister(pluginID: AIBiseoPlugin.pluginID)
            showAskAISheet = false
        }
    }

    func saveAIConfiguration() {
        AIAgentSettingsStore.saveConfiguration(aiConfiguration)
        syncAIPluginRegistration()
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
        syncAIPluginRegistration()
    }

    func deleteAPIKey(for preset: AIProviderPreset) throws {
        let account = AIAgentSettingsStore.keychainAccount(for: preset)
        try apiKeyStorage.deleteAPIKey(for: account)
        apiKeyRevision += 1
        syncAIPluginRegistration()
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
