import Foundation

/// Supported cloud storage synchronization backends.
public enum CloudSyncProviderType: String, Codable, CaseIterable, Identifiable, Sendable {
    case folder
    case s3
    case webdav

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .folder:
            return "iCloud Drive / Folder"
        case .s3:
            return "S3-Compatible"
        case .webdav:
            return "WebDAV"
        }
    }

    public var subtitle: String {
        switch self {
        case .folder:
            return "Sync with iCloud Drive, Dropbox, Google Drive, or any local/network folder."
        case .s3:
            return "Sync with AWS S3, Cloudflare R2, Backblaze B2, MinIO, or any S3-compatible bucket."
        case .webdav:
            return "Sync with Nextcloud, OwnCloud, Fastmail, Synology NAS, or any WebDAV server."
        }
    }

    public var systemImage: String {
        switch self {
        case .folder:
            return "icloud"
        case .s3:
            return "externaldrive.connected.to.line.below"
        case .webdav:
            return "server.rack"
        }
    }
}

/// Strategy used when the same file has been modified both locally and remotely since the last sync.
public enum CloudSyncConflictPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case keepBoth
    case preferNewest
    case preferLocal
    case preferRemote

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .keepBoth:
            return "Keep Both (Conflict Copy)"
        case .preferNewest:
            return "Newest Modified Wins"
        case .preferLocal:
            return "Local Always Wins"
        case .preferRemote:
            return "Remote Always Wins"
        }
    }

    public var description: String {
        switch self {
        case .keepBoth:
            return "Keeps your local file and saves the remote version alongside it as a conflict copy."
        case .preferNewest:
            return "Automatically keeps whichever version has the newer modification timestamp."
        case .preferLocal:
            return "Overwrites the remote file with your local copy."
        case .preferRemote:
            return "Overwrites your local file with the remote copy."
        }
    }
}

/// Curated endpoint presets for S3-compatible providers.
public enum S3ProviderPreset: String, CaseIterable, Identifiable, Sendable {
    case awsS3
    case cloudflareR2
    case backblazeB2
    case minioCustom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .awsS3: return "AWS S3"
        case .cloudflareR2: return "Cloudflare R2"
        case .backblazeB2: return "Backblaze B2"
        case .minioCustom: return "MinIO / Custom"
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .awsS3: return "https://s3.us-east-1.amazonaws.com"
        case .cloudflareR2: return "https://<account-id>.r2.cloudflarestorage.com"
        case .backblazeB2: return "https://s3.us-west-004.backblazeb2.com"
        case .minioCustom: return "https://s3.example.com"
        }
    }

    public var defaultRegion: String {
        switch self {
        case .awsS3: return "us-east-1"
        case .cloudflareR2: return "auto"
        case .backblazeB2: return "us-west-004"
        case .minioCustom: return "us-east-1"
        }
    }

    public var defaultUsePathStyle: Bool {
        true
    }
}

