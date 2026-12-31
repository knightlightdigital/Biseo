import Foundation
import Security

/// Wire protocol used to communicate with an AI provider.
public enum AIWireFormat: String, Codable, CaseIterable, Sendable {
    /// Standard OpenAI `/v1/chat/completions` format (OpenRouter, OpenAI, Gemini, Ollama, Groq, Together, LM Studio, etc.).
    case openAICompatible
    /// Native Anthropic `/v1/messages` format.
    case anthropicMessages

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI-Compatible"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }
}

/// Built-in provider presets for quick onboarding, with OpenRouter as the default.
public enum AIProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case openRouter
    case openAI
    case anthropic
    case googleGemini
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic (Claude)"
        case .googleGemini: return "Google Gemini"
        case .ollama: return "Ollama (Local)"
        case .custom: return "Custom OpenAI-Compatible"
        }
    }

    public var defaultEndpointURL: String {
        switch self {
        case .openRouter:
            return "https://openrouter.ai/api/v1/chat/completions"
        case .openAI:
            return "https://api.openai.com/v1/chat/completions"
        case .anthropic:
            return "https://api.anthropic.com/v1/messages"
        case .googleGemini:
            return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        case .ollama:
            return "http://localhost:11434/v1/chat/completions"
        case .custom:
            return "https://api.example.com/v1/chat/completions"
        }
    }

    public var defaultModel: String {
        switch self {
        case .openRouter: return "anthropic/claude-sonnet-4"
        case .openAI: return "gpt-4.1-mini"
        case .anthropic: return "claude-sonnet-4-20250514"
        case .googleGemini: return "gemini-2.5-flash"
        case .ollama: return "llama3.2"
        case .custom: return "gpt-4o-mini"
        }
    }

    public var defaultImageModel: String {
        switch self {
        case .openRouter: return AIMediaProviderPreset.openRouter.defaultModel(for: .image)
        case .openAI, .anthropic, .googleGemini, .ollama, .custom:
            return AIAgentConfiguration.defaultImageModel
        }
    }

    public var defaultMediaProvider: AIMediaProviderPreset {
        switch self {
        case .openRouter: return .openRouter
        case .openAI: return .openAI
        case .googleGemini: return .googleGemini
        case .anthropic, .ollama: return .openAI
        case .custom: return .custom
        }
    }

    public var suggestedModels: [String] {
        switch self {
        case .openRouter:
            return [
                "anthropic/claude-sonnet-4",
                "openai/gpt-4.1",
                "openai/gpt-4.1-mini",
                "google/gemini-2.5-flash",
                "google/gemini-2.5-pro",
                "meta-llama/llama-4-maverick"
            ]
        case .openAI:
            return ["gpt-4.1", "gpt-4.1-mini", "gpt-4o", "o4-mini"]
        case .anthropic:
            return ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"]
        case .googleGemini:
            return ["gemini-2.5-flash", "gemini-2.5-pro"]
        case .ollama:
            return ["llama3.2", "qwen2.5", "mistral", "gemma3"]
        case .custom:
            return []
        }
    }

    public var wireFormat: AIWireFormat {
        switch self {
        case .anthropic: return .anthropicMessages
        case .openRouter, .openAI, .googleGemini, .ollama, .custom:
            return .openAICompatible
        }
    }

    public var requiresAPIKey: Bool {
        self != .ollama
    }

    public var apiKeyPlaceholder: String {
        switch self {
        case .openRouter: return "sk-or-v1-..."
        case .openAI: return "sk-..."
        case .anthropic: return "sk-ant-..."
        case .googleGemini: return "AIza..."
        case .ollama: return "Optional for local Ollama"
        case .custom: return "API key (if required)"
        }
    }
}

/// Optional specialized media generation capabilities that can use their own API keys
/// or fall back to the primary AI provider API key.
public enum AIMediaCapability: String, Codable, CaseIterable, Identifiable, Sendable {
    case image
    case video

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .image: return "Image Generation"
        case .video: return "Video Generation"
        }
    }

    public var apiKeyPlaceholder: String {
        "Optional — uses default AI API key if blank"
    }
}

