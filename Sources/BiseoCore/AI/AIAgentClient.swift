import Foundation

/// Result of an AI image generation request.
public struct AIGeneratedImage: Sendable {
    public let data: Data
    public let fileExtension: String
    public let revisedPrompt: String?

    public init(data: Data, fileExtension: String = "png", revisedPrompt: String? = nil) {
        self.data = data
        self.fileExtension = fileExtension
        self.revisedPrompt = revisedPrompt
    }
}

/// Result of an AI video generation request.
public struct AIGeneratedVideo: Sendable {
    public let data: Data?
    public let remoteURL: URL?
    public let fileExtension: String
    public let statusMessage: String?

    public init(data: Data? = nil, remoteURL: URL? = nil, fileExtension: String = "mp4", statusMessage: String? = nil) {
        self.data = data
        self.remoteURL = remoteURL
        self.fileExtension = fileExtension
        self.statusMessage = statusMessage
    }
}

/// Optional note context passed to the AI agent so it can write, continue, summarize, or edit in context.
public struct AINoteContext: Sendable {
    public let noteTitle: String
    public let noteBody: String
    public let selectedText: String?

    public init(noteTitle: String, noteBody: String, selectedText: String? = nil) {
        self.noteTitle = noteTitle
        self.noteBody = noteBody
        self.selectedText = selectedText
    }
}

public enum AIAgentError: LocalizedError, Sendable {
    case missingAPIKey(AIProviderPreset)
    case invalidEndpointURL(String)
    case emptyModel
    case emptyPrompt
    case httpError(statusCode: Int, message: String)
    case invalidResponseFormat
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let preset):
            return "No API key configured for \(preset.displayName). Open Settings (⌘,) → AI Agent to add your API key."
        case .invalidEndpointURL(let raw):
            return "Invalid API endpoint URL: \(raw)"
        case .emptyModel:
            return "Please specify a model name in Settings → AI Agent."
        case .emptyPrompt:
            return "Please enter a prompt for the AI agent."
        case .httpError(let statusCode, let message):
            return "AI provider returned HTTP \(statusCode): \(message)"
        case .invalidResponseFormat:
            return "Unexpected response format from the AI provider."
        case .emptyResponse:
            return "The AI provider returned an empty response."
        }
    }
}

/// Injectable HTTP transport for `AIAgentClient` (defaults to `URLSession.shared`).
public protocol AIHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public final class URLSessionAITransport: AIHTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIAgentError.invalidResponseFormat
        }
        return (data, http)
    }
}

/// Provider-agnostic AI writing client supporting OpenRouter, OpenAI, Anthropic, Gemini, Ollama,
/// and any custom OpenAI-compatible endpoint.
public final class AIAgentClient: Sendable {
    private let transport: AIHTTPTransport
    private let keyStorage: APIKeyStorage
    private let videoPollIntervalNanoseconds: UInt64
    private let maxVideoPollAttempts: Int

    public init(
        transport: AIHTTPTransport = URLSessionAITransport(),
        keyStorage: APIKeyStorage = DefaultAPIKeyStorage(),
        videoPollIntervalNanoseconds: UInt64 = 3_000_000_000,
        maxVideoPollAttempts: Int = 100
    ) {
        self.transport = transport
        self.keyStorage = keyStorage
        self.videoPollIntervalNanoseconds = videoPollIntervalNanoseconds
        self.maxVideoPollAttempts = maxVideoPollAttempts
    }

    /// Generates Markdown content using the configured AI agent.
    public func generateContent(
        prompt: String,
        noteContext: AINoteContext?,
        configuration: AIAgentConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> String {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            throw AIAgentError.emptyPrompt
        }

        let apiKey = try resolveAPIKey(for: configuration, capability: nil, override: apiKeyOverride)
        let request = try buildRequest(
            prompt: trimmedPrompt,
            noteContext: noteContext,
            configuration: configuration,
            apiKey: apiKey
        )

        let (data, httpResponse) = try await transport.send(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            throw AIAgentError.httpError(statusCode: httpResponse.statusCode, message: message)
        }

        return try Self.parseResponseText(from: data, wireFormat: configuration.wireFormat)
    }