/// Persistent user configuration for Cloud Sync (non-secret fields).
/// Secrets (S3 access keys, WebDAV passwords) are stored separately via `APIKeyStorage`.
public struct CloudSyncConfiguration: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var provider: CloudSyncProviderType
    public var autoSyncEnabled: Bool
    public var autoSyncIntervalMinutes: Int
    public var syncOnLaunch: Bool
    public var conflictPolicy: CloudSyncConflictPolicy

    // Folder / iCloud Drive
    public var folderPath: String

    // S3-Compatible
    public var s3Endpoint: String
    public var s3Region: String
    public var s3Bucket: String
    public var s3Prefix: String
    public var s3UsePathStyle: Bool

    // WebDAV
    public var webdavBaseURL: String
    public var webdavUsername: String

    public init(
        isEnabled: Bool = false,
        provider: CloudSyncProviderType = .folder,
        autoSyncEnabled: Bool = true,
        autoSyncIntervalMinutes: Int = 5,
        syncOnLaunch: Bool = true,
        conflictPolicy: CloudSyncConflictPolicy = .keepBoth,
        folderPath: String = "",
        s3Endpoint: String = "https://s3.us-east-1.amazonaws.com",
        s3Region: String = "us-east-1",
        s3Bucket: String = "",
        s3Prefix: String = "biseo",
        s3UsePathStyle: Bool = true,
        webdavBaseURL: String = "",
        webdavUsername: String = ""
    ) {
        self.isEnabled = isEnabled
        self.provider = provider
        self.autoSyncEnabled = autoSyncEnabled
        self.autoSyncIntervalMinutes = autoSyncIntervalMinutes
        self.syncOnLaunch = syncOnLaunch
        self.conflictPolicy = conflictPolicy
        self.folderPath = folderPath
        self.s3Endpoint = s3Endpoint
        self.s3Region = s3Region
        self.s3Bucket = s3Bucket
        self.s3Prefix = s3Prefix
        self.s3UsePathStyle = s3UsePathStyle
        self.webdavBaseURL = webdavBaseURL
        self.webdavUsername = webdavUsername
    }

    public var clampedAutoSyncIntervalMinutes: Int {
        min(max(autoSyncIntervalMinutes, 1), 120)
    }

    public var normalizedS3Prefix: String {
        var trimmed = s3Prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("/") { trimmed.removeFirst() }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
    }

    public var isConfigured: Bool {
        switch provider {
        case .folder:
            return !folderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .s3:
            return !s3Endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !s3Bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !s3Region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .webdav:
            return !webdavBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

/// Well-known credential account identifiers for `APIKeyStorage`.
public enum CloudSyncSecretKey: String, CaseIterable, Sendable {
    case s3AccessKeyID = "cloudsync.s3.accessKeyID"
    case s3SecretAccessKey = "cloudsync.s3.secretAccessKey"
    case webdavPassword = "cloudsync.webdav.password"
}

/// Loads and persists `CloudSyncConfiguration` in `UserDefaults`.
public enum CloudSyncSettingsStore {
    public static let configurationDefaultsKey = "biseo.cloudSync.configuration.v1"

    public static func loadConfiguration(userDefaults: UserDefaults = .standard) -> CloudSyncConfiguration {
        guard let data = userDefaults.data(forKey: configurationDefaultsKey),
              let decoded = try? JSONDecoder().decode(CloudSyncConfiguration.self, from: data) else {
            return CloudSyncConfiguration()
        }
        return decoded
    }

    public static func saveConfiguration(
        _ configuration: CloudSyncConfiguration,
        userDefaults: UserDefaults = .standard
    ) {
        if let encoded = try? JSONEncoder().encode(configuration) {
            userDefaults.set(encoded, forKey: configurationDefaultsKey)
        }
    }

    /// Standard macOS iCloud Drive folder path (`~/Library/Mobile Documents/com~apple~CloudDocs/Biseo`).
    public static func defaultICloudDriveVaultURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Mobile Documents", isDirectory: true)
            .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
            .appendingPathComponent("Biseo", isDirectory: true)
    }

    /// Returns whether the user's macOS iCloud Drive root directory exists on disk.
    public static func isICloudDriveAvailable() -> Bool {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) && isDir.boolValue
    }
}

/// Metadata for a single file reported by a remote `CloudSyncProvider`.
public struct CloudSyncRemoteEntry: Equatable, Hashable, Sendable {
    public let relativePath: String
    public let size: Int64
    public let modifiedAt: Date
    public let etag: String?

    public init(
        relativePath: String,
        size: Int64,
        modifiedAt: Date,
        etag: String? = nil
    ) {
        self.relativePath = relativePath
        self.size = size
        self.modifiedAt = modifiedAt
        self.etag = etag
    }
}

/// Baseline record for one synced file, stored locally in `.biseo/cloud-sync-state.json`.
public struct CloudSyncFileRecord: Codable, Equatable, Sendable {
    public var relativePath: String
    public var localSHA256: String
    public var remoteETag: String?
    public var localModifiedAt: Date
    public var remoteModifiedAt: Date
    public var size: Int64

