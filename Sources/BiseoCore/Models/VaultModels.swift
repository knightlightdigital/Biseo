import Foundation

/// Well-known vault directories & metadata paths.
public enum VaultPaths {
    public static let metadataDirectory = ".biseo"
    public static let metadataFile = ".biseo/metadata.json"
    public static let encryptionManifestFile = ".biseo/encryption.json"
    public static let themesDirectory = ".biseo/themes"
    public static let attachmentsDirectory = "attachments"
    public static let filesDirectory = "files"
    public static let trashDirectory = "trash"
    public static let defaultTasksNote = "Tasks.md"

    public static let reservedTopLevelDirectories: Set<String> = [
        metadataDirectory,
        attachmentsDirectory,
        filesDirectory,
        trashDirectory
    ]
}

/// Editor display mode for Markdown notes.
public enum NoteEditorMode: String, Codable, CaseIterable, Sendable {
    case easy
    case pro

    public var displayName: String {
        switch self {
        case .easy: return "Easy"
        case .pro: return "Pro"
        }
    }
}

/// A single Markdown note stored as an individual `.md` file in the vault.
public struct NoteDocument: Identifiable, Hashable, Sendable {
    /// Relative path inside the vault (e.g. `Projects/Roadmap.md` or `Welcome.md`).
    public let relativePath: String
    public var id: String { relativePath }

    /// Display title (frontmatter `title` or filename without `.md`).
    public var title: String

    /// Folder path relative to vault root (empty string if at root).
    public var folderPath: String

    /// Full raw file contents (including optional YAML frontmatter).
    public var rawContent: String

    /// Markdown body without YAML frontmatter.
    public var body: String

    /// Tags defined in YAML frontmatter.
    public var frontmatterTags: [String]

    /// Tags found inline in the Markdown body (e.g. `#work`, `#project/alpha`).
    public var inlineTags: [String]

    /// Outgoing wiki-links `[[Target]]` found in the body.
    public var outgoingLinks: [WikiLink]

    /// Tasks extracted from this note.
    public var tasks: [TaskItem]

    public var createdAt: Date
    public var modifiedAt: Date

    /// Deduplicated, sorted list of all tags on this note.
    public var allTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in frontmatterTags + inlineTags {
            let normalized = TagNormalizer.normalize(tag)
            if !normalized.isEmpty && seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result.sorted()
    }

