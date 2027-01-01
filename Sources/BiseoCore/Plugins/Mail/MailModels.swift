import Foundation

/// An attachment exported from an Apple Mail message.
public struct CapturedEmailAttachment: Equatable, Hashable, Sendable {
    public let fileName: String
    public let mimeType: String?
    /// Temporary file URL on disk where the attachment was exported (cleaned up after import).
    public let tempFileURL: URL?

    public init(
        fileName: String,
        mimeType: String? = nil,
        tempFileURL: URL? = nil
    ) {
        self.fileName = fileName
        self.mimeType = mimeType
        self.tempFileURL = tempFileURL
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp"
    ]

    public var fileExtension: String {
        (fileName as NSString).pathExtension.lowercased()
    }

    public var isImage: Bool {
        if let mime = mimeType?.lowercased(), mime.hasPrefix("image/") {
            return Self.imageExtensions.contains(fileExtension) || fileExtension.isEmpty
        }
        return Self.imageExtensions.contains(fileExtension)
    }
}

/// Normalized representation of an email message captured from Apple Mail.
public struct CapturedEmail: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    /// RFC-5322 Message-ID header value (with or without enclosing angle brackets).
    public let messageID: String
    public let subject: String
    public let sender: String
    public let recipients: [String]
    public let ccRecipients: [String]
    public let dateReceived: Date?
    public let dateSent: Date?
    public let mailboxName: String?
    public let accountName: String?
    public let bodyText: String
    public let attachments: [CapturedEmailAttachment]

    public init(
        id: String? = nil,
        messageID: String = "",
        subject: String,
        sender: String,
        recipients: [String] = [],
        ccRecipients: [String] = [],
        dateReceived: Date? = nil,
        dateSent: Date? = nil,
        mailboxName: String? = nil,
        accountName: String? = nil,
        bodyText: String,
        attachments: [CapturedEmailAttachment] = []
    ) {
        let trimmedMessageID = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.messageID = trimmedMessageID
        self.id = id ?? (trimmedMessageID.isEmpty ? UUID().uuidString : trimmedMessageID)
        self.subject = subject
        self.sender = sender
        self.recipients = recipients
        self.ccRecipients = ccRecipients
        self.dateReceived = dateReceived
        self.dateSent = dateSent
        self.mailboxName = mailboxName
        self.accountName = accountName
        self.bodyText = bodyText
        self.attachments = attachments
    }

    /// The primary timestamp associated with this email (prefers received date, falls back to sent date).
    public var displayDate: Date? {
        dateReceived ?? dateSent
    }

    /// Normalized Message-ID enclosed in `<...>` when non-empty.
    public var normalizedMessageID: String? {
        let trimmed = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("<") && trimmed.hasSuffix(">") {
            return trimmed
        }
        return "<\(trimmed)>"
    }

    /// Clickable `message://` deep link that opens this exact email in Apple Mail on macOS.
    public var mailDeepLinkURLString: String? {
        guard let normalized = normalizedMessageID else { return nil }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "<>")
        let encoded = normalized.addingPercentEncoding(withAllowedCharacters: allowed) ?? normalized
        return "message://\(encoded)"
    }
}

/// A mailbox (folder) in macOS Mail.app.
public struct MailMailbox: Identifiable, Equatable, Hashable, Sendable {
    public let name: String
    public let accountName: String?

    public var id: String {
        "\(accountName ?? "")::\(name)"
    }

    public var displayName: String {
        if let accountName, !accountName.isEmpty {
            return "\(accountName) / \(name)"
        }
        return "On My Mac / \(name)"
    }

    public init(name: String, accountName: String? = nil) {
        self.name = name
        self.accountName = accountName?.isEmpty == true ? nil : accountName
    }
}

/// Non-secret user preferences for the Apple Mail plugin.
public struct MailConfiguration: Codable, Equatable, Sendable {
    /// Vault folder where captured email notes are saved (default `"Email"`). Empty string saves to vault root.
    public var targetFolder: String
    /// Default tags applied to captured email notes (default `["email"]`).
    public var defaultTags: [String]
    /// When `true`, saves email attachments into `attachments/` (images) and `files/Email/` (other files).
    public var includeAttachments: Bool
    /// When `true`, includes a clickable `message://` link back to the original email in Apple Mail.
    public var includeMailDeepLink: Bool
    /// When `true`, skips creating a duplicate note if the same `Message-ID` was already captured in this vault.
    public var deduplicateByMessageID: Bool
    /// When `true`, automatically opens the newly captured note in Biseo.
    public var openCapturedNote: Bool
    /// Name of the Apple Mail mailbox to watch for automatic capture (e.g., `"Biseo"`). Empty disables watched-mailbox sync.
    public var watchedMailboxName: String
    /// Optional Apple Mail account name containing `watchedMailboxName` (`nil` for On My Mac or any matching account).
    public var watchedAccountName: String?
    /// When `true`, periodically polls `watchedMailboxName` while Biseo is open.
    public var watchedMailboxAutoSyncEnabled: Bool
    /// Polling interval in minutes for watched-mailbox auto-sync (clamped to 1...60).
    public var watchedMailboxSyncIntervalMinutes: Int
    /// Maximum number of newest messages inspected per watched-mailbox sync pass (clamped to 1...200).
    public var watchedMailboxMaxMessages: Int

