import BiseoCore
import SwiftUI

struct BraveSearchSettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var apiKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var showKeyPlaintext: Bool = false
    @State private var statusMessage: String?
    @State private var statusIsError: Bool = false
    @State private var showClearKeyConfirmation: Bool = false
    @State private var isTesting: Bool = false

    var body: some View {
        Form {
            Section("Brave Search API Key") {
                HStack(spacing: 8) {
                    if showKeyPlaintext {
                        TextField("BSA...", text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveKey() }
                    } else {
                        SecureField("BSA...", text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveKey() }
                    }

                    Button {
                        showKeyPlaintext.toggle()
                    } label: {
                        Image(systemName: showKeyPlaintext ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showKeyPlaintext ? "Hide API key" : "Show API key")
                }

                HStack(spacing: 10) {
                    Button("Save Key") {
                        saveKey()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if hasStoredKey {
                        Button("Clear Key", role: .destructive) {
                            showClearKeyConfirmation = true
                        }
                        .alert("Clear API Key", isPresented: $showClearKeyConfirmation) {
                            Button("Cancel", role: .cancel) {}
                            Button("Clear Key", role: .destructive) {
                                clearKey()
                            }
                        } message: {
                            Text("Remove the saved Brave Search API key?")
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
                        Text("API key saved securely (0600 local credentials) for Brave Search.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Add your Brave Search API subscription token to enable web search.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let apiURL = URL(string: "https://brave.com/search/api/") {
                    Link("Get a Brave Search API key at brave.com/search/api", destination: apiURL)
                        .font(.caption)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? .red : .green)
                        .textSelection(.enabled)
                }
            }

            Section("Search Preferences") {
                Stepper(
                    "Results per Search: \(appState.braveSearchConfiguration.clampedResultCount)",
                    value: Binding(
                        get: { appState.braveSearchConfiguration.clampedResultCount },
                        set: { newCount in
                            appState.braveSearchConfiguration.resultCount = min(max(newCount, 1), 20)
                            appState.saveBraveSearchConfiguration()
                        }
                    ),
                    in: 1...20
                )

                Picker("SafeSearch", selection: Binding(
                    get: { appState.braveSearchConfiguration.safeSearch },
                    set: { newValue in
                        appState.braveSearchConfiguration.safeSearch = newValue
                        appState.saveBraveSearchConfiguration()
                    }
                )) {
                    ForEach(BraveSafeSearch.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }

                Picker("Freshness", selection: Binding(
                    get: { appState.braveSearchConfiguration.freshness },
                    set: { newValue in
                        appState.braveSearchConfiguration.freshness = newValue
                        appState.saveBraveSearchConfiguration()
                    }
                )) {
                    ForEach(BraveSearchFreshness.allCases) { freshness in
                        Text(freshness.displayName).tag(freshness)
                    }
                }

                TextField("Country Code (Optional, e.g. US, GB, KR)", text: Binding(
                    get: { appState.braveSearchConfiguration.country },
                    set: { newValue in
                        appState.braveSearchConfiguration.country = String(newValue.prefix(2)).uppercased()
                        appState.saveBraveSearchConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)

                HStack(spacing: 8) {
                    TextField("API Endpoint URL", text: Binding(
                        get: { appState.braveSearchConfiguration.endpointURL },
                        set: { newValue in
                            appState.braveSearchConfiguration.endpointURL = newValue
                            appState.saveBraveSearchConfiguration()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)

                    if appState.braveSearchConfiguration.endpointURL != BraveSearchConfiguration.defaultEndpointURL {
                        Button("Reset") {
                            appState.braveSearchConfiguration.endpointURL = BraveSearchConfiguration.defaultEndpointURL
                            appState.saveBraveSearchConfiguration()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Plugin Commands") {
                LabeledContent("/brave <query>") {
                    Text("Search Brave and insert formatted Markdown results")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("/bravelink <query>") {
                    Text("Insert the top Brave Search result as a Markdown link")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("⇧⌘P → Brave Search") {
                    Text("Search Web & Insert, or Insert Top Result Link")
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
            let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != (appState.loadBraveSearchAPIKey() ?? "") {
                try? appState.saveBraveSearchAPIKey(trimmed)
            }
        }
    }

    private func loadStoredKey() {
        if let key = appState.loadBraveSearchAPIKey(), !key.isEmpty {
            apiKeyDraft = key
            hasStoredKey = true
        } else {
            apiKeyDraft = ""
            hasStoredKey = false
        }
    }

    private func saveKey() {
        do {
            try appState.saveBraveSearchAPIKey(apiKeyDraft)
            hasStoredKey = !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            statusMessage = "Brave Search API key saved."
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearKey() {
        do {
            try appState.deleteBraveSearchAPIKey()
            apiKeyDraft = ""
            hasStoredKey = false
            statusMessage = "Brave Search API key removed."
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() {
        isTesting = true
        statusMessage = nil
        let config = appState.braveSearchConfiguration
        let keyOverride = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = BraveSearchClient(keyStorage: appState.apiKeyStorage)

        Task {
            do {
                let message = try await client.testConnection(
                    configuration: config,
                    apiKeyOverride: keyOverride.isEmpty ? nil : keyOverride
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