/// Built-in provider presets for Image and Video generation, mirroring `AIProviderPreset`.
public enum AIMediaProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case openRouter
    case openAI
    case googleGemini
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .openAI: return "OpenAI"
        case .googleGemini: return "Google Gemini"
        case .custom: return "Custom OpenAI-Compatible"
        }
    }

    public func defaultEndpointURL(for capability: AIMediaCapability) -> String {
        switch (self, capability) {
        case (.openRouter, .image): return "https://openrouter.ai/api/v1/images/generations"
        case (.openRouter, .video): return "https://openrouter.ai/api/v1/videos"
        case (.openAI, .image): return "https://api.openai.com/v1/images/generations"
        case (.openAI, .video): return "https://api.openai.com/v1/videos"
        case (.googleGemini, .image): return "https://generativelanguage.googleapis.com/v1beta/openai/images/generations"
        case (.googleGemini, .video): return "https://generativelanguage.googleapis.com/v1beta/openai/videos"
        case (.custom, .image): return "https://api.example.com/v1/images/generations"
        case (.custom, .video): return "https://api.example.com/v1/videos"
        }
    }

    public func defaultModel(for capability: AIMediaCapability) -> String {
        switch (self, capability) {
        case (.openRouter, .image): return "black-forest-labs/flux.2-pro"
        case (.openRouter, .video): return "minimax/hailuo-3-max"
        case (.openAI, .image): return "gpt-image-1"
        case (.openAI, .video): return "sora-2"
        case (.googleGemini, .image): return "imagen-3.0-generate-002"
        case (.googleGemini, .video): return "veo-2.0-generate-001"
        case (.custom, .image): return "gpt-image-1"
        case (.custom, .video): return "sora-2"
        }
    }

    public func suggestedModels(for capability: AIMediaCapability) -> [String] {
        switch (self, capability) {
        case (.openRouter, .image):
            return [
                "black-forest-labs/flux.2-pro",
                "black-forest-labs/flux.2-flex",
                "google/gemini-2.5-flash-image",
                "openai/gpt-image-2",
                "bytedance-seed/seedream-4.5"
            ]
        case (.openRouter, .video):
            return [
                "minimax/hailuo-3-max",
                "bytedance/seedance-2.6",
                "bytedance/seedance-2.6-flash",
                "alibaba/wan-3.0",
                "x-ai/grok-imagine-video-1.5-lite"
            ]
        case (.openAI, .image):
            return ["gpt-image-1", "dall-e-3", "dall-e-2"]
        case (.openAI, .video):
            return ["sora-2"]
        case (.googleGemini, .image):
            return ["imagen-3.0-generate-002"]
        case (.googleGemini, .video):
            return ["veo-2.0-generate-001"]
        case (.custom, _):
            return []
        }
    }

    public static func inferred(fromEndpointURL endpointURL: String, fallbackPreset: AIProviderPreset) -> AIMediaProviderPreset {
        let lower = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty {
            return fallbackPreset.defaultMediaProvider
        }
        if lower.contains("openrouter.ai") {
            return .openRouter
        }
        if lower.contains("api.openai.com") {
            return .openAI
        }
        if lower.contains("generativelanguage.googleapis.com") {
            return .googleGemini
        }
        return .custom
    }
}

/// Non-secret configuration for an AI agent profile.
/// API keys are stored separately via `APIKeyStorage`.
public struct AIAgentConfiguration: Codable, Equatable, Sendable {
    public var preset: AIProviderPreset
    public var endpointURL: String
    public var model: String
    public var wireFormat: AIWireFormat
    public var systemPrompt: String

    // Optional media generation overrides (provider dropdown + endpoint + model)
    public var imageProvider: AIMediaProviderPreset
    public var imageEndpointURL: String
    public var imageModel: String
    public var videoProvider: AIMediaProviderPreset
    public var videoEndpointURL: String
    public var videoModel: String

    public static let defaultImageModel = "gpt-image-1"
    public static let defaultVideoModel = "sora-2"
    public static let fallbackImageEndpointURL = "https://api.openai.com/v1/images/generations"
    public static let fallbackVideoEndpointURL = "https://api.openai.com/v1/videos"