    public init(
        targetFolder: String = "Email",
        defaultTags: [String] = ["email"],
        includeAttachments: Bool = true,
        includeMailDeepLink: Bool = true,
        deduplicateByMessageID: Bool = true,
        openCapturedNote: Bool = true,
        watchedMailboxName: String = "",
        watchedAccountName: String? = nil,
        watchedMailboxAutoSyncEnabled: Bool = false,
        watchedMailboxSyncIntervalMinutes: Int = 5,
        watchedMailboxMaxMessages: Int = 25
    ) {
        self.targetFolder = targetFolder
        self.defaultTags = defaultTags
        self.includeAttachments = includeAttachments
        self.includeMailDeepLink = includeMailDeepLink
        self.deduplicateByMessageID = deduplicateByMessageID
        self.openCapturedNote = openCapturedNote
        self.watchedMailboxName = watchedMailboxName
        self.watchedAccountName = watchedAccountName?.isEmpty == true ? nil : watchedAccountName
        self.watchedMailboxAutoSyncEnabled = watchedMailboxAutoSyncEnabled
        self.watchedMailboxSyncIntervalMinutes = min(max(watchedMailboxSyncIntervalMinutes, 1), 60)
        self.watchedMailboxMaxMessages = min(max(watchedMailboxMaxMessages, 1), 200)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.targetFolder = try container.decodeIfPresent(String.self, forKey: .targetFolder) ?? "Email"
        self.defaultTags = try container.decodeIfPresent([String].self, forKey: .defaultTags) ?? ["email"]
        self.includeAttachments = try container.decodeIfPresent(Bool.self, forKey: .includeAttachments) ?? true
        self.includeMailDeepLink = try container.decodeIfPresent(Bool.self, forKey: .includeMailDeepLink) ?? true
        self.deduplicateByMessageID = try container.decodeIfPresent(Bool.self, forKey: .deduplicateByMessageID) ?? true
        self.openCapturedNote = try container.decodeIfPresent(Bool.self, forKey: .openCapturedNote) ?? true
        self.watchedMailboxName = try container.decodeIfPresent(String.self, forKey: .watchedMailboxName) ?? ""
        let rawAccount = try container.decodeIfPresent(String.self, forKey: .watchedAccountName)
        self.watchedAccountName = rawAccount?.isEmpty == true ? nil : rawAccount
        self.watchedMailboxAutoSyncEnabled = try container.decodeIfPresent(Bool.self, forKey: .watchedMailboxAutoSyncEnabled) ?? false
        let rawInterval = try container.decodeIfPresent(Int.self, forKey: .watchedMailboxSyncIntervalMinutes) ?? 5
        self.watchedMailboxSyncIntervalMinutes = min(max(rawInterval, 1), 60)
        let rawMax = try container.decodeIfPresent(Int.self, forKey: .watchedMailboxMaxMessages) ?? 25
        self.watchedMailboxMaxMessages = min(max(rawMax, 1), 200)
    }

    public var resolvedTargetFolder: String {
        targetFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    public var resolvedWatchedMailboxName: String {
        watchedMailboxName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var hasWatchedMailbox: Bool {
        !resolvedWatchedMailboxName.isEmpty
    }

    public var watchedMailboxID: String {
        "\(watchedAccountName ?? "")::\(resolvedWatchedMailboxName)"
    }

    public var clampedWatchedSyncIntervalMinutes: Int {
        min(max(watchedMailboxSyncIntervalMinutes, 1), 60)
    }

    public var clampedWatchedMaxMessages: Int {
        min(max(watchedMailboxMaxMessages, 1), 200)
    }

    public var normalizedDefaultTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in defaultTags {
            let tag = TagNormalizer.normalize(raw)
            if !tag.isEmpty && seen.insert(tag).inserted {
                result.append(tag)
            }
        }
        return result
    }
}

/// Persisted vault-scoped index of captured emails at `.biseo/mail-capture-index.json`.
public struct MailCaptureIndex: Codable, Equatable, Sendable {
    public static let relativePath = "\(VaultPaths.metadataDirectory)/mail-capture-index.json"

