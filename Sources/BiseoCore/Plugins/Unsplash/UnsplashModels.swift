import Foundation

/// Photo orientation filter supported by the Unsplash API.
public enum UnsplashOrientation: String, Codable, CaseIterable, Identifiable, Sendable {
    case any = ""
    case landscape
    case portrait
    case squarish

    public var id: String { rawValue.isEmpty ? "any" : rawValue }

    public var displayName: String {
        switch self {
        case .any: return "Any Orientation"
        case .landscape: return "Landscape"
        case .portrait: return "Portrait"
        case .squarish: return "Square"
        }
    }
}

/// Content safety filter supported by the Unsplash API (`content_filter`).
public enum UnsplashContentFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case low
    case high

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .low: return "Standard (Low)"
        case .high: return "Strict (High)"
        }
    }
}

/// Preferred Unsplash hotlinked image resolution.
public enum UnsplashImageQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case small
    case regular
    case full

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .small: return "Small (400px)"
        case .regular: return "Regular (1080px)"
        case .full: return "Full Resolution"
        }
    }
}

/// Non-secret configuration for the Unsplash plugin.
/// The Unsplash Access Key is stored separately via `APIKeyStorage`.
public struct UnsplashConfiguration: Codable, Equatable, Sendable {
    public static let defaultBaseURL = "https://api.unsplash.com"

    public var baseURL: String
    public var orientation: UnsplashOrientation
    public var contentFilter: UnsplashContentFilter
    public var imageQuality: UnsplashImageQuality

    public init(
        baseURL: String = UnsplashConfiguration.defaultBaseURL,
        orientation: UnsplashOrientation = .any,
        contentFilter: UnsplashContentFilter = .low,
        imageQuality: UnsplashImageQuality = .regular
    ) {
        self.baseURL = baseURL
        self.orientation = orientation
        self.contentFilter = contentFilter
        self.imageQuality = imageQuality
    }

    public var resolvedBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty ? Self.defaultBaseURL : trimmed
    }

    public func isConfigured(using keyStorage: any APIKeyStorage) -> Bool {
        guard let key = try? keyStorage.loadAPIKey(for: UnsplashSettingsStore.apiKeyAccount) else {
            return false
        }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Image URL variants returned by the Unsplash API.
public struct UnsplashPhotoURLs: Equatable, Sendable {
    public let raw: String?
    public let full: String?
    public let regular: String?
    public let small: String?
    public let thumb: String?

    public init(
        raw: String? = nil,
        full: String? = nil,
        regular: String? = nil,
        small: String? = nil,
        thumb: String? = nil
    ) {
        self.raw = raw
        self.full = full
        self.regular = regular
        self.small = small
        self.thumb = thumb
    }

    public func url(for quality: UnsplashImageQuality) -> String? {
        switch quality {
        case .small:
            return small ?? regular ?? thumb ?? full ?? raw
        case .regular:
            return regular ?? full ?? small ?? raw ?? thumb
        case .full:
            return full ?? raw ?? regular ?? small ?? thumb
        }
    }

    public var previewURL: String? {
        small ?? thumb ?? regular ?? full ?? raw
    }
}

/// A photo returned by the Unsplash API.
public struct UnsplashPhoto: Equatable, Identifiable, Sendable {
    public let id: String
    public let description: String?
    public let altDescription: String?
    public let width: Int
    public let height: Int
    public let urls: UnsplashPhotoURLs
    public let downloadLocation: String?
    public let htmlURL: String?
    public let authorName: String
    public let authorUsername: String
    public let authorProfileURL: String?

    public init(
        id: String,
        description: String? = nil,
        altDescription: String? = nil,
        width: Int = 0,
        height: Int = 0,
        urls: UnsplashPhotoURLs,
        downloadLocation: String? = nil,
        htmlURL: String? = nil,
        authorName: String,
        authorUsername: String,
        authorProfileURL: String? = nil
    ) {
        self.id = id
        self.description = description
        self.altDescription = altDescription
        self.width = width
        self.height = height
        self.urls = urls
        self.downloadLocation = downloadLocation
        self.htmlURL = htmlURL
        self.authorName = authorName
        self.authorUsername = authorUsername
        self.authorProfileURL = authorProfileURL
    }

    /// Human-readable alt text suitable for Markdown image syntax.
    public var displayAltText: String {
        if let alt = altDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !alt.isEmpty {
            return alt
        }
        if let desc = description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            return desc
        }
        if !authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Unsplash photo by \(authorName)"
        }
        return "Unsplash photo"
    }

    /// Preferred original Unsplash hotlink URL for the configured quality.
    public func imageURL(for quality: UnsplashImageQuality) -> String? {
        urls.url(for: quality)
    }

    /// Resolved photographer profile URL with Unsplash UTM referral parameters.
    public var resolvedAuthorProfileURL: String {
        let base: String
        if let explicit = authorProfileURL?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            base = explicit
        } else if !authorUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = "https://unsplash.com/@\(authorUsername)"
        } else {
            base = "https://unsplash.com"
        }
        return Self.appendingReferralParams(to: base)
    }

    /// Resolved Unsplash homepage URL with UTM referral parameters.
    public static let unsplashReferralURL = "https://unsplash.com/?utm_source=biseo&utm_medium=referral"

    private static func appendingReferralParams(to urlString: String) -> String {
        guard var components = URLComponents(string: urlString) else {
            return urlString
        }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == "utm_source" }) {
            items.append(URLQueryItem(name: "utm_source", value: "biseo"))
        }
        if !items.contains(where: { $0.name == "utm_medium" }) {
            items.append(URLQueryItem(name: "utm_medium", value: "referral"))
        }
        components.queryItems = items
        return components.url?.absoluteString ?? urlString
    }
}

/// Errors produced by the Unsplash plugin and API client.
public enum UnsplashError: LocalizedError, Sendable {
    case missingAccessKey
    case emptyQuery
    case invalidEndpoint(String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse
    case noResults(String)
    case missingImageURL

    public var errorDescription: String? {
        switch self {
        case .missingAccessKey:
            return "Unsplash Access Key is not configured. Open Settings (⌘,) → Plugins → Unsplash to add your Access Key."
        case .emptyQuery:
            return "Please enter a search query for Unsplash."
        case .invalidEndpoint(let url):
            return "Invalid Unsplash API URL: \(url)"
        case .httpError(let statusCode, let message):
            return "Unsplash API error (HTTP \(statusCode)): \(message)"
        case .invalidResponse:
            return "Unexpected response format from the Unsplash API."
        case .noResults(let query):
            return "No Unsplash photos found for \"\(query)\"."
        case .missingImageURL:
            return "The selected Unsplash photo does not include a valid image URL."
        }
    }
}

/// Persists `UnsplashConfiguration` in `UserDefaults` (device-local, never saved into Markdown vault files).
public enum UnsplashSettingsStore {
    private static let configKey = "biseo.plugin.unsplash.configuration"
    public static let apiKeyAccount = "plugin.unsplash.access-key"

    public static func loadConfiguration(from userDefaults: UserDefaults = .standard) -> UnsplashConfiguration {
        guard let data = userDefaults.data(forKey: configKey),
              let decoded = try? JSONDecoder().decode(UnsplashConfiguration.self, from: data) else {
            return UnsplashConfiguration()
        }
        return decoded
    }

    public static func saveConfiguration(_ config: UnsplashConfiguration, to userDefaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(config) {
            userDefaults.set(data, forKey: configKey)
        }
    }
}