    public static let defaultSystemPrompt = """
    You are Biseo, a helpful writing assistant integrated into a Markdown note-taking app. \
    Respond with clean, well-structured Markdown ready to be inserted directly into the user's note. \
    Do not wrap the entire response in markdown code fences unless the user asks for code.
    """

    public init(
        preset: AIProviderPreset = .openRouter,
        endpointURL: String? = nil,
        model: String? = nil,
        wireFormat: AIWireFormat? = nil,
        systemPrompt: String = AIAgentConfiguration.defaultSystemPrompt,
        imageProvider: AIMediaProviderPreset? = nil,
        imageEndpointURL: String = "",
        imageModel: String? = nil,
        videoProvider: AIMediaProviderPreset? = nil,
        videoEndpointURL: String = "",
        videoModel: String? = nil
    ) {
        self.preset = preset
        self.endpointURL = endpointURL ?? preset.defaultEndpointURL
        self.model = model ?? preset.defaultModel
        self.wireFormat = wireFormat ?? preset.wireFormat
        self.systemPrompt = systemPrompt
        let resolvedImageProvider = imageProvider ?? AIMediaProviderPreset.inferred(fromEndpointURL: imageEndpointURL, fallbackPreset: preset)
        let resolvedVideoProvider = videoProvider ?? AIMediaProviderPreset.inferred(fromEndpointURL: videoEndpointURL, fallbackPreset: preset)
        self.imageProvider = resolvedImageProvider
        self.imageEndpointURL = imageEndpointURL
        self.imageModel = imageModel ?? resolvedImageProvider.defaultModel(for: .image)
        self.videoProvider = resolvedVideoProvider
        self.videoEndpointURL = videoEndpointURL
        self.videoModel = videoModel ?? resolvedVideoProvider.defaultModel(for: .video)
    }

    private enum CodingKeys: String, CodingKey {
        case preset
        case endpointURL
        case model
        case wireFormat
        case systemPrompt
        case imageProvider
        case imageEndpointURL
        case imageModel
        case videoProvider
        case videoEndpointURL
        case videoModel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try container.decodeIfPresent(AIProviderPreset.self, forKey: .preset) ?? .openRouter
        self.preset = preset
        self.endpointURL = try container.decodeIfPresent(String.self, forKey: .endpointURL) ?? preset.defaultEndpointURL
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? preset.defaultModel
        self.wireFormat = try container.decodeIfPresent(AIWireFormat.self, forKey: .wireFormat) ?? preset.wireFormat
        self.systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt) ?? Self.defaultSystemPrompt

        let decodedImageEndpoint = try container.decodeIfPresent(String.self, forKey: .imageEndpointURL) ?? ""
        let decodedImageProvider = try container.decodeIfPresent(AIMediaProviderPreset.self, forKey: .imageProvider)
            ?? AIMediaProviderPreset.inferred(fromEndpointURL: decodedImageEndpoint, fallbackPreset: preset)
        self.imageProvider = decodedImageProvider
        self.imageEndpointURL = decodedImageEndpoint
        self.imageModel = try container.decodeIfPresent(String.self, forKey: .imageModel) ?? decodedImageProvider.defaultModel(for: .image)

