import BiseoCore
import SwiftUI

struct UnsplashSettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var accessKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var showKeyPlaintext: Bool = false
    @State private var statusMessage: String?
    @State private var statusIsError: Bool = false
    @State private var showClearKeyConfirmation: Bool = false
    @State private var isTesting: Bool = false

    var body: some View {
        Form {
            Section("Unsplash Access Key") {
                HStack(spacing: 8) {
                    if showKeyPlaintext {
                        TextField("Enter Unsplash Access Key...", text: $accessKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveKey() }
                    } else {
                        SecureField("Enter Unsplash Access Key...", text: $accessKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveKey() }
                    }

                    Button {
                        showKeyPlaintext.toggle()
                    } label: {
                        Image(systemName: showKeyPlaintext ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showKeyPlaintext ? "Hide Access Key" : "Show Access Key")
                }

                HStack(spacing: 10) {
                    Button("Save Key") {
                        saveKey()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(accessKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if hasStoredKey {
                        Button("Clear Key", role: .destructive) {
                            showClearKeyConfirmation = true
                        }
                        .alert("Clear Access Key", isPresented: $showClearKeyConfirmation) {
                            Button("Cancel", role: .cancel) {}
                            Button("Clear Key", role: .destructive) {
                                clearKey()
                            }
                        } message: {
                            Text("Remove the saved Unsplash Access Key?")
                        }
                    }

                    Spacer()

                    Button {
                        runConnectionTest()
                    } label: {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("Test Connection", systemImage: "bolt.horizontal.circle")
                        }
                    }
                    .disabled(isTesting)
                }

                HStack(spacing: 6) {
                    Image(systemName: hasStoredKey ? "checkmark.shield.fill" : "lock.shield")
                        .foregroundStyle(hasStoredKey ? .green : .secondary)
                    if hasStoredKey {
                        Text("Access Key saved securely (0600 local credentials) for Unsplash.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Add your Unsplash API Access Key to search and insert photos into notes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let apiURL = URL(string: "https://unsplash.com/developers") {
                    Link("Create a free Unsplash Access Key at unsplash.com/developers", destination: apiURL)
                        .font(.caption)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? .red : .green)
                        .textSelection(.enabled)
                }
            }

            Section("Image Preferences") {
                Picker("Image Resolution", selection: Binding(
                    get: { appState.unsplashConfiguration.imageQuality },
                    set: { newValue in
                        appState.unsplashConfiguration.imageQuality = newValue
                        appState.saveUnsplashConfiguration()
                    }
                )) {
                    ForEach(UnsplashImageQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }

                Picker("Default Orientation", selection: Binding(
                    get: { appState.unsplashConfiguration.orientation },
                    set: { newValue in
                        appState.unsplashConfiguration.orientation = newValue
                        appState.saveUnsplashConfiguration()
                    }
                )) {
                    ForEach(UnsplashOrientation.allCases) { orientation in
                        Text(orientation.displayName).tag(orientation)
                    }
                }

                Picker("Content Filter", selection: Binding(
                    get: { appState.unsplashConfiguration.contentFilter },
                    set: { newValue in
                        appState.unsplashConfiguration.contentFilter = newValue
                        appState.saveUnsplashConfiguration()
                    }
                )) {
                    ForEach(UnsplashContentFilter.allCases) { filter in
                        Text(filter.displayName).tag(filter)
                    }
                }

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                    Text("Photos are hotlinked directly from Unsplash, trigger Unsplash's download event on insertion, and always include photographer and Unsplash attribution links per Unsplash API guidelines.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    TextField("API Base URL", text: Binding(
                        get: { appState.unsplashConfiguration.baseURL },
                        set: { newValue in
                            appState.unsplashConfiguration.baseURL = newValue
                            appState.saveUnsplashConfiguration()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)

                    if appState.unsplashConfiguration.baseURL != UnsplashConfiguration.defaultBaseURL {
                        Button("Reset") {
                            appState.unsplashConfiguration.baseURL = UnsplashConfiguration.defaultBaseURL
                            appState.saveUnsplashConfiguration()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Plugin Commands") {
                LabeledContent("/unsplash <query>") {
                    Text("Search Unsplash and embed the top matching photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("/unsplashrandom [topic]") {
                    Text("Embed a random Unsplash photo (optional topic)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("/unsplashpick") {
                    Text("Open the visual Unsplash photo browser")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("⇧⌘P → Unsplash") {
                    Text("Browse & Insert, Insert Top Photo, or Insert Random Photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loadStoredKey()
        }
        .onDisappear {
            let trimmed = accessKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != (appState.loadUnsplashAccessKey() ?? "") {
                try? appState.saveUnsplashAccessKey(trimmed)
            }
        }
    }

    private func loadStoredKey() {
        if let key = appState.loadUnsplashAccessKey(), !key.isEmpty {
            accessKeyDraft = key
            hasStoredKey = true
        } else {
            accessKeyDraft = ""
            hasStoredKey = false
        }
    }

    private func saveKey() {
        do {
            try appState.saveUnsplashAccessKey(accessKeyDraft)
            hasStoredKey = !accessKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            statusMessage = "Unsplash Access Key saved."
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearKey() {
        do {
            try appState.deleteUnsplashAccessKey()
            accessKeyDraft = ""
            hasStoredKey = false
            statusMessage = "Unsplash Access Key removed."
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() {
        isTesting = true
        statusMessage = nil
        let config = appState.unsplashConfiguration
        let keyOverride = accessKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = UnsplashClient(keyStorage: appState.apiKeyStorage)

        Task {
            do {
                let message = try await client.testConnection(
                    configuration: config,
                    accessKeyOverride: keyOverride.isEmpty ? nil : keyOverride
                )
                await MainActor.run {
                    isTesting = false
                    statusIsError = false
                    statusMessage = message
                }
            } catch {
                await MainActor.run {
                    isTesting = false
                    statusIsError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }
}
