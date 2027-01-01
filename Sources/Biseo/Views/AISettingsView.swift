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

    // Optional Image & Video Generation API keys & live model lists
    @State private var imageAPIKeyDraft: String = ""
    @State private var hasStoredImageKey: Bool = false
    @State private var showImageKeyPlaintext: Bool = false
    @State private var fetchedImageModels: [String] = []
    @State private var isLoadingImageModels: Bool = false
    @State private var useCustomImageModelInput: Bool = false

    @State private var videoAPIKeyDraft: String = ""
    @State private var hasStoredVideoKey: Bool = false
    @State private var showVideoKeyPlaintext: Bool = false
    @State private var fetchedVideoModels: [String] = []
    @State private var isLoadingVideoModels: Bool = false
    @State private var useCustomVideoModelInput: Bool = false

    @State private var mediaStatusMessage: String?
    @State private var pendingClearKeyTarget: ClearKeyTarget?

    private enum ClearKeyTarget: Identifiable {
        case primary
        case image
        case video

        var id: String {
            switch self {
            case .primary: return "primary"
            case .image: return "image"
            case .video: return "video"
            }
        }

        var label: String {
            switch self {
            case .primary: return "AI provider API key"
            case .image: return "dedicated Image API key"
            case .video: return "dedicated Video API key"
            }
        }
    }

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

    private var availableImageModels: [String] {
        var seen = Set<String>()
        var result: [String] = []
        let current = appState.aiConfiguration.imageModel.trimmingCharacters(in: .whitespacesAndNewlines)

        for model in appState.aiConfiguration.imageProvider.suggestedModels(for: .image) + fetchedImageModels {
            if !model.isEmpty && seen.insert(model).inserted {
                result.append(model)
            }
        }
        if !current.isEmpty && !useCustomImageModelInput && seen.insert(current).inserted {
            result.insert(current, at: 0)
        }
        return result
    }

    private var availableVideoModels: [String] {
        var seen = Set<String>()
        var result: [String] = []
        let current = appState.aiConfiguration.videoModel.trimmingCharacters(in: .whitespacesAndNewlines)

        for model in appState.aiConfiguration.videoProvider.suggestedModels(for: .video) + fetchedVideoModels {
            if !model.isEmpty && seen.insert(model).inserted {
                result.append(model)
            }
        }
        if !current.isEmpty && !useCustomVideoModelInput && seen.insert(current).inserted {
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
                        fetchedImageModels = []
                        fetchedVideoModels = []
                        useCustomModelInput = (newPreset == .custom)
                        useCustomImageModelInput = (appState.aiConfiguration.imageProvider == .custom)
                        useCustomVideoModelInput = (appState.aiConfiguration.videoProvider == .custom)
                        statusMessage = nil
                        loadAvailableModels()
                        loadAvailableMediaModels(for: .image)
                        loadAvailableMediaModels(for: .video)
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
                            pendingClearKeyTarget = .primary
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
                Picker("Image Provider", selection: Binding(
                    get: { appState.aiConfiguration.imageProvider },
                    set: { newProvider in
                        appState.aiConfiguration.applyImageProvider(newProvider)
                        appState.saveAIConfiguration()
                        fetchedImageModels = []
                        useCustomImageModelInput = (newProvider == .custom)
                        loadAvailableMediaModels(for: .image)
                    }
                )) {
                    ForEach(AIMediaProviderPreset.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }

                TextField("Image Endpoint URL", text: Binding(
                    get: {
                        let stored = appState.aiConfiguration.imageEndpointURL
                        return stored.isEmpty ? appState.aiConfiguration.resolvedImageEndpointURL : stored
                    },
                    set: {
                        appState.aiConfiguration.imageEndpointURL = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)

                HStack(spacing: 8) {
                    Picker("Image Model", selection: Binding(
                        get: {
                            useCustomImageModelInput ? Self.customModelSentinel : appState.aiConfiguration.imageModel
                        },
                        set: { selection in
                            if selection == Self.customModelSentinel {
                                useCustomImageModelInput = true
                            } else {
                                useCustomImageModelInput = false
                                appState.aiConfiguration.imageModel = selection
                                appState.saveAIConfiguration()
                            }
                        }
                    )) {
                        ForEach(availableImageModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                        Divider()
                        Text("Custom Model ID...").tag(Self.customModelSentinel)
                    }

                    Button {
                        loadAvailableMediaModels(for: .image)
                    } label: {
                        if isLoadingImageModels {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(isLoadingImageModels)
                    .help("Refresh available image models from \(appState.aiConfiguration.imageProvider.displayName)")
                }

                if useCustomImageModelInput {
                    TextField("Custom Image Model ID", text: Binding(
                        get: { appState.aiConfiguration.imageModel },
                        set: {
                            appState.aiConfiguration.imageModel = $0
                            appState.saveAIConfiguration()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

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
                            pendingClearKeyTarget = .image
                        }
                    }

                    Spacer()

                    Text(hasStoredImageKey ? "Using dedicated Image API key" : "Using default AI API key")
                        .font(.caption)
                        .foregroundStyle(hasStoredImageKey ? .green : .secondary)
                }
            }

            Section("Video Generation (Optional)") {
                Picker("Video Provider", selection: Binding(
                    get: { appState.aiConfiguration.videoProvider },
                    set: { newProvider in
                        appState.aiConfiguration.applyVideoProvider(newProvider)
                        appState.saveAIConfiguration()
                        fetchedVideoModels = []
                        useCustomVideoModelInput = (newProvider == .custom)
                        loadAvailableMediaModels(for: .video)
                    }
                )) {
                    ForEach(AIMediaProviderPreset.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }

                TextField("Video Endpoint URL", text: Binding(
                    get: {
                        let stored = appState.aiConfiguration.videoEndpointURL
                        return stored.isEmpty ? appState.aiConfiguration.resolvedVideoEndpointURL : stored
                    },
                    set: {
                        appState.aiConfiguration.videoEndpointURL = $0
                        appState.saveAIConfiguration()
                    }
                ))
                .textFieldStyle(.roundedBorder)

                HStack(spacing: 8) {
                    Picker("Video Model", selection: Binding(
                        get: {
                            useCustomVideoModelInput ? Self.customModelSentinel : appState.aiConfiguration.videoModel
                        },
                        set: { selection in
                            if selection == Self.customModelSentinel {
                                useCustomVideoModelInput = true
                            } else {
                                useCustomVideoModelInput = false
                                appState.aiConfiguration.videoModel = selection
                                appState.saveAIConfiguration()
                            }
                        }
                    )) {
                        ForEach(availableVideoModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                        Divider()
                        Text("Custom Model ID...").tag(Self.customModelSentinel)
                    }

                    Button {
                        loadAvailableMediaModels(for: .video)
                    } label: {
                        if isLoadingVideoModels {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(isLoadingVideoModels)
                    .help("Refresh available video models from \(appState.aiConfiguration.videoProvider.displayName)")
                }

                if useCustomVideoModelInput {
                    TextField("Custom Video Model ID", text: Binding(
                        get: { appState.aiConfiguration.videoModel },
                        set: {
                            appState.aiConfiguration.videoModel = $0
                            appState.saveAIConfiguration()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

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
                            pendingClearKeyTarget = .video
                        }
                    }

                    Spacer()

                    Text(hasStoredVideoKey ? "Using dedicated Video API key" : "Using default AI API key")
                        .font(.caption)
                        .foregroundStyle(hasStoredVideoKey ? .green : .secondary)
                }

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
        .alert(
            "Clear API Key",
            isPresented: Binding(
                get: { pendingClearKeyTarget != nil },
                set: { if !$0 { pendingClearKeyTarget = nil } }
            ),
            presenting: pendingClearKeyTarget
        ) { target in
            Button("Cancel", role: .cancel) {
                pendingClearKeyTarget = nil
            }
            Button("Clear Key", role: .destructive) {
                switch target {
                case .primary:
                    clearKey()
                case .image:
                    clearMediaKey(.image)
                case .video:
                    clearMediaKey(.video)
                }
                pendingClearKeyTarget = nil
            }
        } message: { target in
            Text("Remove the saved \(target.label)?")
        }
        .onAppear {
            loadStoredKeyForCurrentPreset()
            loadStoredMediaKeys()
            useCustomModelInput = (appState.aiConfiguration.preset == .custom && availableModels.isEmpty)
            useCustomImageModelInput = (appState.aiConfiguration.imageProvider == .custom && availableImageModels.isEmpty)
            useCustomVideoModelInput = (appState.aiConfiguration.videoProvider == .custom && availableVideoModels.isEmpty)
            loadAvailableModels()
            loadAvailableMediaModels(for: .image)
            loadAvailableMediaModels(for: .video)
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

    private func loadAvailableMediaModels(for capability: AIMediaCapability) {
        if capability == .image {
            isLoadingImageModels = true
        } else {
            isLoadingVideoModels = true
        }
        let config = appState.aiConfiguration
        let rawDraft = (capability == .image) ? imageAPIKeyDraft : videoAPIKeyDraft
        let keyOverride = rawDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let models = try await client.fetchAvailableMediaModels(
                    for: capability,
                    configuration: config,
                    apiKeyOverride: keyOverride.isEmpty ? nil : keyOverride
                )
                await MainActor.run {
                    if !models.isEmpty {
                        if capability == .image {
                            fetchedImageModels = models
                        } else {
                            fetchedVideoModels = models
                        }
                    }
                    if capability == .image {
                        isLoadingImageModels = false
                    } else {
                        isLoadingVideoModels = false
                    }
                }
            } catch {
                await MainActor.run {
                    if capability == .image {
                        isLoadingImageModels = false
                    } else {
                        isLoadingVideoModels = false
                    }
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
