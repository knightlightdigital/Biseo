import Foundation

/// SafeSearch filtering level supported by the Brave Web Search API.
public enum BraveSafeSearch: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case moderate
    case strict

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .moderate: return "Moderate"
        case .strict: return "Strict"
        }
    }
}

/// Optional freshness filter supported by the Brave Web Search API.
public enum BraveSearchFreshness: String, Codable, CaseIterable, Identifiable, Sendable {
    case any = ""
    case day = "pd"
    case week = "pw"
    case month = "pm"
    case year = "py"

    public var id: String { rawValue.isEmpty ? "any" : rawValue }

    public var displayName: String {
        switch self {
        case .any: return "Any Time"
        case .day: return "Past 24 Hours"
        case .week: return "Past Week"
        case .month: return "Past Month"
        case .year: return "Past Year"
        }
    }
}

/// Non-secret configuration for the Brave Search plugin.
/// The API key is stored separately via `APIKeyStorage`.
public struct BraveSearchConfiguration: Codable, Equatable, Sendable {
    public static let defaultEndpointURL = "https://api.search.brave.com/res/v1/web/search"

    public var endpointURL: String
    public var resultCount: Int
    public var safeSearch: BraveSafeSearch
    public var freshness: BraveSearchFreshness
    public var country: String

    public init(
        endpointURL: String = BraveSearchConfiguration.defaultEndpointURL,
        resultCount: Int = 5,
        safeSearch: BraveSafeSearch = .moderate,
        freshness: BraveSearchFreshness = .any,
        country: String = ""
    ) {
        self.endpointURL = endpointURL
        self.resultCount = min(max(resultCount, 1), 20)
        self.safeSearch = safeSearch
        self.freshness = freshness
        self.country = country
    }

    public var clampedResultCount: Int {
        min(max(resultCount, 1), 20)
    }

    public var resolvedEndpointURL: String {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultEndpointURL : trimmed
    }

    public func isConfigured(using keyStorage: any APIKeyStorage) -> Bool {
        guard let key = try? keyStorage.loadAPIKey(for: BraveSearchSettingsStore.apiKeyAccount) else {
            return false
        }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A single web search result returned by Brave Search.
public struct BraveSearchResult: Equatable, Identifiable, Sendable {
    public var id: String { url }
    public let title: String
    public let url: String
    public let description: String
    public let age: String?

    public init(title: String, url: String, description: String, age: String? = nil) {
        self.title = title
        self.url = url
        self.description = description
        self.age = age
    }
}

public enum BraveSearchError: LocalizedError, Sendable {
    case missingAPIKey
    case emptyQuery
    case invalidEndpoint(String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Brave Search API key is not configured. Open Settings (⌘,) → Plugins → Brave Search to add your API key."
        case .emptyQuery:
            return "Please enter a search query."
        case .invalidEndpoint(let url):
            return "Invalid Brave Search endpoint URL: \(url)"
        case .httpError(let statusCode, let message):
            return "Brave Search error (HTTP \(statusCode)): \(message)"
        case .invalidResponse:
            return "Unexpected response format from Brave Search API."
        }
    }
}

/// Persists `BraveSearchConfiguration` in `UserDefaults` (device-local, never saved into Markdown vault files).
public enum BraveSearchSettingsStore {
    private static let configKey = "biseo.plugin.brave-search.configuration"
    public static let apiKeyAccount = "plugin.brave-search.api-key"

    public static func loadConfiguration(from userDefaults: UserDefaults = .standard) -> BraveSearchConfiguration {
        guard let data = userDefaults.data(forKey: configKey),
              let decoded = try? JSONDecoder().decode(BraveSearchConfiguration.self, from: data) else {
            return BraveSearchConfiguration()
        }
        return decoded
    }

    public static func saveConfiguration(_ config: BraveSearchConfiguration, to userDefaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(config) {
            userDefaults.set(data, forKey: configKey)
        }
    }
}