    public init(
        relativePath: String,
        localSHA256: String,
        remoteETag: String? = nil,
        localModifiedAt: Date,
        remoteModifiedAt: Date,
        size: Int64
    ) {
        self.relativePath = relativePath
        self.localSHA256 = localSHA256
        self.remoteETag = remoteETag
        self.localModifiedAt = localModifiedAt
        self.remoteModifiedAt = remoteModifiedAt
        self.size = size
    }
}

/// Per-device sync baseline persisted locally (excluded from remote sync).
public struct CloudSyncState: Codable, Equatable, Sendable {
    public static let relativePath = ".biseo/cloud-sync-state.json"

    public var schemaVersion: Int
    public var deviceID: String
    public var lastSyncAt: Date?
    public var entries: [String: CloudSyncFileRecord]

    public init(
        schemaVersion: Int = 1,
        deviceID: String = UUID().uuidString,
        lastSyncAt: Date? = nil,
        entries: [String: CloudSyncFileRecord] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.deviceID = deviceID
        self.lastSyncAt = lastSyncAt
        self.entries = entries
    }
}

/// Summary returned after completing a sync pass.
public struct CloudSyncReport: Equatable, Sendable {
    public let uploaded: [String]
    public let downloaded: [String]
    public let deletedLocal: [String]
    public let deletedRemote: [String]
    public let conflicts: [String]
    public let unchangedCount: Int
    public let syncedAt: Date

    public init(
        uploaded: [String] = [],
        downloaded: [String] = [],
        deletedLocal: [String] = [],
        deletedRemote: [String] = [],
        conflicts: [String] = [],
        unchangedCount: Int = 0,
        syncedAt: Date = Date()
    ) {
        self.uploaded = uploaded
        self.downloaded = downloaded
        self.deletedLocal = deletedLocal
        self.deletedRemote = deletedRemote
        self.conflicts = conflicts
        self.unchangedCount = unchangedCount
        self.syncedAt = syncedAt
    }

    public var hasChanges: Bool {
        !uploaded.isEmpty || !downloaded.isEmpty || !deletedLocal.isEmpty || !deletedRemote.isEmpty || !conflicts.isEmpty
    }

    public var summaryText: String {
        var parts: [String] = []
        if !uploaded.isEmpty { parts.append("\(uploaded.count) uploaded") }
        if !downloaded.isEmpty { parts.append("\(downloaded.count) downloaded") }
        if !deletedLocal.isEmpty { parts.append("\(deletedLocal.count) deleted locally") }
        if !deletedRemote.isEmpty { parts.append("\(deletedRemote.count) deleted remotely") }
        if !conflicts.isEmpty { parts.append("\(conflicts.count) conflict(s)") }
        if parts.isEmpty {
            return "Cloud sync up to date (\(unchangedCount) file\(unchangedCount == 1 ? "" : "s"))."
        }
        return "Cloud synced: " + parts.joined(separator: ", ") + "."
    }
}

/// Errors thrown by cloud sync providers and the sync engine.
public enum CloudSyncError: LocalizedError, Sendable {
    case notConfigured(String)
    case missingCredentials(String)
    case invalidEndpoint(String)
    case invalidRelativePath(String)
    case folderMatchesVaultRoot
    case httpError(statusCode: Int, message: String)
    case invalidResponse(String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let detail):
            return "Cloud sync is not configured: \(detail)"
        case .missingCredentials(let detail):
            return "Missing cloud sync credentials: \(detail)"
        case .invalidEndpoint(let url):
            return "Invalid cloud sync endpoint URL: \(url)"
        case .invalidRelativePath(let path):
            return "Unsafe or invalid sync path: \(path)"
        case .folderMatchesVaultRoot:
            return "The sync target folder cannot be the same as (or inside) your active vault folder."
        case .httpError(let statusCode, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Cloud sync server returned HTTP \(statusCode)."
            }
            return "Cloud sync server returned HTTP \(statusCode): \(String(trimmed.prefix(240)))"
        case .invalidResponse(let detail):
            return "Unexpected cloud sync response: \(detail)"
        case .networkError(let detail):
            return "Cloud sync network error: \(detail)"
        }
    }
}