    public var schemaVersion: Int
    /// Map of normalized `Message-ID` -> note relative path in the vault.
    public var capturedMessagePaths: [String: String]

    public init(schemaVersion: Int = 1, capturedMessagePaths: [String: String] = [:]) {
        self.schemaVersion = schemaVersion
        self.capturedMessagePaths = capturedMessagePaths
    }
}

/// Summary returned after capturing one or more emails from Apple Mail into Biseo.
public struct MailCaptureReport: Equatable, Sendable {
    public let capturedNotePaths: [String]
    public let existingNotePaths: [String]
    public let skippedDuplicates: Int
    public let savedAttachments: Int
    public let capturedAt: Date

    public init(
        capturedNotePaths: [String] = [],
        existingNotePaths: [String] = [],
        skippedDuplicates: Int = 0,
        savedAttachments: Int = 0,
        capturedAt: Date = Date()
    ) {
        self.capturedNotePaths = capturedNotePaths
        self.existingNotePaths = existingNotePaths
        self.skippedDuplicates = skippedDuplicates
        self.savedAttachments = savedAttachments
        self.capturedAt = capturedAt
    }

    /// Best note path to open after capture (first newly created note, or first existing duplicate).
    public var primaryNotePath: String? {
        capturedNotePaths.first ?? existingNotePaths.first
    }

    public var summaryText: String {
        if capturedNotePaths.isEmpty && skippedDuplicates > 0 {
            let noun = skippedDuplicates == 1 ? "email was" : "emails were"
            return "\(skippedDuplicates) selected \(noun) already captured."
        }
        if capturedNotePaths.isEmpty {
            return "No emails captured."
        }
        let noteNoun = capturedNotePaths.count == 1 ? "email" : "emails"
        var parts: [String] = ["Captured \(capturedNotePaths.count) \(noteNoun)"]
        if savedAttachments > 0 {
            let attNoun = savedAttachments == 1 ? "attachment" : "attachments"
            parts.append("\(savedAttachments) \(attNoun)")
        }
        if skippedDuplicates > 0 {
            let dupNoun = skippedDuplicates == 1 ? "duplicate" : "duplicates"
            parts.append("\(skippedDuplicates) \(dupNoun) skipped")
        }
        return parts.joined(separator: " · ") + "."
    }
}

public enum MailPluginError: LocalizedError, Equatable, Sendable {
    case mailNotRunning
    case automationPermissionDenied
    case noSelectedMessages
    case watchedMailboxNotConfigured
    case mailboxNotFound(String)
    case scriptExecutionFailed(String)
    case vaultLocked
    case noteCreationFailed

    public var errorDescription: String? {
        switch self {
        case .mailNotRunning:
            return "Apple Mail is not running. Open Mail.app, select one or more emails, and try again."
        case .automationPermissionDenied:
            return "Biseo is not permitted to automate Apple Mail. Enable Biseo under System Settings → Privacy & Security → Automation → Mail."
        case .noSelectedMessages:
            return "No emails are currently selected in Apple Mail. Select one or more messages in Mail.app and try again."
        case .watchedMailboxNotConfigured:
            return "No watched Apple Mail folder is configured. Choose a mailbox in Settings → Plugins → Apple Mail."
        case .mailboxNotFound(let name):
            return "Could not find Apple Mail folder \"\(name)\". Check that the mailbox exists in Mail.app."
        case .scriptExecutionFailed(let detail):
            return "Could not read emails from Apple Mail: \(detail)"
        case .vaultLocked:
            return "Unlock your Biseo vault before capturing emails."
        case .noteCreationFailed:
            return "Failed to create a note for the captured email."
        }
    }
}

/// Persists `MailConfiguration` in `UserDefaults`.
public enum MailSettingsStore {
    private static let defaultsKey = "biseo.mail.configuration.v1"

    public static func loadConfiguration(defaults: UserDefaults = .standard) -> MailConfiguration {
        guard let data = defaults.data(forKey: defaultsKey),
              let config = try? JSONDecoder().decode(MailConfiguration.self, from: data) else {
            return MailConfiguration()
        }
        return config
    }

    public static func saveConfiguration(_ configuration: MailConfiguration, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: defaultsKey)
        }
    }
}
