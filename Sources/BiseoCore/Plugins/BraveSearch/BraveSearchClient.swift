import Foundation

/// Transport abstraction for Brave Search HTTP requests (injectable for unit tests).
public protocol BraveSearchHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionBraveSearchTransport: BraveSearchHTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BraveSearchError.invalidResponse
        }
        return (data, http)
    }
}

/// Client for the Brave Web Search REST API (`X-Subscription-Token` authentication).
public final class BraveSearchClient: Sendable {
    private let transport: any BraveSearchHTTPTransport
    private let keyStorage: any APIKeyStorage

    public init(
        transport: any BraveSearchHTTPTransport = URLSessionBraveSearchTransport(),
        keyStorage: any APIKeyStorage = DefaultAPIKeyStorage()
    ) {
        self.transport = transport
        self.keyStorage = keyStorage
    }

    public func search(
        query: String,
        configuration: BraveSearchConfiguration,
        countOverride: Int? = nil,
        apiKeyOverride: String? = nil
    ) async throws -> [BraveSearchResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            throw BraveSearchError.emptyQuery
        }

        let apiKey = try resolveAPIKey(override: apiKeyOverride)
        let endpointString = configuration.resolvedEndpointURL
        guard var components = URLComponents(string: endpointString) else {
            throw BraveSearchError.invalidEndpoint(endpointString)
        }

        let count = min(max(countOverride ?? configuration.clampedResultCount, 1), 20)
        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "q", value: trimmedQuery))
        queryItems.append(URLQueryItem(name: "count", value: String(count)))
        queryItems.append(URLQueryItem(name: "safesearch", value: configuration.safeSearch.rawValue))

        if configuration.freshness != .any {
            queryItems.append(URLQueryItem(name: "freshness", value: configuration.freshness.rawValue))
        }

        let country = configuration.country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !country.isEmpty {
            queryItems.append(URLQueryItem(name: "country", value: country))
        }

        components.queryItems = queryItems
        guard let url = components.url else {
            throw BraveSearchError.invalidEndpoint(endpointString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "X-Subscription-Token")

        let (data, http) = try await transport.send(request)
        guard (200..<300).contains(http.statusCode) else {
            throw BraveSearchError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: data)
            )
        }

        return try Self.parseResults(from: data)
    }

    public func testConnection(
        configuration: BraveSearchConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> String {
        let results = try await search(
            query: "Brave Search",
            configuration: configuration,
            countOverride: 1,
            apiKeyOverride: apiKeyOverride
        )
        let noun = results.count == 1 ? "result" : "results"
        return "Connected to Brave Search (\(results.count) \(noun) returned)."
    }

    public static func formatResultsAsMarkdown(query: String, results: [BraveSearchResult]) -> String {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !results.isEmpty else {
            return "> No Brave Search results found for \"\(trimmedQuery)\"."
        }

        var lines: [String] = ["### Brave Search: \(trimmedQuery)", ""]
        for (index, result) in results.enumerated() {
            let safeTitle = sanitizeMarkdownLinkLabel(result.title.isEmpty ? result.url : result.title)
            var header = "\(index + 1). **[\(safeTitle)](\(result.url))**"
            if let age = result.age?.trimmingCharacters(in: .whitespacesAndNewlines), !age.isEmpty {
                header += " _(\(age))_"
            }
            lines.append(header)
            if !result.description.isEmpty {
                lines.append("   \(result.description)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func formatTopResultAsLink(_ result: BraveSearchResult) -> String {
        let safeTitle = sanitizeMarkdownLinkLabel(result.title.isEmpty ? result.url : result.title)
        return "[\(safeTitle)](\(result.url))"
    }

    // MARK: - Private Helpers

    private func resolveAPIKey(override: String?) throws -> String {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let stored = try keyStorage.loadAPIKey(for: BraveSearchSettingsStore.apiKeyAccount) {
            let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        throw BraveSearchError.missingAPIKey
    }

    private static func parseResults(from data: Data) throws -> [BraveSearchResult] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BraveSearchError.invalidResponse
        }
        guard let web = root["web"] as? [String: Any] else {
            // Brave returns valid JSON without `web` when there are zero web matches
            if root["query"] != nil || root["type"] != nil {
                return []
            }
            throw BraveSearchError.invalidResponse
        }
        let rawResults = web["results"] as? [[String: Any]] ?? []
        return rawResults.compactMap { item -> BraveSearchResult? in
            guard let url = item["url"] as? String, !url.isEmpty else { return nil }
            let rawTitle = (item["title"] as? String) ?? url
            let rawDesc = (item["description"] as? String) ?? ""
            let age = item["age"] as? String
            return BraveSearchResult(
                title: cleanHTML(rawTitle),
                url: url,
                description: cleanHTML(rawDesc),
                age: age
            )
        }
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorObj = json["error"] as? [String: Any] {
                if let detail = errorObj["detail"] as? String, !detail.isEmpty {
                    return detail
                }
                if let message = errorObj["message"] as? String, !message.isEmpty {
                    return message
                }
            }
            if let message = json["message"] as? String, !message.isEmpty {
                return message
            }
        }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Request failed." : String(text.prefix(240))
    }

    private static func cleanHTML(_ input: String) -> String {
        var result = input.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&amp;", "&"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&nbsp;", " ")
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sanitizeMarkdownLinkLabel(_ label: String) -> String {
        label
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
    }
}