    /// Short plain-text preview snippet for note lists.
    public var previewSnippet: String {
        let lines = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("# ") && !$0.hasPrefix("![") }
        let joined = lines.prefix(2).joined(separator: " ")
        let stripped = joined
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "[[", with: "")
            .replacingOccurrences(of: "]]", with: "")
        return String(stripped.prefix(140))
    }

    public init(
        relativePath: String,
        title: String,
        folderPath: String,
        rawContent: String,
        body: String,
        frontmatterTags: [String],
        inlineTags: [String],
        outgoingLinks: [WikiLink],
        tasks: [TaskItem],
        createdAt: Date,
        modifiedAt: Date
    ) {
        self.relativePath = relativePath
        self.title = title
        self.folderPath = folderPath
        self.rawContent = rawContent
        self.body = body
        self.frontmatterTags = frontmatterTags
        self.inlineTags = inlineTags
        self.outgoingLinks = outgoingLinks
        self.tasks = tasks
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

/// A wiki-style link `[[Target]]` or `[[Target|Alias]]`.
public struct WikiLink: Hashable, Sendable {
    public let rawMatch: String
    public let target: String
    public let alias: String?

    public var displayText: String {
        alias?.isEmpty == false ? alias! : target
    }

    public init(rawMatch: String, target: String, alias: String?) {
        self.rawMatch = rawMatch
        self.target = target
        self.alias = alias
    }
}

/// A Markdown task discovered in a note or created directly in the Tasks window.
public struct TaskItem: Identifiable, Hashable, Sendable {
    /// Stable ID derived from note path and line index.
    public let id: String
    /// Relative path of the source `.md` note.
    public let noteRelativePath: String
    /// Display title of the source note.
    public let noteTitle: String
    /// 0-based line index inside the full raw file.
    public let lineIndex: Int
    /// Task text (excluding the `- [ ] ` prefix).
    public var text: String
    /// Whether the task is checked (`- [x]`).
    public var isCompleted: Bool
    /// Tags present directly on the task line.
    public var inlineTags: [String]
    /// Combined tags from the task line and its parent note.
    public var allTags: [String]
    /// Optional due date parsed from `@YYYY-MM-DD` or `due:YYYY-MM-DD`.
    public var dueDate: String?

    public init(
        id: String,
        noteRelativePath: String,
        noteTitle: String,
        lineIndex: Int,
        text: String,
        isCompleted: Bool,
        inlineTags: [String],
        allTags: [String],
        dueDate: String? = nil
    ) {
        self.id = id
        self.noteRelativePath = noteRelativePath
        self.noteTitle = noteTitle
        self.lineIndex = lineIndex
        self.text = text
        self.isCompleted = isCompleted
        self.inlineTags = inlineTags
        self.allTags = allTags
        self.dueDate = dueDate
    }
}

/// Category for filtering files in the in-built file storage.
public enum StoredFileCategory: String, CaseIterable, Sendable {
    case all = "All"
    case documents = "Documents"
    case images = "Images"
    case media = "Media"
    case archives = "Archives"
    case other = "Other"

    public static func classify(fileExtension ext: String) -> StoredFileCategory {
        switch ext.lowercased() {
        case "pdf", "doc", "docx", "txt", "rtf", "pages", "xls", "xlsx", "numbers", "csv", "ppt", "pptx", "key", "md":
            return .documents
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "svg":
            return .images
        case "mp3", "wav", "m4a", "aac", "flac", "mp4", "mov", "mkv", "webm":
            return .media
        case "zip", "tar", "gz", "tgz", "7z", "rar", "dmg":
            return .archives
        default:
            return .other
        }
    }
}

/// A file stored inside the vault's `files/` storage directory.
public struct StoredFile: Identifiable, Hashable, Sendable {
    /// Relative path inside the vault (e.g. `files/Receipts/invoice.pdf`).
    public let relativePath: String
    public var id: String { relativePath }

    public let fileName: String
    public let fileExtension: String
    /// Subfolder inside `files/` (empty string if directly under `files/`).
    public let folderPath: String
    public let fileSize: Int64
    public let createdAt: Date
    public let modifiedAt: Date
    public var tags: [String]
    public var notes: String

    public var category: StoredFileCategory {
        StoredFileCategory.classify(fileExtension: fileExtension)
    }

    public init(
        relativePath: String,
        fileName: String,
        fileExtension: String,
        folderPath: String,
        fileSize: Int64,
        createdAt: Date,
        modifiedAt: Date,
        tags: [String],
        notes: String = ""
    ) {
        self.relativePath = relativePath
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.folderPath = folderPath
        self.fileSize = fileSize
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.tags = tags
        self.notes = notes
    }
}

/// Persisted metadata in `.biseo/metadata.json`.
/// Includes future-ready extension fields for encryption & sync state.
public struct VaultMetadata: Codable, Sendable {
    public static let defaultTrashRetentionDays = 7

    public var schemaVersion: Int
    public var preferredEditorMode: NoteEditorMode
    /// Map of `files/...` relative path -> file metadata (tags, notes).
    public var fileRecords: [String: StoredFileMetadataRecord]
    /// Custom drag-and-drop note ordering keyed by scope (`""` for All Notes, or folder relative path).
    public var noteOrderByScope: [String: [String]]
    /// Relative paths of notes pinned to the top of the list.
    public var pinnedNotePaths: [String]
    /// Number of days to retain deleted documents in Trash before automatic purge (`0` = never auto-purge).
    public var trashRetentionDays: Int
    /// Metadata records for deleted documents currently stored in `trash/`.
    public var trashedItems: [TrashedItem]
    /// Future-ready capabilities flags (encryption, cloud sync, email).
    public var encryptionEnabled: Bool
    public var cloudSyncProvider: String?

    public init(
        schemaVersion: Int = 1,
        preferredEditorMode: NoteEditorMode = .easy,
        fileRecords: [String: StoredFileMetadataRecord] = [:],
        noteOrderByScope: [String: [String]] = [:],
        pinnedNotePaths: [String] = [],
        trashRetentionDays: Int = VaultMetadata.defaultTrashRetentionDays,
        trashedItems: [TrashedItem] = [],
        encryptionEnabled: Bool = false,
        cloudSyncProvider: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.preferredEditorMode = preferredEditorMode
        self.fileRecords = fileRecords
        self.noteOrderByScope = noteOrderByScope
        self.pinnedNotePaths = pinnedNotePaths
        self.trashRetentionDays = max(0, trashRetentionDays)
        self.trashedItems = trashedItems
        self.encryptionEnabled = encryptionEnabled
        self.cloudSyncProvider = cloudSyncProvider
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case preferredEditorMode
        case fileRecords
        case noteOrderByScope
        case pinnedNotePaths
        case trashRetentionDays
        case trashedItems
        case encryptionEnabled
        case cloudSyncProvider
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.preferredEditorMode = try container.decodeIfPresent(NoteEditorMode.self, forKey: .preferredEditorMode) ?? .easy
        self.fileRecords = try container.decodeIfPresent([String: StoredFileMetadataRecord].self, forKey: .fileRecords) ?? [:]
        self.noteOrderByScope = try container.decodeIfPresent([String: [String]].self, forKey: .noteOrderByScope) ?? [:]
        self.pinnedNotePaths = try container.decodeIfPresent([String].self, forKey: .pinnedNotePaths) ?? []
        self.trashRetentionDays = max(0, try container.decodeIfPresent(Int.self, forKey: .trashRetentionDays) ?? Self.defaultTrashRetentionDays)
        self.trashedItems = try container.decodeIfPresent([TrashedItem].self, forKey: .trashedItems) ?? []
        self.encryptionEnabled = try container.decodeIfPresent(Bool.self, forKey: .encryptionEnabled) ?? false
        self.cloudSyncProvider = try container.decodeIfPresent(String.self, forKey: .cloudSyncProvider)
    }
}

/// Distinguishes between deleted Markdown notes and deleted stored vault files in Trash.
public enum TrashedItemKind: String, Codable, Hashable, CaseIterable, Sendable {
    case note
    case file

    public var displayName: String {
        switch self {
        case .note: return "Note"
        case .file: return "File"
        }
    }
}

/// A deleted note or stored file kept in the vault's `trash/` directory until restored or purged.
public struct TrashedItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let kind: TrashedItemKind
    /// Original vault-relative path before deletion (e.g. `Projects/Roadmap.md` or `files/invoice.pdf`).
    public let originalRelativePath: String
    /// Current vault-relative path inside `trash/`.
    public let trashRelativePath: String
    /// Display title (note title or filename).
    public let title: String
    public let deletedAt: Date
    public let fileSize: Int64
    public let wasPinned: Bool
    public let storedFileRecord: StoredFileMetadataRecord?

    public var fileName: String {
        (originalRelativePath as NSString).lastPathComponent
    }

    public var fileExtension: String {
        (fileName as NSString).pathExtension.lowercased()
    }

    /// Original folder location for display (e.g. `Projects`, `All Notes`, `files/Receipts`).
    public var originalFolderDisplay: String {
        let dir = (originalRelativePath as NSString).deletingLastPathComponent
        switch kind {
        case .note:
            return dir.isEmpty ? "All Notes" : dir
        case .file:
            return dir.isEmpty ? VaultPaths.filesDirectory : dir
        }
    }

    /// Date after which this item is eligible for automatic purge, or `nil` when auto-purge is disabled (`retentionDays <= 0`).
    public func expirationDate(retentionDays: Int) -> Date? {
        guard retentionDays > 0 else { return nil }
        return deletedAt.addingTimeInterval(TimeInterval(retentionDays) * 86_400)
    }

    public func isExpired(retentionDays: Int, now: Date = Date()) -> Bool {
        guard let expiresAt = expirationDate(retentionDays: retentionDays) else { return false }
        return now >= expiresAt
    }

    /// Whole days remaining before automatic purge (`0` if due today/expired), or `nil` when auto-purge is disabled.
    public func daysRemaining(retentionDays: Int, now: Date = Date()) -> Int? {
        guard let expiresAt = expirationDate(retentionDays: retentionDays) else { return nil }
        let remainingSeconds = expiresAt.timeIntervalSince(now)
        if remainingSeconds <= 0 {
            return 0
        }
        return Int(ceil(remainingSeconds / 86_400))
    }

    public init(
        id: String = UUID().uuidString,
        kind: TrashedItemKind,
        originalRelativePath: String,
        trashRelativePath: String,
        title: String,
        deletedAt: Date = Date(),
        fileSize: Int64 = 0,
        wasPinned: Bool = false,
        storedFileRecord: StoredFileMetadataRecord? = nil
    ) {
        self.id = id
        self.kind = kind
        self.originalRelativePath = originalRelativePath
        self.trashRelativePath = trashRelativePath
        self.title = title
        self.deletedAt = deletedAt
        self.fileSize = fileSize
        self.wasPinned = wasPinned
        self.storedFileRecord = storedFileRecord
    }
}

public struct StoredFileMetadataRecord: Codable, Hashable, Sendable {
    public var tags: [String]
    public var notes: String

    public init(tags: [String] = [], notes: String = "") {
        self.tags = tags
        self.notes = notes
    }
}

public enum TagNormalizer {
    public static func normalize(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        cleaned = cleaned
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_/"))
        cleaned = cleaned.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        return cleaned
    }
}
