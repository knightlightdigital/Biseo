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
    case trash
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
    var braveSearchConfiguration: BraveSearchConfiguration = BraveSearchSettingsStore.loadConfiguration()
    var unsplashConfiguration: UnsplashConfiguration = UnsplashSettingsStore.loadConfiguration()
    var remindersConfiguration: RemindersConfiguration = RemindersSettingsStore.loadConfiguration()
    let remindersBackend: any RemindersBackend = EventKitRemindersBackend()
    var remindersAuthState: RemindersAuthorizationState = .notDetermined
    var remindersLists: [RemindersList] = []
    var isRemindersSyncing: Bool = false
    var lastRemindersSyncReport: RemindersSyncReport?
    var remindersStatusMessage: String?
    var remindersStatusIsError: Bool = false

    // Apple Mail Plugin State
    var mailConfiguration: MailConfiguration = MailSettingsStore.loadConfiguration()
    let mailBackend: any MailBackend = AppleMailBackend()
    var mailMailboxes: [MailMailbox] = []
    var isLoadingMailboxes: Bool = false
    var isCapturingMail: Bool = false
    var isSyncingWatchedMailbox: Bool = false
    var isTestingMailConnection: Bool = false
    var lastMailCaptureReport: MailCaptureReport?
    var lastWatchedMailboxSyncReport: MailCaptureReport?
    var mailStatusMessage: String?
    var mailStatusIsError: Bool = false

    // Cloud Sync State
    var cloudSyncConfiguration: CloudSyncConfiguration = CloudSyncSettingsStore.loadConfiguration()
    var isCloudSyncing: Bool = false
    var lastCloudSyncReport: CloudSyncReport?
    var cloudSyncStatusMessage: String?
    var cloudSyncStatusIsError: Bool = false
    var showAskAISheet: Bool = false
    var showUnsplashPickerSheet: Bool = false
    var showCommandPalette: Bool = false
    var apiKeyRevision: Int = 0
    var pluginRevision: Int = 0
    let apiKeyStorage: APIKeyStorage = DefaultAPIKeyStorage()
    let pluginSettingsStore: PluginSettingsStore = PluginSettingsStore()
    let pluginManager: BiseoPluginManager = BiseoPluginManager.makeDefault(includeAI: false)
    var pluginEnabledStates: [String: Bool] = [:]
    var customPlugins: [CustomPluginDefinition] = []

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
    @ObservationIgnored
    private var remindersAutoSyncTask: Task<Void, Never>?
    @ObservationIgnored
    private var mailAutoSyncTask: Task<Void, Never>?
    @ObservationIgnored
    private var cloudSyncAutoSyncTask: Task<Void, Never>?
    @ObservationIgnored
    private var trashAutoPurgeTask: Task<Void, Never>?

    init() {
        pluginEnabledStates = pluginSettingsStore.loadEnabledStates()
        customPlugins = pluginSettingsStore.loadCustomPlugins()
        remindersAuthState = remindersBackend.authorizationStatus()
        reloadThemes(vaultRootURL: nil)
        startObservingSystemAppearance()
        syncAllPlugins()
    }

    deinit {
        remindersAutoSyncTask?.cancel()
        mailAutoSyncTask?.cancel()
        cloudSyncAutoSyncTask?.cancel()
        trashAutoPurgeTask?.cancel()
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

    // MARK: - Plugin Lifecycle Management

    /// All optional plugins (built-in optional plugins + user-added custom plugins).
    /// Kept cleanly separated from `CoreBiseoPlugin` core features.
    var optionalPluginManifests: [BiseoPluginManifest] {
        _ = pluginRevision
        return [
            AIBiseoPlugin().manifest,
            BraveSearchBiseoPlugin().manifest,
            UnsplashBiseoPlugin().manifest,
            RemindersBiseoPlugin().manifest,
            MailBiseoPlugin().manifest
        ] + customPlugins.map(\.manifest)
    }

    func isPluginEnabled(_ pluginID: String) -> Bool {
        _ = pluginRevision
        if let explicit = pluginEnabledStates[pluginID] {
            return explicit
        }
        if pluginID == AIBiseoPlugin.pluginID {
            return isAIConfigured
        }
        if pluginID == BraveSearchBiseoPlugin.pluginID {
            return isBraveSearchConfigured
        }
        if pluginID == UnsplashBiseoPlugin.pluginID {
            return isUnsplashConfigured
        }
        if pluginID == RemindersBiseoPlugin.pluginID {
            return remindersAuthState.isAuthorized
        }
        if pluginID == MailBiseoPlugin.pluginID {
            return false
        }
        return true
    }

    func setPluginEnabled(_ enabled: Bool, for pluginID: String) {
        pluginEnabledStates[pluginID] = enabled
        pluginSettingsStore.setPluginEnabled(enabled, for: pluginID)
        syncAllPlugins()
    }

    func syncAllPlugins() {
        // 1. Biseo AI Plugin
        if isAIPluginActive {
            pluginManager.register(AIBiseoPlugin())
        } else {
            pluginManager.unregister(pluginID: AIBiseoPlugin.pluginID)
            showAskAISheet = false
        }

        // 2. Brave Search Plugin
        if isPluginEnabled(BraveSearchBiseoPlugin.pluginID) {
            let storage = apiKeyStorage
            let bravePlugin = BraveSearchBiseoPlugin(
                client: BraveSearchClient(keyStorage: storage),
                configurationProvider: { BraveSearchSettingsStore.loadConfiguration() }
            )
            pluginManager.register(bravePlugin)
        } else {
            pluginManager.unregister(pluginID: BraveSearchBiseoPlugin.pluginID)
        }

        // 3. Unsplash Plugin
        if isPluginEnabled(UnsplashBiseoPlugin.pluginID) {
            let storage = apiKeyStorage
            let unsplashPlugin = UnsplashBiseoPlugin(
                client: UnsplashClient(keyStorage: storage),
                configurationProvider: { UnsplashSettingsStore.loadConfiguration() }
            )
            pluginManager.register(unsplashPlugin)
        } else {
            pluginManager.unregister(pluginID: UnsplashBiseoPlugin.pluginID)
            showUnsplashPickerSheet = false
        }

        // 4. Apple Reminders Plugin
        if isPluginEnabled(RemindersBiseoPlugin.pluginID) {
            let backend = remindersBackend
            let remindersPlugin = RemindersBiseoPlugin(
                backend: backend,
                configurationProvider: { RemindersSettingsStore.loadConfiguration() }
            )
            pluginManager.register(remindersPlugin)
        } else {
            pluginManager.unregister(pluginID: RemindersBiseoPlugin.pluginID)
            remindersAutoSyncTask?.cancel()
            remindersAutoSyncTask = nil
        }

        // 5. Apple Mail Plugin
        if isPluginEnabled(MailBiseoPlugin.pluginID) {
            let backend = mailBackend
            let mailPlugin = MailBiseoPlugin(
                backend: backend,
                configurationProvider: { MailSettingsStore.loadConfiguration() }
            )
            pluginManager.register(mailPlugin)
        } else {
            pluginManager.unregister(pluginID: MailBiseoPlugin.pluginID)
            mailAutoSyncTask?.cancel()
            mailAutoSyncTask = nil
        }

        // 6. User-added Custom Plugins
        for custom in customPlugins {
            if isPluginEnabled(custom.id) {
                pluginManager.register(CustomBiseoPlugin(definition: custom))
            } else {
                pluginManager.unregister(pluginID: custom.id)
            }
        }

        pluginRevision += 1
    }

    func addCustomPlugin(_ definition: CustomPluginDefinition) throws {
        var updated = customPlugins
        updated.removeAll { $0.id == definition.id }
        updated.append(definition)
        try pluginSettingsStore.saveCustomPlugins(updated)
        customPlugins = updated
        pluginEnabledStates[definition.id] = true
        pluginSettingsStore.setPluginEnabled(true, for: definition.id)
        syncAllPlugins()
    }

    func updateCustomPlugin(_ definition: CustomPluginDefinition) throws {
        var updated = customPlugins
        if let idx = updated.firstIndex(where: { $0.id == definition.id }) {
            updated[idx] = definition
        } else {
            updated.append(definition)
        }
        try pluginSettingsStore.saveCustomPlugins(updated)
        customPlugins = updated
        syncAllPlugins()
    }

    func importCustomPlugin(from url: URL) throws -> CustomPluginDefinition {
        let imported = try pluginSettingsStore.importCustomPlugin(from: url)
        customPlugins = pluginSettingsStore.loadCustomPlugins()
        pluginEnabledStates = pluginSettingsStore.loadEnabledStates()
        syncAllPlugins()
        return imported
    }

    func removeCustomPlugin(id: String) throws {
        pluginManager.unregister(pluginID: id)
        var updated = customPlugins
        updated.removeAll { $0.id == id }
        try pluginSettingsStore.saveCustomPlugins(updated)
        customPlugins = updated
        pluginEnabledStates.removeValue(forKey: id)
        pluginSettingsStore.removeEnabledState(for: id)
        try? apiKeyStorage.deleteAPIKey(for: PluginSettingsStore.keychainAccount(forCustomPluginID: id))
        syncAllPlugins()
    }

    func loadCustomPluginAPIKey(for pluginID: String) -> String? {
        try? apiKeyStorage.loadAPIKey(for: PluginSettingsStore.keychainAccount(forCustomPluginID: pluginID))
    }

    func hasCustomPluginAPIKey(for pluginID: String) -> Bool {
        _ = apiKeyRevision
        guard let key = loadCustomPluginAPIKey(for: pluginID) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveCustomPluginAPIKey(_ key: String, for pluginID: String) throws {
        try apiKeyStorage.saveAPIKey(key, for: PluginSettingsStore.keychainAccount(forCustomPluginID: pluginID))
        apiKeyRevision += 1
    }

    func deleteCustomPluginAPIKey(for pluginID: String) throws {
        try apiKeyStorage.deleteAPIKey(for: PluginSettingsStore.keychainAccount(forCustomPluginID: pluginID))
        apiKeyRevision += 1
    }

    // MARK: - AI Plugin Configuration

    var isAIConfigured: Bool {
        _ = apiKeyRevision
        return aiConfiguration.isConfigured(using: apiKeyStorage)
    }

    var isAIPluginActive: Bool {
        isPluginEnabled(AIBiseoPlugin.pluginID) && isAIConfigured
    }

    func syncAIPluginRegistration() {
        syncAllPlugins()
    }

    func saveAIConfiguration() {
        AIAgentSettingsStore.saveConfiguration(aiConfiguration)
        syncAllPlugins()
    }

    // MARK: - Brave Search Plugin Configuration

    var isBraveSearchConfigured: Bool {
        _ = apiKeyRevision
        return braveSearchConfiguration.isConfigured(using: apiKeyStorage)
    }

    var isBraveSearchPluginActive: Bool {
        isPluginEnabled(BraveSearchBiseoPlugin.pluginID) && isBraveSearchConfigured
    }

    func saveBraveSearchConfiguration() {
        BraveSearchSettingsStore.saveConfiguration(braveSearchConfiguration)
        syncAllPlugins()
    }

    func loadBraveSearchAPIKey() -> String? {
        try? apiKeyStorage.loadAPIKey(for: BraveSearchSettingsStore.apiKeyAccount)
    }

    func hasBraveSearchAPIKey() -> Bool {
        _ = apiKeyRevision
        guard let key = loadBraveSearchAPIKey() else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveBraveSearchAPIKey(_ key: String) throws {
        try apiKeyStorage.saveAPIKey(key, for: BraveSearchSettingsStore.apiKeyAccount)
        apiKeyRevision += 1
        let nonEmpty = !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if nonEmpty && pluginEnabledStates[BraveSearchBiseoPlugin.pluginID] == nil {
            pluginEnabledStates[BraveSearchBiseoPlugin.pluginID] = true
            pluginSettingsStore.setPluginEnabled(true, for: BraveSearchBiseoPlugin.pluginID)
        }
        syncAllPlugins()
    }

    func deleteBraveSearchAPIKey() throws {
        try apiKeyStorage.deleteAPIKey(for: BraveSearchSettingsStore.apiKeyAccount)
        apiKeyRevision += 1
        syncAllPlugins()
    }

    // MARK: - Unsplash Plugin Configuration

    var isUnsplashConfigured: Bool {
        _ = apiKeyRevision
        return unsplashConfiguration.isConfigured(using: apiKeyStorage)
    }

    var isUnsplashPluginActive: Bool {
        isPluginEnabled(UnsplashBiseoPlugin.pluginID) && isUnsplashConfigured
    }

    func saveUnsplashConfiguration() {
        UnsplashSettingsStore.saveConfiguration(unsplashConfiguration)
        syncAllPlugins()
    }

    func loadUnsplashAccessKey() -> String? {
        try? apiKeyStorage.loadAPIKey(for: UnsplashSettingsStore.apiKeyAccount)
    }

    func hasUnsplashAccessKey() -> Bool {
        _ = apiKeyRevision
        guard let key = loadUnsplashAccessKey() else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveUnsplashAccessKey(_ key: String) throws {
        try apiKeyStorage.saveAPIKey(key, for: UnsplashSettingsStore.apiKeyAccount)
        apiKeyRevision += 1
        let nonEmpty = !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if nonEmpty && pluginEnabledStates[UnsplashBiseoPlugin.pluginID] == nil {
            pluginEnabledStates[UnsplashBiseoPlugin.pluginID] = true
            pluginSettingsStore.setPluginEnabled(true, for: UnsplashBiseoPlugin.pluginID)
        }
        syncAllPlugins()
    }

    func deleteUnsplashAccessKey() throws {
        try apiKeyStorage.deleteAPIKey(for: UnsplashSettingsStore.apiKeyAccount)
        apiKeyRevision += 1
        syncAllPlugins()
    }

    // MARK: - Apple Reminders Plugin Configuration & Sync

    var isRemindersPluginEnabled: Bool {
        isPluginEnabled(RemindersBiseoPlugin.pluginID)
    }

    var isRemindersPluginActive: Bool {
        isRemindersPluginEnabled && remindersAuthState.isAuthorized
    }

    func saveRemindersConfiguration(vaultStore: VaultStore? = nil) {
        RemindersSettingsStore.saveConfiguration(remindersConfiguration)
        syncAllPlugins()
        if let vaultStore {
            configureRemindersAutoSync(using: vaultStore)
        }
    }

    // MARK: - Apple Mail Plugin Configuration & Capture

    var isMailPluginEnabled: Bool {
        isPluginEnabled(MailBiseoPlugin.pluginID)
    }

    func saveMailConfiguration(vaultStore: VaultStore? = nil) {
        MailSettingsStore.saveConfiguration(mailConfiguration)
        syncAllPlugins()
        if let vaultStore {
            configureMailAutoSync(using: vaultStore)
        }
    }

    func refreshMailboxes() {
        guard !isLoadingMailboxes else { return }
        isLoadingMailboxes = true
        let backend = mailBackend
        Task { @MainActor in
            do {
                let boxes = try await backend.fetchMailboxes()
                self.mailMailboxes = boxes
                self.isLoadingMailboxes = false
            } catch {
                self.mailStatusMessage = error.localizedDescription
                self.mailStatusIsError = true
                self.isLoadingMailboxes = false
            }
        }
    }

    func syncWatchedMailbox(using store: VaultStore, silentIfNoChanges: Bool = false) {
        guard !isSyncingWatchedMailbox, !store.isLocked else { return }
        guard mailConfiguration.hasWatchedMailbox else {
            if !silentIfNoChanges {
                let msg = MailPluginError.watchedMailboxNotConfigured.localizedDescription
                mailStatusMessage = msg
                mailStatusIsError = true
                commandErrorMessage = msg
            }
            return
        }

        isSyncingWatchedMailbox = true
        if !silentIfNoChanges {
            mailStatusMessage = nil
            mailStatusIsError = false
        }

        let engine = MailCaptureEngine(backend: mailBackend)
        let config = mailConfiguration

        Task { @MainActor in
            do {
                let report = try await engine.syncWatchedMailbox(into: store, configuration: config)
                self.lastWatchedMailboxSyncReport = report
                let hasNewNotes = !report.capturedNotePaths.isEmpty

                if hasNewNotes {
                    self.mailStatusMessage = report.summaryText
                    self.mailStatusIsError = false
                    self.commandStatusMessage = report.summaryText
                    if !silentIfNoChanges, config.openCapturedNote, let pathToOpen = report.primaryNotePath {
                        self.openNote(at: pathToOpen)
                    }
                } else if !silentIfNoChanges {
                    let upToDate = "Watched folder \"\(config.resolvedWatchedMailboxName)\" is up to date."
                    self.mailStatusMessage = upToDate
                    self.mailStatusIsError = false
                    self.commandStatusMessage = upToDate
                }
                self.isSyncingWatchedMailbox = false
            } catch {
                if !silentIfNoChanges {
                    self.mailStatusMessage = error.localizedDescription
                    self.mailStatusIsError = true
                    self.commandErrorMessage = error.localizedDescription
                }
                self.isSyncingWatchedMailbox = false
            }
        }
    }

    func configureMailAutoSync(using store: VaultStore) {
        mailAutoSyncTask?.cancel()
        mailAutoSyncTask = nil

        guard isMailPluginEnabled,
              mailConfiguration.watchedMailboxAutoSyncEnabled,
              mailConfiguration.hasWatchedMailbox else {
            return
        }

        let intervalSeconds = UInt64(mailConfiguration.clampedWatchedSyncIntervalMinutes) * 60
        mailAutoSyncTask = Task { @MainActor [weak self, weak store] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self, let store else { break }
                guard self.isMailPluginEnabled,
                      self.mailConfiguration.watchedMailboxAutoSyncEnabled,
                      self.mailConfiguration.hasWatchedMailbox,
                      !store.isLocked else {
                    break
                }
                self.syncWatchedMailbox(using: store, silentIfNoChanges: true)
            }
        }
    }

    func testMailConnection() {
        guard !isTestingMailConnection else { return }
        isTestingMailConnection = true
        mailStatusMessage = nil
        mailStatusIsError = false

        let backend = mailBackend
        Task { @MainActor in
            do {
                let status = try await backend.checkConnection()
                if self.pluginEnabledStates[MailBiseoPlugin.pluginID] == nil {
                    self.pluginEnabledStates[MailBiseoPlugin.pluginID] = true
                    self.pluginSettingsStore.setPluginEnabled(true, for: MailBiseoPlugin.pluginID)
                    self.syncAllPlugins()
                }
                self.mailStatusMessage = status
                self.mailStatusIsError = false
                self.isTestingMailConnection = false
            } catch {
                self.mailStatusMessage = error.localizedDescription
                self.mailStatusIsError = true
                self.isTestingMailConnection = false
            }
        }
    }

    func captureSelectedEmails(using store: VaultStore) {
        guard !isCapturingMail else { return }
        isCapturingMail = true
        mailStatusMessage = nil
        mailStatusIsError = false

        let engine = MailCaptureEngine(backend: mailBackend)
        let config = mailConfiguration

        Task { @MainActor in
            do {
                let report = try await engine.captureSelectedEmails(into: store, configuration: config)
                if self.pluginEnabledStates[MailBiseoPlugin.pluginID] == nil {
                    self.pluginEnabledStates[MailBiseoPlugin.pluginID] = true
                    self.pluginSettingsStore.setPluginEnabled(true, for: MailBiseoPlugin.pluginID)
                    self.syncAllPlugins()
                }
                self.lastMailCaptureReport = report
                self.mailStatusMessage = report.summaryText
                self.mailStatusIsError = false
                self.commandStatusMessage = report.summaryText
                if config.openCapturedNote, let pathToOpen = report.primaryNotePath {
                    self.openNote(at: pathToOpen)
                }
                self.isCapturingMail = false
            } catch {
                self.mailStatusMessage = error.localizedDescription
                self.mailStatusIsError = true
                self.commandErrorMessage = error.localizedDescription
                self.isCapturingMail = false
            }
        }
    }

    func refreshRemindersAuthorizationAndLists() {
        remindersAuthState = remindersBackend.authorizationStatus()
        guard remindersAuthState.isAuthorized else {
            remindersLists = []
            return
        }
        let backend = remindersBackend
        Task {
            do {
                let lists = try await backend.fetchLists()
                await MainActor.run {
                    self.remindersLists = lists
                }
            } catch {
                await MainActor.run {
                    self.remindersStatusMessage = error.localizedDescription
                    self.remindersStatusIsError = true
                }
            }
        }
    }

    func requestRemindersAccess() async {
        let backend = remindersBackend
        do {
            let granted = try await backend.requestAccess()
            remindersAuthState = backend.authorizationStatus()
            if granted {
                if pluginEnabledStates[RemindersBiseoPlugin.pluginID] == nil {
                    pluginEnabledStates[RemindersBiseoPlugin.pluginID] = true
                    pluginSettingsStore.setPluginEnabled(true, for: RemindersBiseoPlugin.pluginID)
                }
                remindersLists = (try? await backend.fetchLists()) ?? []
                remindersStatusMessage = "Connected to macOS Reminders.app."
                remindersStatusIsError = false
                syncAllPlugins()
            } else {
                remindersStatusMessage = RemindersPluginError.accessNotGranted.localizedDescription
                remindersStatusIsError = true
            }
        } catch {
            remindersAuthState = backend.authorizationStatus()
            remindersStatusMessage = error.localizedDescription
            remindersStatusIsError = true
        }
    }

    func syncReminders(using store: VaultStore) {
        guard !isRemindersSyncing else { return }
        isRemindersSyncing = true
        remindersStatusMessage = nil
        remindersStatusIsError = false

        let engine = RemindersSyncEngine(backend: remindersBackend)
        let config = remindersConfiguration

        Task { @MainActor in
            do {
                let report = try await engine.sync(vaultStore: store, configuration: config)
                self.remindersAuthState = self.remindersBackend.authorizationStatus()
                if self.remindersLists.isEmpty && self.remindersAuthState.isAuthorized {
                    self.remindersLists = (try? await self.remindersBackend.fetchLists()) ?? []
                }
                self.lastRemindersSyncReport = report
                self.remindersStatusMessage = report.summaryText
                self.remindersStatusIsError = false
                self.commandStatusMessage = report.summaryText
                self.isRemindersSyncing = false
            } catch {
                self.remindersAuthState = self.remindersBackend.authorizationStatus()
                self.remindersStatusMessage = error.localizedDescription
                self.remindersStatusIsError = true
                self.commandErrorMessage = error.localizedDescription
                self.isRemindersSyncing = false
            }
        }
    }

    func configureRemindersAutoSync(using store: VaultStore) {
        remindersAutoSyncTask?.cancel()
        remindersAutoSyncTask = nil

        guard isRemindersPluginEnabled,
              remindersConfiguration.autoSyncEnabled,
              remindersAuthState.isAuthorized else {
            return
        }

        let intervalSeconds = UInt64(remindersConfiguration.clampedAutoSyncIntervalMinutes) * 60
        remindersAutoSyncTask = Task { @MainActor [weak self, weak store] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self, let store else { break }
                guard self.isRemindersPluginEnabled,
                      self.remindersConfiguration.autoSyncEnabled,
                      self.remindersAuthState.isAuthorized else {
                    break
                }
                self.syncReminders(using: store)
            }
        }
    }

    // MARK: - Cloud Sync

    func saveCloudSyncConfiguration(_ configuration: CloudSyncConfiguration, using store: VaultStore) {
        cloudSyncConfiguration = configuration
        CloudSyncSettingsStore.saveConfiguration(configuration)
        configureCloudAutoSync(using: store)
    }

    func loadCloudSyncSecret(for key: CloudSyncSecretKey) -> String? {
        try? apiKeyStorage.loadAPIKey(for: key.rawValue)
    }

    func hasCloudSyncSecret(for key: CloudSyncSecretKey) -> Bool {
        _ = apiKeyRevision
        guard let value = loadCloudSyncSecret(for: key) else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveCloudSyncSecret(_ secret: String, for key: CloudSyncSecretKey) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try apiKeyStorage.deleteAPIKey(for: key.rawValue)
        } else {
            try apiKeyStorage.saveAPIKey(trimmed, for: key.rawValue)
        }
        apiKeyRevision += 1
    }

    func deleteCloudSyncSecret(for key: CloudSyncSecretKey) throws {
        try apiKeyStorage.deleteAPIKey(for: key.rawValue)
        apiKeyRevision += 1
    }

    func testCloudSyncConnection(vaultRootURL: URL) async -> Result<String, Error> {
        let config = cloudSyncConfiguration
        let storage = apiKeyStorage
        do {
            let provider = try CloudSyncProviderFactory.makeProvider(
                configuration: config,
                vaultRootURL: vaultRootURL,
                keyStorage: storage
            )
            try await provider.testConnection()
            return .success("Connected to \(config.provider.displayName) successfully.")
        } catch {
            return .failure(error)
        }
    }

    func syncCloudVault(using store: VaultStore) {
        guard !isCloudSyncing else { return }
        let config = cloudSyncConfiguration
        guard config.isEnabled else {
            cloudSyncStatusMessage = "Cloud sync is disabled."
            cloudSyncStatusIsError = false
            return
        }

        isCloudSyncing = true
        cloudSyncStatusMessage = "Syncing with \(config.provider.displayName)..."
        cloudSyncStatusIsError = false

        let vaultRoot = store.vaultRootURL
        let storage = apiKeyStorage
        let policy = config.conflictPolicy

        Task { @MainActor in
            do {
                let provider = try CloudSyncProviderFactory.makeProvider(
                    configuration: config,
                    vaultRootURL: vaultRoot,
                    keyStorage: storage
                )
                let engine = CloudSyncEngine(vaultRootURL: vaultRoot, provider: provider)
                let report = try await engine.sync(conflictPolicy: policy)
                if report.hasChanges {
                    store.reloadAfterExternalSync()
                    self.reloadThemes(vaultRootURL: store.vaultRootURL)
                    if let currentNote = self.selectedNotePath, store.note(at: currentNote) == nil {
                        self.selectedNotePath = store.notes.first?.relativePath
                    }
                }
                self.lastCloudSyncReport = report
                self.cloudSyncStatusMessage = report.summaryText
                self.cloudSyncStatusIsError = false
                self.commandStatusMessage = report.summaryText
                self.isCloudSyncing = false
            } catch {
                self.cloudSyncStatusMessage = error.localizedDescription
                self.cloudSyncStatusIsError = true
                self.commandErrorMessage = error.localizedDescription
                self.isCloudSyncing = false
            }
        }
    }

    func configureCloudAutoSync(using store: VaultStore, triggerInitialSyncIfEnabled: Bool = false) {
        cloudSyncAutoSyncTask?.cancel()
        cloudSyncAutoSyncTask = nil

        guard cloudSyncConfiguration.isEnabled, cloudSyncConfiguration.isConfigured else {
            return
        }

        if triggerInitialSyncIfEnabled && cloudSyncConfiguration.syncOnLaunch {
            syncCloudVault(using: store)
        }

        guard cloudSyncConfiguration.autoSyncEnabled else { return }

        let intervalSeconds = UInt64(cloudSyncConfiguration.clampedAutoSyncIntervalMinutes) * 60
        cloudSyncAutoSyncTask = Task { @MainActor [weak self, weak store] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self, let store else { break }
                guard self.cloudSyncConfiguration.isEnabled,
                      self.cloudSyncConfiguration.autoSyncEnabled,
                      self.cloudSyncConfiguration.isConfigured else {
                    break
                }
                self.syncCloudVault(using: store)
            }
        }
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
        case .tasks, .files, .trash:
            sidebarSelection = .allNotes
        default:
            break
        }
    }

    func configureTrashAutoPurge(using store: VaultStore) {
        trashAutoPurgeTask?.cancel()
        trashAutoPurgeTask = nil

        store.purgeExpiredTrashItems()

        trashAutoPurgeTask = Task { @MainActor [weak store] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
                guard !Task.isCancelled, let store else { break }
                if !store.isLocked {
                    store.purgeExpiredTrashItems()
                }
            }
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