        let decodedVideoEndpoint = try container.decodeIfPresent(String.self, forKey: .videoEndpointURL) ?? ""
        let decodedVideoProvider = try container.decodeIfPresent(AIMediaProviderPreset.self, forKey: .videoProvider)
            ?? AIMediaProviderPreset.inferred(fromEndpointURL: decodedVideoEndpoint, fallbackPreset: preset)
        self.videoProvider = decodedVideoProvider
        self.videoEndpointURL = decodedVideoEndpoint
        self.videoModel = try container.decodeIfPresent(String.self, forKey: .videoModel) ?? decodedVideoProvider.defaultModel(for: .video)
    }

    public mutating func applyPreset(_ newPreset: AIProviderPreset) {
        let previousMediaProvider = self.preset.defaultMediaProvider
        let previousDefaultImageModel = self.imageProvider.defaultModel(for: .image)
        let previousDefaultVideoModel = self.videoProvider.defaultModel(for: .video)

        self.preset = newPreset
        self.endpointURL = newPreset.defaultEndpointURL
        self.model = newPreset.defaultModel
        self.wireFormat = newPreset.wireFormat

        if self.imageProvider == previousMediaProvider {
            let newMediaProvider = newPreset.defaultMediaProvider
            self.imageProvider = newMediaProvider
            if self.imageEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                self.imageEndpointURL == previousMediaProvider.defaultEndpointURL(for: .image) {
                self.imageEndpointURL = newMediaProvider.defaultEndpointURL(for: .image)
            }
            let trimmedImg = self.imageModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedImg.isEmpty || trimmedImg == previousDefaultImageModel || trimmedImg == Self.defaultImageModel {
                self.imageModel = newMediaProvider.defaultModel(for: .image)
            }
        }
        if self.videoProvider == previousMediaProvider {
            let newMediaProvider = newPreset.defaultMediaProvider
            self.videoProvider = newMediaProvider
            if self.videoEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                self.videoEndpointURL == previousMediaProvider.defaultEndpointURL(for: .video) {
                self.videoEndpointURL = newMediaProvider.defaultEndpointURL(for: .video)
            }
            let trimmedVid = self.videoModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedVid.isEmpty || trimmedVid == previousDefaultVideoModel || trimmedVid == Self.defaultVideoModel {
                self.videoModel = newMediaProvider.defaultModel(for: .video)
            }
        }
    }

    public mutating func applyImageProvider(_ newProvider: AIMediaProviderPreset) {
        self.imageProvider = newProvider
        self.imageEndpointURL = newProvider.defaultEndpointURL(for: .image)
        self.imageModel = newProvider.defaultModel(for: .image)
    }

    public mutating func applyVideoProvider(_ newProvider: AIMediaProviderPreset) {
        self.videoProvider = newProvider
        self.videoEndpointURL = newProvider.defaultEndpointURL(for: .video)
        self.videoModel = newProvider.defaultModel(for: .video)
    }

    /// Resolves the image generation endpoint, using the explicit override if set,
    /// otherwise the selected `imageProvider`'s endpoint (or deriving from a custom chat endpoint).
    public var resolvedImageEndpointURL: String {
        let custom = imageEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return custom
        }
        if imageProvider == .custom {
            let base = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if base.hasSuffix("/chat/completions") {
                return String(base.dropLast("/chat/completions".count)) + "/images/generations"
            }
        }
        return imageProvider.defaultEndpointURL(for: .image)
    }

    /// Resolves the effective image model ID, qualifying bare OpenAI defaults with `openai/`
    /// when targeting OpenRouter so existing configurations work seamlessly.
    public var resolvedImageModel: String {
        let trimmed = imageModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOpenRouterEndpoint = resolvedImageEndpointURL.lowercased().contains("openrouter.ai")
        if trimmed.isEmpty {
            return imageProvider.defaultModel(for: .image)
        }
        if isOpenRouterEndpoint && !trimmed.contains("/") && (trimmed == Self.defaultImageModel || trimmed.hasPrefix("dall-e-")) {
            return "openai/\(trimmed)"
        }
        return trimmed
    }

    /// Resolves the video generation endpoint, using the explicit override if set,
    /// otherwise the selected `videoProvider`'s endpoint (or deriving from a custom chat endpoint).
    public var resolvedVideoEndpointURL: String {
        let custom = videoEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return custom
        }
        if videoProvider == .custom {
            let base = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if base.hasSuffix("/chat/completions") {
                return String(base.dropLast("/chat/completions".count)) + "/videos"
            }
        }
        return videoProvider.defaultEndpointURL(for: .video)
    }

    /// Resolves the effective video model ID.
    public var resolvedVideoModel: String {
        let trimmed = videoModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return videoProvider.defaultModel(for: .video)
        }
        return trimmed
    }

    /// Returns `true` when the provider has a non-empty endpoint, model, and required API key configured.
    public func isConfigured(using keyStorage: any APIKeyStorage) -> Bool {
        guard !endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        if !preset.requiresAPIKey {
            return true
        }
        let account = AIAgentSettingsStore.keychainAccount(for: preset)
        guard let key = try? keyStorage.loadAPIKey(for: account) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Abstraction for secure API key storage (macOS Keychain in production, in-memory in tests).
public protocol APIKeyStorage: Sendable {
    func saveAPIKey(_ key: String, for account: String) throws
    func loadAPIKey(for account: String) throws -> String?
    func deleteAPIKey(for account: String) throws
}

public enum KeychainError: LocalizedError, Sendable {
    case unhandledError(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unhandledError(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error: \(message) (\(status))"
            }
            return "Keychain error (OSStatus \(status))"
        }
    }
}

