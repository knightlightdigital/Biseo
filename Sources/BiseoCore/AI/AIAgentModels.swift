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
        case .openRouter: return "openai/gpt-image-1"
        case .openAI, .anthropic, .googleGemini, .ollama, .custom:
            return AIAgentConfiguration.defaultImageModel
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

/// Non-secret configuration for an AI agent profile.
/// API keys are stored separately via `APIKeyStorage`.
public struct AIAgentConfiguration: Codable, Equatable, Sendable {
    public var preset: AIProviderPreset
    public var endpointURL: String
    public var model: String
    public var wireFormat: AIWireFormat
    public var systemPrompt: String

    // Optional media generation overrides (blank endpoint derives a sensible default)
    public var imageEndpointURL: String
    public var imageModel: String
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
        imageEndpointURL: String = "",
        imageModel: String? = nil,
        videoEndpointURL: String = "",
        videoModel: String = AIAgentConfiguration.defaultVideoModel
    ) {
        self.preset = preset
        self.endpointURL = endpointURL ?? preset.defaultEndpointURL
        self.model = model ?? preset.defaultModel
        self.wireFormat = wireFormat ?? preset.wireFormat
        self.systemPrompt = systemPrompt
        self.imageEndpointURL = imageEndpointURL
        self.imageModel = imageModel ?? preset.defaultImageModel
        self.videoEndpointURL = videoEndpointURL
        self.videoModel = videoModel
    }

    private enum CodingKeys: String, CodingKey {
        case preset
        case endpointURL
        case model
        case wireFormat
        case systemPrompt
        case imageEndpointURL
        case imageModel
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
        self.imageEndpointURL = try container.decodeIfPresent(String.self, forKey: .imageEndpointURL) ?? ""
        self.imageModel = try container.decodeIfPresent(String.self, forKey: .imageModel) ?? preset.defaultImageModel
        self.videoEndpointURL = try container.decodeIfPresent(String.self, forKey: .videoEndpointURL) ?? ""
        self.videoModel = try container.decodeIfPresent(String.self, forKey: .videoModel) ?? Self.defaultVideoModel
    }

    public mutating func applyPreset(_ newPreset: AIProviderPreset) {
        let previousDefaultImageModel = self.preset.defaultImageModel
        self.preset = newPreset
        self.endpointURL = newPreset.defaultEndpointURL
        self.model = newPreset.defaultModel
        self.wireFormat = newPreset.wireFormat
        let trimmedImageModel = self.imageModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedImageModel.isEmpty || trimmedImageModel == previousDefaultImageModel || trimmedImageModel == Self.defaultImageModel {
            self.imageModel = newPreset.defaultImageModel
        }
    }

    /// Resolves the image generation endpoint, using the explicit override if set,
    /// deriving from an OpenAI-compatible chat endpoint (including OpenRouter) if applicable,
    /// or falling back to OpenAI Images API.
    public var resolvedImageEndpointURL: String {
        let custom = imageEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return custom
        }
        let base = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if (preset == .openRouter || preset == .openAI || preset == .custom), base.hasSuffix("/chat/completions") {
            return String(base.dropLast("/chat/completions".count)) + "/images/generations"
        }
        return Self.fallbackImageEndpointURL
    }

    /// Resolves the effective image model ID, qualifying bare OpenAI defaults with `openai/`
    /// when targeting OpenRouter so existing configurations work seamlessly.
    public var resolvedImageModel: String {
        let trimmed = imageModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOpenRouterEndpoint = resolvedImageEndpointURL.lowercased().contains("openrouter.ai")
        if trimmed.isEmpty {
            return isOpenRouterEndpoint ? AIProviderPreset.openRouter.defaultImageModel : Self.defaultImageModel
        }
        if isOpenRouterEndpoint && !trimmed.contains("/") && (trimmed == Self.defaultImageModel || trimmed.hasPrefix("dall-e-")) {
            return "openai/\(trimmed)"
        }
        return trimmed
    }

    /// Resolves the video generation endpoint, using the explicit override if set,
    /// deriving from an OpenAI-compatible chat endpoint if applicable, or falling back to OpenAI Videos API.
    public var resolvedVideoEndpointURL: String {
        let custom = videoEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return custom
        }
        let base = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if (preset == .openAI || preset == .custom), base.hasSuffix("/chat/completions") {
            return String(base.dropLast("/chat/completions".count)) + "/videos"
        }
        return Self.fallbackVideoEndpointURL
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
