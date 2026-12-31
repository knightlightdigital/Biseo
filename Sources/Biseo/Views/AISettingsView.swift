import BiseoCore
import SwiftUI

struct AISettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var apiKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var showKeyPlaintext: Bool = false
    @State private var statusMessage: String?
    @State private var statusIsError: Bool = false
    @State private var isTesting: Bool = false

    @State private var fetchedModels: [String] = []
    @State private var isLoadingModels: Bool = false
    @State private var useCustomModelInput: Bool = false

    // Optional Image & Video Generation API keys
    @State private var imageAPIKeyDraft: String = ""
    @State private var hasStoredImageKey: Bool = false
    @State private var showImageKeyPlaintext: Bool = false
    @State private var videoAPIKeyDraft: String = ""
    @State private var hasStoredVideoKey: Bool = false
    @State private var showVideoKeyPlaintext: Bool = false
    @State private var mediaStatusMessage: String?

    private static let customModelSentinel = "__biseo_custom_model__"
    private let client = AIAgentClient()

    /// Combined ordered list of available models (preset defaults + live-fetched models, deduplicated).
    private var availableModels: [String] {
        var seen = Set<String>()
        var result: [String] = []
        let current = appState.aiConfiguration.model.trimmingCharacters(in: .whitespacesAndNewlines)

        // Put curated preset models first, then any fetched models
        for model in appState.aiConfiguration.preset.suggestedModels + fetchedModels {
            if !model.isEmpty && seen.insert(model).inserted {
                result.append(model)
            }
        }
        if !current.isEmpty && !useCustomModelInput && seen.insert(current).inserted {
            result.insert(current, at: 0)
        }
        return result
    }

    var body: some View {
        Form {
            Section("Provider & Model") {
                Picker("AI Provider", selection: Binding(
                    get: { appState.aiConfiguration.preset },
                    set: { newPreset in
                        appState.aiConfiguration.applyPreset(newPreset)
                        appState.saveAIConfiguration()
                        loadStoredKeyForCurrentPreset()
                        fetchedModels = []
                        useCustomModelInput = (newPreset == .custom)
                        statusMessage = nil
                        loadAvailableModels()
                    }
                )) {
                    ForEach(AIProviderPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                if appState.aiConfiguration.preset == .custom {
                    Picker("Protocol", selection: Binding(
                        get: { appState.aiConfiguration.wireFormat },
                        set: { newFormat in
                            appState.aiConfiguration.wireFormat = newFormat
                            appState.saveAIConfiguration()
                        }
                    )) {
                        ForEach(AIWireFormat.allCases, id: \.self) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }
                }

                TextField("API Endpoint URL", text: Binding(
                    get: { appState.aiConfiguration.endpointURL },
                    set: {
                        appState.aiConfiguration.endpointURL = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)

                HStack(spacing: 8) {
                    Picker("Model", selection: Binding(
                        get: {
                            useCustomModelInput ? Self.customModelSentinel : appState.aiConfiguration.model
                        },
                        set: { selection in
                            if selection == Self.customModelSentinel {
                                useCustomModelInput = true
                            } else {
                                useCustomModelInput = false
                                appState.aiConfiguration.model = selection
                                appState.saveAIConfiguration()
                            }
                        }
                    )) {
                        ForEach(availableModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                        Divider()
                        Text("Custom Model ID...").tag(Self.customModelSentinel)
                    }

                    Button {
                        loadAvailableModels()
                    } label: {
                        if isLoadingModels {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(isLoadingModels)
                    .help("Refresh available models from \(appState.aiConfiguration.preset.displayName)")
                }

                if useCustomModelInput {
                    TextField("Custom Model ID", text: Binding(
                        get: { appState.aiConfiguration.model },
                        set: {
                            appState.aiConfiguration.model = $0
                            appState.saveAIConfiguration()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
            }

            Section("API Key") {
                HStack(spacing: 8) {
                    if showKeyPlaintext {
                        TextField(appState.aiConfiguration.preset.apiKeyPlaceholder, text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveKey() }
                    } else {
                        SecureField(appState.aiConfiguration.preset.apiKeyPlaceholder, text: $apiKeyDraft)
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
                            clearKey()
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
                        Text("API key saved securely (0600 local credentials) for \(appState.aiConfiguration.preset.displayName).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !appState.aiConfiguration.preset.requiresAPIKey {
                        Text("\(appState.aiConfiguration.preset.displayName) does not require an API key.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No API key saved yet for \(appState.aiConfiguration.preset.displayName).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? .red : .green)
                        .textSelection(.enabled)
                }
            }

            Section("Image Generation (Optional)") {
                HStack(spacing: 8) {
                    if showImageKeyPlaintext {
                        TextField(AIMediaCapability.image.apiKeyPlaceholder, text: $imageAPIKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveMediaKey(.image) }
                    } else {
                        SecureField(AIMediaCapability.image.apiKeyPlaceholder, text: $imageAPIKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveMediaKey(.image) }
                    }

                    Button {
                        showImageKeyPlaintext.toggle()
                    } label: {
                        Image(systemName: showImageKeyPlaintext ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showImageKeyPlaintext ? "Hide Image API key" : "Show Image API key")
                }

                HStack(spacing: 10) {
                    Button("Save Image Key") {
                        saveMediaKey(.image)
                    }
                    .disabled(imageAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if hasStoredImageKey {
                        Button("Clear Image Key", role: .destructive) {
                            clearMediaKey(.image)
                        }
                    }

                    Spacer()

                    Text(hasStoredImageKey ? "Using dedicated Image API key" : "Using default AI API key")
                        .font(.caption)
                        .foregroundStyle(hasStoredImageKey ? .green : .secondary)
                }

                TextField(
                    appState.aiConfiguration.preset == .openRouter
                        ? "Image Model (e.g. openai/gpt-image-1, black-forest-labs/flux.2-pro)"
                        : "Image Model (e.g. gpt-image-1, dall-e-3)",
                    text: Binding(
                        get: { appState.aiConfiguration.imageModel },
                        set: {
                            appState.aiConfiguration.imageModel = $0
                            appState.saveAIConfiguration()
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)

                TextField("Image Endpoint URL (optional, defaults to \(appState.aiConfiguration.resolvedImageEndpointURL))", text: Binding(
                    get: { appState.aiConfiguration.imageEndpointURL },
                    set: {
                        appState.aiConfiguration.imageEndpointURL = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }

            Section("Video Generation (Optional)") {
                HStack(spacing: 8) {
                    if showVideoKeyPlaintext {
                        TextField(AIMediaCapability.video.apiKeyPlaceholder, text: $videoAPIKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveMediaKey(.video) }
                    } else {
                        SecureField(AIMediaCapability.video.apiKeyPlaceholder, text: $videoAPIKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveMediaKey(.video) }
                    }

                    Button {
                        showVideoKeyPlaintext.toggle()
                    } label: {
                        Image(systemName: showVideoKeyPlaintext ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showVideoKeyPlaintext ? "Hide Video API key" : "Show Video API key")
                }

                HStack(spacing: 10) {
                    Button("Save Video Key") {
                        saveMediaKey(.video)
                    }
                    .disabled(videoAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if hasStoredVideoKey {
                        Button("Clear Video Key", role: .destructive) {
                            clearMediaKey(.video)
                        }
                    }

                    Spacer()

                    Text(hasStoredVideoKey ? "Using dedicated Video API key" : "Using default AI API key")
                        .font(.caption)
                        .foregroundStyle(hasStoredVideoKey ? .green : .secondary)
                }

                TextField("Video Model (e.g. sora-2)", text: Binding(
                    get: { appState.aiConfiguration.videoModel },
                    set: {
                        appState.aiConfiguration.videoModel = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)

                TextField("Video Endpoint URL (optional, defaults to \(appState.aiConfiguration.resolvedVideoEndpointURL))", text: Binding(
                    get: { appState.aiConfiguration.videoEndpointURL },
                    set: {
                        appState.aiConfiguration.videoEndpointURL = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)

                if let mediaStatusMessage {
                    Text(mediaStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Section("System Prompt") {
                TextEditor(text: Binding(
                    get: { appState.aiConfiguration.systemPrompt },
                    set: {
                        appState.aiConfiguration.systemPrompt = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .font(.callout)
                .frame(height: 76)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )

                Button("Reset to Default System Prompt") {
                    appState.aiConfiguration.systemPrompt = AIAgentConfiguration.defaultSystemPrompt
                    appState.saveAIConfiguration()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loadStoredKeyForCurrentPreset()
            loadStoredMediaKeys()
            useCustomModelInput = (appState.aiConfiguration.preset == .custom && availableModels.isEmpty)
            loadAvailableModels()
        }
        .onDisappear {
            let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != (appState.loadAPIKey(for: appState.aiConfiguration.preset) ?? "") {
                try? appState.saveAPIKey(trimmed, for: appState.aiConfiguration.preset)
            }
            let trimmedImage = imageAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedImage.isEmpty && trimmedImage != (appState.loadMediaAPIKey(for: .image) ?? "") {
                try? appState.saveMediaAPIKey(trimmedImage, for: .image)
            }
            let trimmedVideo = videoAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedVideo.isEmpty && trimmedVideo != (appState.loadMediaAPIKey(for: .video) ?? "") {
                try? appState.saveMediaAPIKey(trimmedVideo, for: .video)
            }
        }
    }

    private func loadStoredKeyForCurrentPreset() {
        if let key = appState.loadAPIKey(for: appState.aiConfiguration.preset), !key.isEmpty {
            apiKeyDraft = key
            hasStoredKey = true
        } else {
            apiKeyDraft = ""
            hasStoredKey = false
        }
    }

    private func loadStoredMediaKeys() {
        if let imgKey = appState.loadMediaAPIKey(for: .image), !imgKey.isEmpty {
            imageAPIKeyDraft = imgKey
            hasStoredImageKey = true
        } else {
            imageAPIKeyDraft = ""
            hasStoredImageKey = false
        }

        if let vidKey = appState.loadMediaAPIKey(for: .video), !vidKey.isEmpty {
            videoAPIKeyDraft = vidKey
            hasStoredVideoKey = true
        } else {
            videoAPIKeyDraft = ""
            hasStoredVideoKey = false
        }
    }

    private func saveMediaKey(_ capability: AIMediaCapability) {
        let draft = (capability == .image) ? imageAPIKeyDraft : videoAPIKeyDraft
        do {
            try appState.saveMediaAPIKey(draft, for: capability)
            let nonEmpty = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if capability == .image {
                hasStoredImageKey = nonEmpty
            } else {
                hasStoredVideoKey = nonEmpty
            }
            mediaStatusMessage = "\(capability.displayName) API key saved."
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearMediaKey(_ capability: AIMediaCapability) {
        do {
            try appState.deleteMediaAPIKey(for: capability)
            if capability == .image {
                imageAPIKeyDraft = ""
                hasStoredImageKey = false
            } else {
                videoAPIKeyDraft = ""
                hasStoredVideoKey = false
            }
            mediaStatusMessage = "\(capability.displayName) API key cleared (will use default AI API key)."
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func loadAvailableModels() {
        isLoadingModels = true
        let config = appState.aiConfiguration
        let keyOverride = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let models = try await client.fetchAvailableModels(
                    configuration: config,
                    apiKeyOverride: keyOverride.isEmpty ? nil : keyOverride
                )
                await MainActor.run {
                    if !models.isEmpty {
                        fetchedModels = models
                    }
                    isLoadingModels = false
                }
            } catch {
                // Keep preset fallback models silently if offline or key not yet saved
                await MainActor.run {
                    isLoadingModels = false
                }
            }
        }
    }

    private func saveKey() {
        do {
            try appState.saveAPIKey(apiKeyDraft, for: appState.aiConfiguration.preset)
            hasStoredKey = !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            statusMessage = "API key saved."
            statusIsError = false
            loadAvailableModels()
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearKey() {
        do {
            try appState.deleteAPIKey(for: appState.aiConfiguration.preset)
            apiKeyDraft = ""
            hasStoredKey = false
            statusMessage = "API key removed."
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() {
        isTesting = true
        statusMessage = nil
        let config = appState.aiConfiguration
        let keyOverride = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let reply = try await client.testConnection(
                    configuration: config,
                    apiKeyOverride: keyOverride.isEmpty ? nil : keyOverride
                )
                await MainActor.run {
                    isTesting = false
                    statusIsError = false
                    statusMessage = "Success: \(reply)"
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