/// Stores API keys securely in the macOS Keychain.
public final class KeychainAPIKeyStorage: APIKeyStorage, Sendable {
    private let service: String

    public init(service: String = "com.biseo.desktop.ai-keys") {
        self.service = service
    }

    public func saveAPIKey(_ key: String, for account: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteAPIKey(for: account)
            return
        }

        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandledError(addStatus)
            }
            return
        }
        throw KeychainError.unhandledError(updateStatus)
    }

    public func loadAPIKey(for account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unhandledError(status)
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    public func deleteAPIKey(for account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandledError(status)
        }
    }
}

/// Stores API keys in an owner-only (`0600`) file under `~/Library/Application Support/Biseo/credentials.json`.
/// Never stored inside the Markdown vault. Works reliably across ad-hoc/unsigned local builds where
/// macOS Keychain ACLs break when a binary's code signature changes.
public final class LocalCredentialsFileStorage: APIKeyStorage, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport.appendingPathComponent("Biseo/credentials.json")
        }
    }

    public func saveAPIKey(_ key: String, for account: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var dict = readDictLocked()
        if trimmed.isEmpty {
            dict.removeValue(forKey: account)
        } else {
            dict[account] = trimmed
        }
        try writeDictLocked(dict)
    }

    public func loadAPIKey(for account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        let value = readDictLocked()[account]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    public func deleteAPIKey(for account: String) throws {
        lock.lock()
        defer { lock.unlock() }

        var dict = readDictLocked()
        dict.removeValue(forKey: account)
        try writeDictLocked(dict)
    }

    private func readDictLocked() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func writeDictLocked(_ dict: [String: String]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(dict)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// Default production API key store: uses an owner-only (`0600`) Application Support credentials file
/// as the reliable primary store, and migrates any previously saved macOS Keychain key automatically.
public final class DefaultAPIKeyStorage: APIKeyStorage, Sendable {
    private let fileStore: LocalCredentialsFileStorage
    private let keychainStore: KeychainAPIKeyStorage

    public init(
        fileStore: LocalCredentialsFileStorage = LocalCredentialsFileStorage(),
        keychainStore: KeychainAPIKeyStorage = KeychainAPIKeyStorage()
    ) {
        self.fileStore = fileStore
        self.keychainStore = keychainStore
    }

    public func saveAPIKey(_ key: String, for account: String) throws {
        try fileStore.saveAPIKey(key, for: account)
    }

    public func loadAPIKey(for account: String) throws -> String? {
        if let local = try fileStore.loadAPIKey(for: account), !local.isEmpty {
            return local
        }
        if let fromKeychain = try? keychainStore.loadAPIKey(for: account), !fromKeychain.isEmpty {
            try? fileStore.saveAPIKey(fromKeychain, for: account)
            return fromKeychain
        }
        return nil
    }

    public func deleteAPIKey(for account: String) throws {
        try fileStore.deleteAPIKey(for: account)
        try? keychainStore.deleteAPIKey(for: account)
    }
}

/// Persists `AIAgentConfiguration` in `UserDefaults` (device-local, never saved into Markdown vault files).
public enum AIAgentSettingsStore {
    private static let configKey = "biseo.ai.configuration"

    public static func loadConfiguration() -> AIAgentConfiguration {
        guard let data = UserDefaults.standard.data(forKey: configKey),
              let decoded = try? JSONDecoder().decode(AIAgentConfiguration.self, from: data) else {
            return AIAgentConfiguration(preset: .openRouter)
        }
        return decoded
    }

    public static func saveConfiguration(_ config: AIAgentConfiguration) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: configKey)
        }
    }

    public static func keychainAccount(for preset: AIProviderPreset) -> String {
        "provider.\(preset.rawValue)"
    }

    public static func mediaKeychainAccount(for capability: AIMediaCapability) -> String {
        "media.\(capability.rawValue)"
    }
}