    /// Generates an image using the optional Image API key if configured, otherwise falling back
    /// to the default AI provider API key.
    public func generateImage(
        prompt: String,
        configuration: AIAgentConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> AIGeneratedImage {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            throw AIAgentError.emptyPrompt
        }

        let apiKey = try resolveAPIKey(for: configuration, capability: .image, override: apiKeyOverride)
        let endpoint = configuration.resolvedImageEndpointURL
        guard let url = URL(string: endpoint),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AIAgentError.invalidEndpointURL(endpoint)
        }

        let effectiveModel = configuration.resolvedImageModel
        let isOpenRouterEndpoint = url.host?.lowercased().contains("openrouter.ai") == true
        let isChatCompletionsEndpoint = url.path.lowercased().hasSuffix("/chat/completions")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if isOpenRouterEndpoint {
            request.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("Biseo", forHTTPHeaderField: "X-Title")
        }

        let payload: [String: Any]
        if isChatCompletionsEndpoint {
            payload = [
                "model": effectiveModel,
                "messages": [
                    ["role": "user", "content": trimmedPrompt]
                ],
                "modalities": ["image", "text"]
            ]
        } else {
            var imgPayload: [String: Any] = [
                "model": effectiveModel,
                "prompt": trimmedPrompt,
                "n": 1
            ]
            if effectiveModel.hasPrefix("dall-e-") || effectiveModel.hasPrefix("openai/dall-e-") || isOpenRouterEndpoint {
                imgPayload["response_format"] = "b64_json"
            }
            payload = imgPayload
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, httpResponse) = try await transport.send(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            throw AIAgentError.httpError(statusCode: httpResponse.statusCode, message: message)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIAgentError.invalidResponseFormat
        }

        // Standard OpenAI / OpenRouter Images API response: { "data": [ { "b64_json" | "url" } ] }
        if let items = json["data"] as? [[String: Any]], let first = items.first {
            let revisedPrompt = first["revised_prompt"] as? String

            if let b64 = first["b64_json"] as? String {
                if let decodedURI = Self.decodeDataURI(b64) {
                    return AIGeneratedImage(data: decodedURI.data, fileExtension: decodedURI.fileExtension, revisedPrompt: revisedPrompt)
                }
                if let decoded = Data(base64Encoded: b64) {
                    return AIGeneratedImage(data: decoded, fileExtension: "png", revisedPrompt: revisedPrompt)
                }
            }

            if let urlString = first["url"] as? String {
                return try await resolveImageFromURLOrDataURI(urlString, revisedPrompt: revisedPrompt)
            }
        }

        // Chat Completions multimodal image response (e.g. OpenRouter /chat/completions with modalities: ["image", "text"])
        if let choices = json["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any] {
            let revisedPrompt = message["content"] as? String
            if let images = message["images"] as? [[String: Any]], let firstImg = images.first {
                if let imgURLObj = firstImg["image_url"] as? [String: Any],
                   let urlString = imgURLObj["url"] as? String {
                    return try await resolveImageFromURLOrDataURI(urlString, revisedPrompt: revisedPrompt)
                }
                if let urlString = firstImg["url"] as? String {
                    return try await resolveImageFromURLOrDataURI(urlString, revisedPrompt: revisedPrompt)
                }
            }
            if let parts = message["content"] as? [[String: Any]] {
                for part in parts {
                    if let imgURLObj = part["image_url"] as? [String: Any],
                       let urlString = imgURLObj["url"] as? String {
                        return try await resolveImageFromURLOrDataURI(urlString, revisedPrompt: nil)
                    }
                }
            }
        }

