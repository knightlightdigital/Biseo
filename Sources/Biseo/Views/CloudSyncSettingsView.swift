import AppKit
import BiseoCore
import SwiftUI

/// Settings tab for configuring and triggering multi-provider Cloud Sync
/// (iCloud Drive / Folder, S3-Compatible, and WebDAV).
struct CloudSyncSettingsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var draftConfig: CloudSyncConfiguration = CloudSyncConfiguration()
    @State private var s3AccessKeyID: String = ""
    @State private var s3SecretAccessKey: String = ""
    @State private var webdavPassword: String = ""
    @State private var isTestingConnection = false
    @State private var testStatusMessage: String?
    @State private var testStatusIsError = false
    @State private var hasLoaded = false

    private let syncIntervalOptions = [1, 2, 5, 10, 15, 30, 60]

    var body: some View {
        Form {
            Section("Cloud Sync") {
                Toggle("Enable Cloud Sync", isOn: $draftConfig.isEnabled)
                    .onChange(of: draftConfig.isEnabled) { _, _ in
                        persistConfig()
                    }

                Picker("Provider", selection: $draftConfig.provider) {
                    ForEach(CloudSyncProviderType.allCases) { provider in
                        Label(provider.displayName, systemImage: provider.systemImage)
                            .tag(provider)
                    }
                }
                .onChange(of: draftConfig.provider) { _, _ in
                    testStatusMessage = nil
                    persistConfig()
                }

                Text(draftConfig.provider.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                encryptionNoticeRow
            }

            providerConfigSection

            Section("Sync Schedule & Conflicts") {
                Toggle("Sync on App Launch", isOn: $draftConfig.syncOnLaunch)
                    .onChange(of: draftConfig.syncOnLaunch) { _, _ in persistConfig() }

                Toggle("Automatic Background Sync", isOn: $draftConfig.autoSyncEnabled)
                    .onChange(of: draftConfig.autoSyncEnabled) { _, _ in persistConfig() }

                if draftConfig.autoSyncEnabled {
                    Picker("Sync Interval", selection: $draftConfig.autoSyncIntervalMinutes) {
                        ForEach(syncIntervalOptions, id: \.self) { mins in
                            Text(mins == 1 ? "Every minute" : "Every \(mins) minutes").tag(mins)
                        }
                    }
                    .onChange(of: draftConfig.autoSyncIntervalMinutes) { _, _ in persistConfig() }
                }

                Picker("Conflict Resolution", selection: $draftConfig.conflictPolicy) {
                    ForEach(CloudSyncConflictPolicy.allCases) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .onChange(of: draftConfig.conflictPolicy) { _, _ in persistConfig() }

                Text(draftConfig.conflictPolicy.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Connection & Sync Status") {
                HStack(spacing: 10) {
                    Button {
                        runConnectionTest()
                    } label: {
                        if isTestingConnection {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Testing...")
                            }
                        } else {
                            Label("Test Connection", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    }
                    .disabled(isTestingConnection || !draftConfig.isConfigured)

                    Button {
                        persistConfig()
                        appState.syncCloudVault(using: store)
                    } label: {
                        if appState.isCloudSyncing {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Syncing...")
                            }
                        } else {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath.icloud")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.isCloudSyncing || !draftConfig.isEnabled || !draftConfig.isConfigured)

                    Spacer()

                    if let report = appState.lastCloudSyncReport {
                        Text("Last synced \(report.syncedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let testStatusMessage {
                    Label(
                        testStatusMessage,
                        systemImage: testStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(testStatusIsError ? .red : .green)
                }

                if let syncMessage = appState.cloudSyncStatusMessage {
                    Text(syncMessage)
                        .font(.caption)
                        .foregroundStyle(appState.cloudSyncStatusIsError ? .red : .secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if !hasLoaded {
                draftConfig = appState.cloudSyncConfiguration
                s3AccessKeyID = appState.loadCloudSyncSecret(for: .s3AccessKeyID) ?? ""
                s3SecretAccessKey = appState.loadCloudSyncSecret(for: .s3SecretAccessKey) ?? ""
                webdavPassword = appState.loadCloudSyncSecret(for: .webdavPassword) ?? ""
                hasLoaded = true
            }
        }
    }

    // MARK: - Provider-Specific Sections

    @ViewBuilder
    private var providerConfigSection: some View {
        switch draftConfig.provider {
        case .folder:
            folderSection
        case .s3:
            s3Section
        case .webdav:
            webdavSection
        }
    }

    private var folderSection: some View {
        Section("iCloud Drive / Synced Folder") {
            TextField("Target Folder Path", text: $draftConfig.folderPath, prompt: Text("~/Library/Mobile Documents/com~apple~CloudDocs/Biseo"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.folderPath) { _, _ in persistConfig() }

            HStack(spacing: 10) {
                Button {
                    chooseSyncFolder()
                } label: {
                    Label("Choose Folder...", systemImage: "folder")
                }

                Button {
                    let iCloudURL = CloudSyncSettingsStore.defaultICloudDriveVaultURL()
                    draftConfig.folderPath = iCloudURL.path
                    persistConfig()
                } label: {
                    Label("Use iCloud Drive", systemImage: "icloud")
                }

                if !draftConfig.folderPath.isEmpty {
                    Button("Reveal in Finder") {
                        let expanded = (draftConfig.folderPath as NSString).expandingTildeInPath
                        let url = URL(fileURLWithPath: expanded, isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }

            if !CloudSyncSettingsStore.isICloudDriveAvailable() {
                Text("iCloud Drive does not appear to be enabled on this Mac. You can still choose any Dropbox, Google Drive, OneDrive, or network folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var s3Section: some View {
        Section("S3-Compatible Bucket") {
            HStack {
                Text("Quick Preset")
                Spacer()
                ForEach(S3ProviderPreset.allCases) { preset in
                    Button(preset.displayName) {
                        draftConfig.s3Endpoint = preset.defaultEndpoint
                        draftConfig.s3Region = preset.defaultRegion
                        draftConfig.s3UsePathStyle = preset.defaultUsePathStyle
                        persistConfig()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            TextField("Endpoint URL", text: $draftConfig.s3Endpoint, prompt: Text("https://s3.us-east-1.amazonaws.com"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.s3Endpoint) { _, _ in persistConfig() }

            TextField("Region", text: $draftConfig.s3Region, prompt: Text("us-east-1 or auto"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.s3Region) { _, _ in persistConfig() }

            TextField("Bucket Name", text: $draftConfig.s3Bucket, prompt: Text("my-biseo-vault"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.s3Bucket) { _, _ in persistConfig() }

            TextField("Key Prefix (Optional)", text: $draftConfig.s3Prefix, prompt: Text("biseo"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.s3Prefix) { _, _ in persistConfig() }

            Toggle("Use Path-Style URLs (recommended for R2, MinIO, Backblaze B2)", isOn: $draftConfig.s3UsePathStyle)
                .onChange(of: draftConfig.s3UsePathStyle) { _, _ in persistConfig() }

            TextField("Access Key ID", text: $s3AccessKeyID)
                .textFieldStyle(.roundedBorder)
                .onChange(of: s3AccessKeyID) { _, newValue in
                    try? appState.saveCloudSyncSecret(newValue, for: .s3AccessKeyID)
                }

            SecureField("Secret Access Key", text: $s3SecretAccessKey)
                .textFieldStyle(.roundedBorder)
                .onChange(of: s3SecretAccessKey) { _, newValue in
                    try? appState.saveCloudSyncSecret(newValue, for: .s3SecretAccessKey)
                }

            Text("Credentials are stored locally in owner-only (0600) storage and never written into your vault.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var webdavSection: some View {
        Section("WebDAV Server") {
            TextField("Server Folder URL", text: $draftConfig.webdavBaseURL, prompt: Text("https://cloud.example.com/remote.php/dav/files/alice/Biseo"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.webdavBaseURL) { _, _ in persistConfig() }

            TextField("Username", text: $draftConfig.webdavUsername)
                .textFieldStyle(.roundedBorder)
                .onChange(of: draftConfig.webdavUsername) { _, _ in persistConfig() }

            SecureField("Password / App Password", text: $webdavPassword)
                .textFieldStyle(.roundedBorder)
                .onChange(of: webdavPassword) { _, newValue in
                    try? appState.saveCloudSyncSecret(newValue, for: .webdavPassword)
                }

            Text("Password is stored locally in owner-only (0600) storage and sent over HTTP Basic Auth. Use an HTTPS endpoint and an app-specific password when available.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var encryptionNoticeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: store.isEncrypted ? "lock.shield.fill" : "info.circle")
                .foregroundStyle(store.isEncrypted ? .green : .secondary)
            if store.isEncrypted {
                Text("End-to-End Encrypted: Your vault is encrypted locally with AES-256-GCM before files are synced.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Tip: Enable Vault Encryption in Vault & Editor to encrypt all synced files end-to-end with AES-256-GCM.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func persistConfig() {
        appState.saveCloudSyncConfiguration(draftConfig, using: store)
    }

    private func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Cloud Sync Folder"
        panel.message = "Select a folder in iCloud Drive, Dropbox, Google Drive, or any synced directory."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            draftConfig.folderPath = url.path
            persistConfig()
        }
    }

    private func runConnectionTest() {
        persistConfig()
        isTestingConnection = true
        testStatusMessage = nil
        testStatusIsError = false

        let vaultRoot = store.vaultRootURL
        Task { @MainActor in
            let result = await appState.testCloudSyncConnection(vaultRootURL: vaultRoot)
            switch result {
            case .success(let message):
                testStatusMessage = message
                testStatusIsError = false
            case .failure(let error):
                testStatusMessage = error.localizedDescription
                testStatusIsError = true
            }
            isTestingConnection = false
        }
    }
}
