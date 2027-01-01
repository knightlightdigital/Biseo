import Foundation

/// Transport abstraction for Unsplash HTTP requests (injectable for unit tests).
public protocol UnsplashHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionUnsplashTransport: UnsplashHTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UnsplashError.invalidResponse
        }
        return (data, http)
    }
}

/// Client for the Unsplash REST API (`Authorization: Client-ID <access_key>`).
public final class UnsplashClient: Sendable {
    private let transport: any UnsplashHTTPTransport
    private let keyStorage: any APIKeyStorage

    public init(
        transport: any UnsplashHTTPTransport = URLSessionUnsplashTransport(),
        keyStorage: any APIKeyStorage = DefaultAPIKeyStorage()
    ) {
        self.transport = transport
        self.keyStorage = keyStorage
    }

    /// Searches Unsplash photos matching `query`.
    public func searchPhotos(
        query: String,
        configuration: UnsplashConfiguration,
        perPage: Int = 12,
        page: Int = 1,
        orientationOverride: UnsplashOrientation? = nil,
        accessKeyOverride: String? = nil
    ) async throws -> [UnsplashPhoto] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            throw UnsplashError.emptyQuery
        }

        let accessKey = try resolveAccessKey(override: accessKeyOverride)
        let endpointString = "\(configuration.resolvedBaseURL)/search/photos"
        guard var components = URLComponents(string: endpointString) else {
            throw UnsplashError.invalidEndpoint(endpointString)
        }

        let clampedPerPage = min(max(perPage, 1), 30)
        let clampedPage = max(page, 1)
        let effectiveOrientation = orientationOverride ?? configuration.orientation

        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "query", value: trimmedQuery))
        queryItems.append(URLQueryItem(name: "per_page", value: String(clampedPerPage)))
        queryItems.append(URLQueryItem(name: "page", value: String(clampedPage)))
        queryItems.append(URLQueryItem(name: "content_filter", value: configuration.contentFilter.rawValue))
        if effectiveOrientation != .any {
            queryItems.append(URLQueryItem(name: "orientation", value: effectiveOrientation.rawValue))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw UnsplashError.invalidEndpoint(endpointString)
        }

        let request = makeAuthorizedAPIRequest(url: url, accessKey: accessKey)
        let (data, http) = try await transport.send(request)
        guard (200..<300).contains(http.statusCode) else {
            throw UnsplashError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: data)
            )
        }

        return try Self.parseSearchResults(from: data)
    }

    /// Fetches a random photo from Unsplash, optionally filtered by `query`.
    public func randomPhoto(
        query: String? = nil,
        configuration: UnsplashConfiguration,
        orientationOverride: UnsplashOrientation? = nil,
        accessKeyOverride: String? = nil
    ) async throws -> UnsplashPhoto {
        let accessKey = try resolveAccessKey(override: accessKeyOverride)
        let endpointString = "\(configuration.resolvedBaseURL)/photos/random"
        guard var components = URLComponents(string: endpointString) else {
            throw UnsplashError.invalidEndpoint(endpointString)
        }

        let effectiveOrientation = orientationOverride ?? configuration.orientation
        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "content_filter", value: configuration.contentFilter.rawValue))
        if let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            queryItems.append(URLQueryItem(name: "query", value: trimmed))
        }
        if effectiveOrientation != .any {
            queryItems.append(URLQueryItem(name: "orientation", value: effectiveOrientation.rawValue))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw UnsplashError.invalidEndpoint(endpointString)
        }

        let request = makeAuthorizedAPIRequest(url: url, accessKey: accessKey)
        let (data, http) = try await transport.send(request)
        guard (200..<300).contains(http.statusCode) else {
            throw UnsplashError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: data)
            )
        }

        return try Self.parseSinglePhoto(from: data)
    }

    /// Triggers Unsplash's `links.download_location` endpoint as required by Unsplash API guidelines
    /// whenever a user selects or inserts a photo.
    ///
    /// Only sends the `Authorization: Client-ID` header if `download_location` matches the configured API host.
    @discardableResult
    public func triggerDownload(
        for photo: UnsplashPhoto,
        configuration: UnsplashConfiguration,
        accessKeyOverride: String? = nil
    ) async -> Bool {
        guard let downloadLocation = photo.downloadLocation,
              let trackingURL = URL(string: downloadLocation),
              let accessKey = try? resolveAccessKey(override: accessKeyOverride) else {
            return false
        }

        let apiHost = URL(string: configuration.resolvedBaseURL)?.host?.lowercased()
        let trackingHost = trackingURL.host?.lowercased()
        guard let apiHost, apiHost == trackingHost else {
            return false
        }

        let trackingRequest = makeAuthorizedAPIRequest(url: trackingURL, accessKey: accessKey)
        do {
            let (_, http) = try await transport.send(trackingRequest)
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }

    /// Verifies the configured Access Key against the Unsplash API.
    public func testConnection(
        configuration: UnsplashConfiguration,
        accessKeyOverride: String? = nil
    ) async throws -> String {
        let photos = try await searchPhotos(
            query: "nature",
            configuration: configuration,
            perPage: 1,
            page: 1,
            accessKeyOverride: accessKeyOverride
        )
        let noun = photos.count == 1 ? "photo" : "photos"
        return "Connected to Unsplash (\(photos.count) \(noun) returned)."
    }

    // MARK: - Markdown & Attribution Formatting

    public static func formatAttribution(for photo: UnsplashPhoto) -> String {
        let safeAuthor = sanitizeMarkdownText(photo.authorName.isEmpty ? photo.authorUsername : photo.authorName)
        let authorLabel = safeAuthor.isEmpty ? "Unsplash Contributor" : safeAuthor
        return "_Photo by [\(authorLabel)](\(photo.resolvedAuthorProfileURL)) on [Unsplash](\(UnsplashPhoto.unsplashReferralURL))_"
    }

    /// Formats a compliant hotlinked Unsplash Markdown image with mandatory photographer and Unsplash attribution.
    public static func formatHotlinkedImageMarkdown(
        for photo: UnsplashPhoto,
        quality: UnsplashImageQuality
    ) throws -> String {
        guard let hotlinkURL = photo.imageURL(for: quality), !hotlinkURL.isEmpty else {
            throw UnsplashError.missingImageURL
        }
        let safeAlt = sanitizeMarkdownText(photo.displayAltText)
        let imageLine = "![\(safeAlt)](\(hotlinkURL))"
        return "\(imageLine)\n\(formatAttribution(for: photo))"
    }

    // MARK: - Private Helpers

    private func makeAuthorizedAPIRequest(url: URL, accessKey: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("v1", forHTTPHeaderField: "Accept-Version")
        request.setValue("Client-ID \(accessKey)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func resolveAccessKey(override: String?) throws -> String {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let stored = try keyStorage.loadAPIKey(for: UnsplashSettingsStore.apiKeyAccount) {
            let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        throw UnsplashError.missingAccessKey
    }

    private static func parseSearchResults(from data: Data) throws -> [UnsplashPhoto] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawResults = root["results"] as? [[String: Any]] else {
            throw UnsplashError.invalidResponse
        }
        return rawResults.compactMap(parsePhoto(from:))
    }

    private static func parseSinglePhoto(from data: Data) throws -> UnsplashPhoto {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let photo = parsePhoto(from: root) else {
            throw UnsplashError.invalidResponse
        }
        return photo
    }

    private static func parsePhoto(from item: [String: Any]) -> UnsplashPhoto? {
        guard let id = item["id"] as? String, !id.isEmpty,
              let rawURLs = item["urls"] as? [String: Any] else {
            return nil
        }

        let urls = UnsplashPhotoURLs(
            raw: rawURLs["raw"] as? String,
            full: rawURLs["full"] as? String,
            regular: rawURLs["regular"] as? String,
            small: rawURLs["small"] as? String,
            thumb: rawURLs["thumb"] as? String
        )

        let links = item["links"] as? [String: Any]
        let user = item["user"] as? [String: Any]
        let userLinks = user?["links"] as? [String: Any]

        return UnsplashPhoto(
            id: id,
            description: item["description"] as? String,
            altDescription: item["alt_description"] as? String,
            width: item["width"] as? Int ?? 0,
            height: item["height"] as? Int ?? 0,
            urls: urls,
            downloadLocation: links?["download_location"] as? String,
            htmlURL: links?["html"] as? String,
            authorName: (user?["name"] as? String) ?? "",
            authorUsername: (user?["username"] as? String) ?? "",
            authorProfileURL: userLinks?["html"] as? String
        )
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errors = json["errors"] as? [String], !errors.isEmpty {
                return errors.joined(separator: "; ")
            }
            if let error = json["error"] as? String, !error.isEmpty {
                return error
            }
            if let message = json["message"] as? String, !message.isEmpty {
                return message
            }
        }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Request failed." : String(text.prefix(240))
    }

    private static func sanitizeMarkdownText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