        throw AIAgentError.invalidResponseFormat
    }

    private func resolveImageFromURLOrDataURI(_ urlString: String, revisedPrompt: String?) async throws -> AIGeneratedImage {
        if let decodedURI = Self.decodeDataURI(urlString) {
            return AIGeneratedImage(data: decodedURI.data, fileExtension: decodedURI.fileExtension, revisedPrompt: revisedPrompt)
        }
        guard let imageURL = URL(string: urlString),
              let scheme = imageURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AIAgentError.invalidResponseFormat
        }
        var downloadReq = URLRequest(url: imageURL)
        downloadReq.httpMethod = "GET"
        downloadReq.timeoutInterval = 60
        let (imageData, imgResp) = try await transport.send(downloadReq)
        guard (200...299).contains(imgResp.statusCode), !imageData.isEmpty else {
            throw AIAgentError.httpError(statusCode: imgResp.statusCode, message: "Failed to download generated image.")
        }
        let ext = imageURL.pathExtension.isEmpty ? "png" : imageURL.pathExtension.lowercased()
        return AIGeneratedImage(data: imageData, fileExtension: ext, revisedPrompt: revisedPrompt)
    }

    private static func decodeDataURI(_ raw: String) -> (data: Data, fileExtension: String)? {
        guard raw.hasPrefix("data:image/"), let commaIdx = raw.firstIndex(of: ",") else {
            return nil
        }
        let header = String(raw[..<commaIdx]).lowercased()
        let b64Part = String(raw[raw.index(after: commaIdx)...])
        guard let decoded = Data(base64Encoded: b64Part, options: .ignoreUnknownCharacters), !decoded.isEmpty else {
            return nil
        }
        let ext: String
        if header.contains("image/jpeg") || header.contains("image/jpg") {
            ext = "jpg"
        } else if header.contains("image/webp") {
            ext = "webp"
        } else if header.contains("image/gif") {
            ext = "gif"
        } else {
            ext = "png"
        }
        return (decoded, ext)
    }

    /// Generates a video using the optional Video API key if configured, otherwise falling back
    /// to the default AI provider API key.
    public func generateVideo(
        prompt: String,
        configuration: AIAgentConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> AIGeneratedVideo {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            throw AIAgentError.emptyPrompt
        }

        let apiKey = try resolveAPIKey(for: configuration, capability: .video, override: apiKeyOverride)
        let endpoint = configuration.resolvedVideoEndpointURL
        guard let url = URL(string: endpoint),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AIAgentError.invalidEndpointURL(endpoint)
        }

        let effectiveModel = configuration.resolvedVideoModel
        let isOpenRouterEndpoint = url.host?.lowercased().contains("openrouter.ai") == true

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if isOpenRouterEndpoint {
            request.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("Biseo", forHTTPHeaderField: "X-Title")
        }

        let payload: [String: Any] = [
            "model": effectiveModel,
            "prompt": trimmedPrompt
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, httpResponse) = try await transport.send(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            throw AIAgentError.httpError(statusCode: httpResponse.statusCode, message: message)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIAgentError.invalidResponseFormat
        }

        if let immediate = try await resolveVideoFromPayload(
            json,
            apiKey: apiKey,
            baseHost: url.host?.lowercased(),
            isOpenRouter: isOpenRouterEndpoint
        ) {
            return immediate
        }

        if let jobID = json["id"] as? String {
            let trimmedBase = endpoint.hasSuffix("/") ? String(endpoint.dropLast()) : endpoint
            let pollURL: URL
            if let pollingStr = json["polling_url"] as? String,
               let parsed = URL(string: pollingStr),
               let pollScheme = parsed.scheme?.lowercased(),
               pollScheme == "https" || pollScheme == "http" {
                pollURL = parsed
            } else if let constructed = URL(string: "\(trimmedBase)/\(jobID)") {
                pollURL = constructed
            } else {
                throw AIAgentError.invalidEndpointURL("\(trimmedBase)/\(jobID)")
            }

            let pollSameHost = (url.host?.lowercased() != nil && pollURL.host?.lowercased() == url.host?.lowercased())
            var lastStatus = (json["status"] as? String) ?? "pending"

            for _ in 0..<maxVideoPollAttempts {
                if videoPollIntervalNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: videoPollIntervalNanoseconds)
                }

                var pollReq = URLRequest(url: pollURL)
                pollReq.httpMethod = "GET"
                pollReq.timeoutInterval = 30
                if pollSameHost, let apiKey, !apiKey.isEmpty {
                    pollReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                }
                if pollSameHost && isOpenRouterEndpoint {
                    pollReq.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
                    pollReq.setValue("Biseo", forHTTPHeaderField: "X-Title")
                }

                let (pollData, pollResp) = try await transport.send(pollReq)
                guard (200...299).contains(pollResp.statusCode) else {
                    let message = Self.extractErrorMessage(from: pollData) ?? HTTPURLResponse.localizedString(forStatusCode: pollResp.statusCode)
                    throw AIAgentError.httpError(statusCode: pollResp.statusCode, message: message)
                }

                guard let pollJSON = try? JSONSerialization.jsonObject(with: pollData) as? [String: Any] else {
                    continue
                }

                if let resolved = try await resolveVideoFromPayload(
                    pollJSON,
                    apiKey: apiKey,
                    baseHost: url.host?.lowercased(),
                    isOpenRouter: isOpenRouterEndpoint
                ) {
                    return resolved
                }

                let statusRaw = (pollJSON["status"] as? String) ?? lastStatus
                lastStatus = statusRaw
                let statusLower = statusRaw.lowercased()

                if statusLower == "completed" || statusLower == "succeeded" || statusLower == "done" {
                    // OpenAI-compatible `/v1/videos/{id}/content` binary download fallback
                    if let contentURL = URL(string: "\(trimmedBase)/\(jobID)/content") {
                        return try await downloadVideo(
                            from: contentURL,
                            apiKey: apiKey,
                            attachAuth: true,
                            isOpenRouter: isOpenRouterEndpoint
                        )
                    }
                    break
                }

                if statusLower == "failed" || statusLower == "cancelled" || statusLower == "canceled" || statusLower == "expired" || statusLower == "error" {
                    let detail = Self.extractErrorMessage(from: pollData) ?? "Video generation \(statusRaw)."
                    throw AIAgentError.httpError(statusCode: 500, message: detail)
                }
            }

            return AIGeneratedVideo(
                data: nil,
                remoteURL: nil,
                fileExtension: "mp4",
                statusMessage: "Video generation job `\(jobID)` started (status: \(lastStatus))."
            )
        }

        throw AIAgentError.invalidResponseFormat
    }

    private func resolveVideoFromPayload(
        _ json: [String: Any],
        apiKey: String?,
        baseHost: String?,
        isOpenRouter: Bool
    ) async throws -> AIGeneratedVideo? {
        // OpenRouter completed video payload: { "unsigned_urls": [ "https://openrouter.ai/api/v1/videos/{id}/content?index=0" ] }
        if let unsignedURLs = json["unsigned_urls"] as? [String],
           let firstStr = unsignedURLs.first,
           let contentURL = URL(string: firstStr),
           let scheme = contentURL.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            let sameHost = (baseHost != nil && contentURL.host?.lowercased() == baseHost)
            return try await downloadVideo(
                from: contentURL,
                apiKey: apiKey,
                attachAuth: sameHost,
                isOpenRouter: isOpenRouter && sameHost
            )
        }

        // Check `data[0]` or top-level for b64_json or url / video_url
        let primaryObject: [String: Any] = (json["data"] as? [[String: Any]])?.first ?? json

        if let b64 = primaryObject["b64_json"] as? String, let decoded = Data(base64Encoded: b64) {
            return AIGeneratedVideo(data: decoded, remoteURL: nil, fileExtension: "mp4", statusMessage: nil)
        }

        if let urlStr = (primaryObject["url"] as? String) ?? (primaryObject["video_url"] as? String),
           let remote = URL(string: urlStr),
           let scheme = remote.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            let sameHost = (baseHost != nil && remote.host?.lowercased() == baseHost)
            if let downloaded = try? await downloadVideo(
                from: remote,
                apiKey: apiKey,
                attachAuth: sameHost,
                isOpenRouter: isOpenRouter && sameHost
            ) {
                return downloaded
            }
            let ext = remote.pathExtension.isEmpty ? "mp4" : remote.pathExtension.lowercased()
            return AIGeneratedVideo(data: nil, remoteURL: remote, fileExtension: ext, statusMessage: nil)
        }

        return nil
    }

    private func downloadVideo(
        from url: URL,
        apiKey: String?,
        attachAuth: Bool,
        isOpenRouter: Bool
    ) async throws -> AIGeneratedVideo {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 180
        if attachAuth, let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if isOpenRouter {
            req.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
            req.setValue("Biseo", forHTTPHeaderField: "X-Title")
        }

        let (videoData, resp) = try await transport.send(req)
        guard (200...299).contains(resp.statusCode), !videoData.isEmpty else {
            let message = Self.extractErrorMessage(from: videoData) ?? "Failed to download generated video."
            throw AIAgentError.httpError(statusCode: resp.statusCode, message: message)
        }

        let contentType = (resp.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let ext: String
        if contentType.contains("webm") {
            ext = "webm"
        } else if contentType.contains("quicktime") {
            ext = "mov"
        } else if contentType.contains("mp4") {
            ext = "mp4"
        } else {
            let pathExt = url.pathExtension.lowercased()
            ext = (pathExt.isEmpty || pathExt == "content") ? "mp4" : pathExt
        }
        return AIGeneratedVideo(data: videoData, remoteURL: nil, fileExtension: ext, statusMessage: nil)
    }

    /// Sends a tiny test prompt to confirm the endpoint, API key, and model work.
    public func testConnection(
        configuration: AIAgentConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> String {
        try await generateContent(
            prompt: "Reply with exactly: Connected to Biseo.",
            noteContext: nil,
            configuration: configuration,
            apiKeyOverride: apiKeyOverride
        )
    }

    /// Fetches available model IDs from the provider's models endpoint (OpenRouter, OpenAI, Ollama, Custom).
    /// Falls back gracefully to the preset's built-in `suggestedModels` when unavailable.
    public func fetchAvailableModels(
        configuration: AIAgentConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> [String] {
        guard let modelsURL = Self.modelsEndpointURL(for: configuration) else {
            return configuration.preset.suggestedModels
        }

        let apiKey: String?
        if let apiKeyOverride, !apiKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            apiKey = apiKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let account = AIAgentSettingsStore.keychainAccount(for: configuration.preset)
            apiKey = try? keyStorage.loadAPIKey(for: account)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var request = URLRequest(url: modelsURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 20

        switch configuration.wireFormat {
        case .openAICompatible:
            if let apiKey, !apiKey.isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            if configuration.preset == .openRouter {
                request.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
                request.setValue("Biseo", forHTTPHeaderField: "X-Title")
            }
        case .anthropicMessages:
            if let apiKey, !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }

        let (data, httpResponse) = try await transport.send(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            throw AIAgentError.httpError(statusCode: httpResponse.statusCode, message: message)
        }

        return Self.parseModelIDs(from: data)
    }

    /// Fetches available image or video models from the configured media provider's catalog endpoint
    /// (e.g. OpenRouter's `/api/v1/images/models` and `/api/v1/videos/models`).
    /// Falls back gracefully to the provider preset's `suggestedModels(for:)` when unavailable.
    public func fetchAvailableMediaModels(
        for capability: AIMediaCapability,
        configuration: AIAgentConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> [String] {
        let provider = (capability == .image) ? configuration.imageProvider : configuration.videoProvider
        guard let modelsURL = Self.mediaModelsEndpointURL(for: configuration, capability: capability) else {
            return provider.suggestedModels(for: capability)
        }

        let apiKey: String?
        if let apiKeyOverride, !apiKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            apiKey = apiKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            apiKey = try? resolveAPIKey(for: configuration, capability: capability, override: nil)
        }

        var request = URLRequest(url: modelsURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if modelsURL.host?.lowercased().contains("openrouter.ai") == true {
            request.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("Biseo", forHTTPHeaderField: "X-Title")
        }

        let (data, httpResponse) = try await transport.send(request)
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            throw AIAgentError.httpError(statusCode: httpResponse.statusCode, message: message)
        }

        let parsed = Self.parseModelIDs(from: data)
        return parsed.isEmpty ? provider.suggestedModels(for: capability) : parsed
    }

    public static func mediaModelsEndpointURL(
        for configuration: AIAgentConfiguration,
        capability: AIMediaCapability
    ) -> URL? {
        let endpoint = (capability == .image)
            ? configuration.resolvedImageEndpointURL
            : configuration.resolvedVideoEndpointURL
        let lower = endpoint.lowercased()

        if lower.contains("openrouter.ai") {
            switch capability {
            case .image:
                return URL(string: "https://openrouter.ai/api/v1/images/models")
            case .video:
                return URL(string: "https://openrouter.ai/api/v1/videos/models")
            }
        }
        return nil
    }

    public static func modelsEndpointURL(for configuration: AIAgentConfiguration) -> URL? {
        let trimmed = configuration.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return nil }

        if configuration.preset == .ollama {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.path = "/api/tags"
            return comps?.url
        }

        if configuration.preset == .anthropic {
            return URL(string: "https://api.anthropic.com/v1/models")
        }

        // OpenAI-compatible: replace `/chat/completions` with `/models`
        if trimmed.hasSuffix("/chat/completions") {
            let base = String(trimmed.dropLast("/chat/completions".count))
            return URL(string: base + "/models")
        }
        return nil
    }

    public static func parseModelIDs(from data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        // OpenAI / OpenRouter / Anthropic format: { "data": [ { "id": "..." } ] }
        if let items = json["data"] as? [[String: Any]] {
            let ids = items.compactMap { $0["id"] as? String }
            return Array(Set(ids)).sorted()
        }

        // Ollama format: { "models": [ { "name": "..." } ] }
        if let models = json["models"] as? [[String: Any]] {
            let names = models.compactMap { $0["name"] as? String }
            return Array(Set(names)).sorted()
        }

        return []
    }

    // MARK: - Request Construction

    public func buildRequest(
        prompt: String,
        noteContext: AINoteContext?,
        configuration: AIAgentConfiguration,
        apiKey: String?
    ) throws -> URLRequest {
        let endpointTrimmed = configuration.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: endpointTrimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw AIAgentError.invalidEndpointURL(configuration.endpointURL)
        }

        let modelTrimmed = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelTrimmed.isEmpty else {
            throw AIAgentError.emptyModel
        }

        let userMessage = Self.composeUserMessage(prompt: prompt, noteContext: noteContext)
        let systemPrompt = configuration.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        switch configuration.wireFormat {
        case .openAICompatible:
            if let apiKey, !apiKey.isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            if configuration.preset == .openRouter {
                request.setValue("https://biseo.local", forHTTPHeaderField: "HTTP-Referer")
                request.setValue("Biseo", forHTTPHeaderField: "X-Title")
            }

            var messages: [[String: String]] = []
            if !systemPrompt.isEmpty {
                messages.append(["role": "system", "content": systemPrompt])
            }
            messages.append(["role": "user", "content": userMessage])

            let payload: [String: Any] = [
                "model": modelTrimmed,
                "messages": messages
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        case .anthropicMessages:
            if let apiKey, !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

            var payload: [String: Any] = [
                "model": modelTrimmed,
                "max_tokens": 4096,
                "messages": [
                    ["role": "user", "content": userMessage]
                ]
            ]
            if !systemPrompt.isEmpty {
                payload["system"] = systemPrompt
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        }

        return request
    }

    // MARK: - Response Parsing

    public static func parseResponseText(from data: Data, wireFormat: AIWireFormat) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIAgentError.invalidResponseFormat
        }

        switch wireFormat {
        case .openAICompatible:
            guard let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any] else {
                throw AIAgentError.invalidResponseFormat
            }
            if let content = message["content"] as? String {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw AIAgentError.emptyResponse }
                return trimmed
            }
            // Some OpenAI-compatible providers return content as an array of text parts
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !joined.isEmpty else { throw AIAgentError.emptyResponse }
                return joined
            }
            throw AIAgentError.invalidResponseFormat

        case .anthropicMessages:
            guard let content = json["content"] as? [[String: Any]] else {
                throw AIAgentError.invalidResponseFormat
            }
            let textBlocks = content.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            let joined = textBlocks.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { throw AIAgentError.emptyResponse }
            return joined
        }
    }

    public static func extractErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw?.isEmpty == false ? String(raw!.prefix(240)) : nil
    }

    // MARK: - Helpers

    /// Resolves the API key for a request.
    /// When `capability` is `.image` or `.video`, checks the dedicated optional media API key first
    /// and falls back to the default AI provider API key if none is configured.
    public func resolveAPIKey(
        for configuration: AIAgentConfiguration,
        capability: AIMediaCapability? = nil,
        override: String? = nil
    ) throws -> String? {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        if let capability {
            let mediaAccount = AIAgentSettingsStore.mediaKeychainAccount(for: capability)
            if let mediaKey = try keyStorage.loadAPIKey(for: mediaAccount)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !mediaKey.isEmpty {
                return mediaKey
            }
        }

        let account = AIAgentSettingsStore.keychainAccount(for: configuration.preset)
        let candidate = try keyStorage.loadAPIKey(for: account)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if configuration.preset.requiresAPIKey && (candidate == nil || candidate!.isEmpty) {
            throw AIAgentError.missingAPIKey(configuration.preset)
        }
        return candidate
    }

    private static func composeUserMessage(prompt: String, noteContext: AINoteContext?) -> String {
        guard let ctx = noteContext else {
            return prompt
        }

        var sections: [String] = []
        sections.append("Current Note Title: \(ctx.noteTitle)")
        if !ctx.noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Keep context reasonably bounded for very large notes
            let truncatedBody = String(ctx.noteBody.prefix(12_000))
            sections.append("Current Note Content (Markdown):\n\"\"\"\n\(truncatedBody)\n\"\"\"")
        }
        if let selected = ctx.selectedText, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("Highlighted Selection:\n\"\"\"\n\(selected)\n\"\"\"")
        }
        sections.append("User Request:\n\(prompt)")
        return sections.joined(separator: "\n\n")
    }
}
