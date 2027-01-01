import AppKit
import Foundation
import Observation

/// Central reactive state store for the Biseo vault.
/// Manages Markdown notes, wiki-link creation/navigation, cross-document task discovery,
/// Markdown folder import, automatic image embedding, and in-built tagged file storage.
@MainActor
@Observable
public final class VaultStore {
    public private(set) var fileSystem: VaultFileSystem
    public private(set) var attachmentManager: AttachmentManager
    public private(set) var importer: MarkdownImporter

    public var metadata: VaultMetadata
    public private(set) var notes: [NoteDocument] = []
    public private(set) var noteFolders: [String] = []
    public private(set) var storedFiles: [StoredFile] = []
    public private(set) var fileFolders: [String] = []
    public private(set) var trashedItems: [TrashedItem] = []
    public var lastErrorMessage: String?

    // Encryption state
    public private(set) var isEncrypted: Bool = false
    public private(set) var isLocked: Bool = false
    public private(set) var encryptionManifest: VaultEncryptionManifest?

    private var localFileSystem: LocalVaultFileSystem
    private var encryptedFileSystem: EncryptedVaultFileSystem?
    private var activeMasterKey: VaultMasterKey?
    private let keyStorage: any VaultKeyStorage
    private let kdfIterations: Int

    public var vaultRootURL: URL {
        localFileSystem.rootURL
    }

    public var canUnlockWithKeychain: Bool {
        guard isEncrypted, let manifest = encryptionManifest, manifest.keychainUnlockEnabled else {
            return false
        }
        return keyStorage.hasMasterKey(forVaultID: manifest.vaultID)
    }

    public init(
        vaultURL: URL? = nil,
        seedSampleContentIfEmpty: Bool = true,
        keyStorage: any VaultKeyStorage = KeychainVaultKeyStorage(),
        kdfIterations: Int = VaultEncryptionManifest.defaultKDFIterations
    ) {
        let resolvedURL = vaultURL ?? Self.defaultVaultURL()
        let fs = LocalVaultFileSystem(rootURL: resolvedURL)
        let attachments = AttachmentManager(fileSystem: fs)
        self.localFileSystem = fs
        self.fileSystem = fs
        self.attachmentManager = attachments
        self.importer = MarkdownImporter(fileSystem: fs, attachmentManager: attachments)
        self.metadata = VaultMetadata()
        self.keyStorage = keyStorage
        self.kdfIterations = kdfIterations

        initializeVault(seedSampleContentIfEmpty: seedSampleContentIfEmpty)
    }

    public static func defaultVaultURL() -> URL {
        if let savedPath = UserDefaults.standard.string(forKey: "biseo.vaultPath"),
           !savedPath.isEmpty {
            return URL(fileURLWithPath: savedPath)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        return docs.appendingPathComponent("Biseo", isDirectory: true)
    }

    public func switchVault(to newURL: URL) {
        encryptedFileSystem?.purgeTemporaryFiles()
        encryptedFileSystem = nil
        activeMasterKey = nil

        UserDefaults.standard.set(newURL.path, forKey: "biseo.vaultPath")
        let fs = LocalVaultFileSystem(rootURL: newURL)
        self.localFileSystem = fs
        self.fileSystem = fs
        self.attachmentManager = AttachmentManager(fileSystem: fs)
        self.importer = MarkdownImporter(fileSystem: fs, attachmentManager: self.attachmentManager)
        self.metadata = VaultMetadata()
        initializeVault(seedSampleContentIfEmpty: true)
    }

    private func initializeVault(seedSampleContentIfEmpty: Bool) {
        do {
            try localFileSystem.ensureDirectoryExists(relativePath: "")
            if localFileSystem.fileExists(relativePath: VaultPaths.encryptionManifestFile) {
                let manifest = try loadEncryptionManifest()
                self.encryptionManifest = manifest
                self.isEncrypted = true
                self.isLocked = true
                self.notes = []
                self.noteFolders = []
                self.storedFiles = []
                self.fileFolders = []
                self.trashedItems = []
                self.metadata = VaultMetadata(encryptionEnabled: true)
                return
            }

            self.encryptionManifest = nil
            self.isEncrypted = false
            self.isLocked = false
            self.activeMasterKey = nil
            self.encryptedFileSystem = nil

            try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.metadataDirectory)
            try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.attachmentsDirectory)
            try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.filesDirectory)
            try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.trashDirectory)
            loadMetadata()
            purgeExpiredTrashItems()
            refreshAll()

            if seedSampleContentIfEmpty && notes.isEmpty {
                seedStarterNotes()
                refreshAll()
            }
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Reload / Indexing

    public func refreshAll() {
        guard !isLocked else { return }
        reloadNotes()
        reloadStoredFiles()
        reloadTrash()
    }

    /// Reloads vault state after external disk changes (such as a Cloud Sync pass).
    /// Detects newly synced encryption manifests and refreshes metadata, notes, folders, and files.
    public func reloadAfterExternalSync() {
        if !isEncrypted && localFileSystem.fileExists(relativePath: VaultPaths.encryptionManifestFile) {
            initializeVault(seedSampleContentIfEmpty: false)
            return
        }
        guard !isLocked else { return }
        loadMetadata()
        purgeExpiredTrashItems()
        refreshAll()
    }

    public func refreshStoredFiles() {
        guard !isLocked else { return }
        reloadStoredFiles()
    }

    private func reloadNotes() {
        do {
            let entries = try fileSystem.listFilesRecursively(under: "")
            var loaded: [NoteDocument] = []

            for entry in entries {
                let topComponent = entry.relativePath.components(separatedBy: "/").first ?? ""
                if VaultPaths.reservedTopLevelDirectories.contains(topComponent) {
                    continue
                }
                let ext = (entry.relativePath as NSString).pathExtension.lowercased()
                guard ext == "md" || ext == "markdown" else { continue }

                guard let raw = try? fileSystem.readString(relativePath: entry.relativePath) else {
                    continue
                }

                let fileNameNoExt = ((entry.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension
                let folder = (entry.relativePath as NSString).deletingLastPathComponent
                let parsed = MarkdownParser.parse(
                    rawContent: raw,
                    relativePath: entry.relativePath,
                    fallbackTitle: fileNameNoExt
                )

                loaded.append(
                    NoteDocument(
                        relativePath: entry.relativePath,
                        title: parsed.title ?? fileNameNoExt,
                        folderPath: folder,
                        rawContent: raw,
                        body: parsed.body,
                        frontmatterTags: parsed.frontmatterTags,
                        inlineTags: parsed.inlineTags,
                        outgoingLinks: parsed.outgoingLinks,
                        tasks: parsed.tasks,
                        createdAt: entry.createdAt,
                        modifiedAt: entry.modifiedAt
                    )
                )
            }

            self.notes = loaded.sorted { $0.modifiedAt > $1.modifiedAt }

            let allDirs = (try? fileSystem.listDirectoriesRecursively(under: "")) ?? []
            self.noteFolders = allDirs.filter { dir in
                let top = dir.components(separatedBy: "/").first ?? ""
                return !VaultPaths.reservedTopLevelDirectories.contains(top)
            }
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func reloadStoredFiles() {
        do {
            var loaded: [StoredFile] = []

            // 1. User-managed vault files under `files/`
            let filesEntries = try fileSystem.listFilesRecursively(under: VaultPaths.filesDirectory)
            let filesPrefix = VaultPaths.filesDirectory + "/"

            for entry in filesEntries {
                let fileName = (entry.relativePath as NSString).lastPathComponent
                let ext = (fileName as NSString).pathExtension.lowercased()
                let insideFiles = entry.relativePath.hasPrefix(filesPrefix)
                    ? String(entry.relativePath.dropFirst(filesPrefix.count))
                    : entry.relativePath
                let folder = (insideFiles as NSString).deletingLastPathComponent
                let record = metadata.fileRecords[entry.relativePath]

                loaded.append(
                    StoredFile(
                        relativePath: entry.relativePath,
                        fileName: fileName,
                        fileExtension: ext,
                        folderPath: folder,
                        fileSize: entry.fileSize,
                        createdAt: entry.createdAt,
                        modifiedAt: entry.modifiedAt,
                        tags: record?.tags ?? [],
                        notes: record?.notes ?? ""
                    )
                )
            }

            // 2. Embedded note media & attachments under `attachments/`
            let attachmentEntries = (try? fileSystem.listFilesRecursively(under: VaultPaths.attachmentsDirectory)) ?? []
            for entry in attachmentEntries {
                let fileName = (entry.relativePath as NSString).lastPathComponent
                let ext = (fileName as NSString).pathExtension.lowercased()
                let folder = (entry.relativePath as NSString).deletingLastPathComponent
                let record = metadata.fileRecords[entry.relativePath]

                loaded.append(
                    StoredFile(
                        relativePath: entry.relativePath,
                        fileName: fileName,
                        fileExtension: ext,
                        folderPath: folder.isEmpty ? VaultPaths.attachmentsDirectory : folder,
                        fileSize: entry.fileSize,
                        createdAt: entry.createdAt,
                        modifiedAt: entry.modifiedAt,
                        tags: record?.tags ?? [],
                        notes: record?.notes ?? ""
                    )
                )
            }

            self.storedFiles = loaded.sorted { $0.modifiedAt > $1.modifiedAt }

            let dirs = (try? fileSystem.listDirectoriesRecursively(under: VaultPaths.filesDirectory)) ?? []
            var folders = dirs.map { dir in
                dir.hasPrefix(filesPrefix) ? String(dir.dropFirst(filesPrefix.count)) : dir
            }
            if !attachmentEntries.isEmpty && !folders.contains(VaultPaths.attachmentsDirectory) {
                folders.append(VaultPaths.attachmentsDirectory)
                folders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
            }
            self.fileFolders = folders
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Computed Aggregates

    /// All tasks discovered across every Markdown note in the vault.
    public var allTasks: [TaskItem] {
        notes.flatMap { $0.tasks }
    }

    public var openTasksCount: Int {
        allTasks.filter { !$0.isCompleted }.count
    }

    /// Unified tag counts across Notes, Tasks, and Stored Files.
    public var allTagsWithCounts: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for note in notes {
            for tag in note.allTags {
                counts[tag, default: 0] += 1
            }
        }
        for file in storedFiles {
            for tag in file.tags {
                counts[tag, default: 0] += 1
            }
        }
        return counts
            .map { (tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag < rhs.tag
            }
    }

    public var allTaskTags: [String] {
        var set = Set<String>()
        for task in allTasks {
            set.formUnion(task.allTags)
        }
        return set.sorted()
    }

    public var allFileTags: [String] {
        var set = Set<String>()
        for file in storedFiles {
            set.formUnion(file.tags)
        }
        return set.sorted()
    }

    // MARK: - Note CRUD & Wiki-Link Navigation

    public func note(at relativePath: String) -> NoteDocument? {
        notes.first { $0.relativePath == relativePath }
    }

    /// Resolves a wiki-link target (e.g. `Project Plan` or `Projects/Project Plan`) to an existing note.
    public func resolveNote(matching target: String) -> NoteDocument? {
        let cleaned = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let lower = cleaned.lowercased()
        let lowerWithExt = lower.hasSuffix(".md") ? lower : "\(lower).md"

        // 1. Exact relative path match
        if let exact = notes.first(where: { $0.relativePath.lowercased() == lowerWithExt }) {
            return exact
        }
        // 2. Title match
        if let byTitle = notes.first(where: { $0.title.lowercased() == lower }) {
            return byTitle
        }
        // 3. Filename (without extension) match
        return notes.first { note in
            let fileBase = ((note.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension
            return fileBase.lowercased() == lower
        }
    }

    /// Opens an existing note matching a wiki-link target, or creates a new `.md` file automatically if it doesn't exist.
    @discardableResult
    public func openOrCreateLinkedNote(target: String, defaultFolder: String = "") -> NoteDocument? {
        if let existing = resolveNote(matching: target) {
            return existing
        }

        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Support folder-qualified wiki-links like `[[Projects/Alpha]]`
        let folder: String
        let title: String
        if trimmed.contains("/") {
            folder = (trimmed as NSString).deletingLastPathComponent
            title = (trimmed as NSString).lastPathComponent
        } else {
            folder = defaultFolder
            title = trimmed
        }

        return createNote(title: title, inFolder: folder, initialBody: "# \(title)\n\n")
    }

    /// Returns all notes that link to the specified note via `[[...]]`.
    public func backlinks(for note: NoteDocument) -> [NoteDocument] {
        let targetTitle = note.title.lowercased()
        let targetPathNoExt = (note.relativePath as NSString).deletingPathExtension.lowercased()
        let targetFileBase = ((note.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()

        return notes.filter { candidate in
            guard candidate.relativePath != note.relativePath else { return false }
            return candidate.outgoingLinks.contains { link in
                let t = link.target.lowercased()
                return t == targetTitle || t == targetPathNoExt || t == targetFileBase
            }
        }
    }

    @discardableResult
    public func createNote(
        title: String = "Untitled Note",
        inFolder folder: String = "",
        tags: [String] = [],
        initialBody: String? = nil
    ) -> NoteDocument? {
        let sanitizedFileName = sanitizeNoteFileName(title)
        let cleanFolder = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        var candidate = cleanFolder.isEmpty
            ? "\(sanitizedFileName).md"
            : "\(cleanFolder)/\(sanitizedFileName).md"
        var counter = 1
        while fileSystem.fileExists(relativePath: candidate) {
            candidate = cleanFolder.isEmpty
                ? "\(sanitizedFileName) \(counter).md"
                : "\(cleanFolder)/\(sanitizedFileName) \(counter).md"
            counter += 1
        }

        let body = initialBody ?? "# \(title)\n\n"
        let raw = MarkdownParser.serialize(title: nil, frontmatterTags: tags, body: body)

        do {
            try fileSystem.writeString(raw, relativePath: candidate)
            reloadNotes()
            return note(at: candidate)
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    public func createNoteFolder(named name: String, parentFolder: String = "") {
        let sanitized = sanitizeNoteFileName(name)
        let cleanParent = parentFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if cleanParent.isEmpty && VaultPaths.reservedTopLevelDirectories.contains(sanitized) {
            lastErrorMessage = "'\(sanitized)' is a reserved folder name."
            return
        }
        let rel = cleanParent.isEmpty ? sanitized : "\(cleanParent)/\(sanitized)"
        do {
            try fileSystem.ensureDirectoryExists(relativePath: rel)
            reloadNotes()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Non-destructively deletes a note folder by moving any notes (and files) inside it
    /// to its parent folder (or the vault root if top-level), renaming on collision, before removing the folder.
    /// Returns a map of `oldRelativePath -> newRelativePath` for all moved notes.
    @discardableResult
    public func deleteNoteFolder(_ folderPath: String) -> [String: String] {
        let cleanFolder = folderPath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !cleanFolder.isEmpty else { return [:] }

        let components = cleanFolder.split(separator: "/").map(String.init)
        if components.contains("..") {
            lastErrorMessage = "Invalid folder '\(cleanFolder)'."
            return [:]
        }
        if let topComponent = components.first,
           VaultPaths.reservedTopLevelDirectories.contains(topComponent) {
            lastErrorMessage = "Cannot delete reserved folder '\(topComponent)'."
            return [:]
        }

        guard fileSystem.isDirectory(relativePath: cleanFolder) else { return [:] }

        let parentFolder = (cleanFolder as NSString).deletingLastPathComponent
        var movedPaths: [String: String] = [:]

        do {
            let entries = try fileSystem.listFilesRecursively(under: cleanFolder)
            for entry in entries {
                let fileName = (entry.relativePath as NSString).lastPathComponent
                let destination = uniquePath(inFolder: parentFolder, fileName: fileName)
                try fileSystem.moveItem(fromRelativePath: entry.relativePath, toRelativePath: destination)
                movedPaths[entry.relativePath] = destination
            }

            // Only remove the directory once no non-hidden files remain inside it.
            let remaining = try fileSystem.listFilesRecursively(under: cleanFolder)
            if remaining.isEmpty {
                try fileSystem.deleteItem(relativePath: cleanFolder)
            }
            remapNoteOrderPaths(movedPaths, removedFolderScope: cleanFolder)
            reloadNotes()
            return movedPaths
        } catch {
            lastErrorMessage = error.localizedDescription
            reloadNotes()
            return movedPaths
        }
    }

    public func saveNoteBody(_ newBody: String, for relativePath: String) {
        guard let existing = note(at: relativePath) else { return }
        var frontmatterTitle = MarkdownParser.splitFrontmatter(existing.rawContent).title
        if let leadingHeading = MarkdownParser.extractLeadingHeading(from: newBody),
           let existingTitle = frontmatterTitle,
           existingTitle != leadingHeading {
            frontmatterTitle = nil
        }
        let raw = MarkdownParser.serialize(
            title: frontmatterTitle,
            frontmatterTags: existing.frontmatterTags,
            body: newBody
        )
        do {
            try fileSystem.writeString(raw, relativePath: relativePath)
            reloadNotes()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func renameNote(at relativePath: String, toNewTitle newTitle: String) -> String? {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let existing = note(at: relativePath) else { return nil }

        let sanitized = sanitizeNoteFileName(trimmed)
        let newRel = existing.folderPath.isEmpty
            ? "\(sanitized).md"
            : "\(existing.folderPath)/\(sanitized).md"

        let existingFrontmatterTitle = MarkdownParser.splitFrontmatter(existing.rawContent).title
        let updatedBody = MarkdownParser.replacingLeadingHeading(in: existing.body, with: trimmed)
        let updatedFrontmatterTitle: String? = (trimmed == sanitized) ? nil : trimmed
        let needsContentUpdate = existingFrontmatterTitle != updatedFrontmatterTitle || updatedBody != existing.body

        let isCaseOnlyRename = newRel != relativePath && newRel.lowercased() == relativePath.lowercased()
        if newRel == relativePath && !needsContentUpdate {
            return relativePath
        }
        if newRel != relativePath && !isCaseOnlyRename && fileSystem.fileExists(relativePath: newRel) {
            lastErrorMessage = "A note named '\(sanitized).md' already exists in this folder."
            return nil
        }

        do {
            if newRel != relativePath {
                try fileSystem.moveItem(fromRelativePath: relativePath, toRelativePath: newRel)
            }
            if needsContentUpdate {
                let raw = MarkdownParser.serialize(
                    title: updatedFrontmatterTitle,
                    frontmatterTags: existing.frontmatterTags,
                    body: updatedBody
                )
                try fileSystem.writeString(raw, relativePath: newRel)
            }
            if newRel != relativePath {
                remapNoteOrderPaths([relativePath: newRel])
            }
            reloadNotes()
            return newRel
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    /// Moves an existing note to another folder relative to the vault root (empty string = vault root).
    /// Returns the note's new relative path on success, or `nil` if the move failed or was rejected.
    @discardableResult
    public func moveNote(at relativePath: String, toFolder targetFolder: String) -> String? {
        guard note(at: relativePath) != nil else { return nil }

        let cleanFolder = targetFolder
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        if !cleanFolder.isEmpty {
            let components = cleanFolder.split(separator: "/").map(String.init)
            if components.contains("..") {
                lastErrorMessage = "Invalid destination folder '\(cleanFolder)'."
                return nil
            }
            if let topComponent = components.first,
               VaultPaths.reservedTopLevelDirectories.contains(topComponent) {
                lastErrorMessage = "Cannot move notes into reserved folder '\(topComponent)'."
                return nil
            }
        }

        let fileName = (relativePath as NSString).lastPathComponent
        let destination = cleanFolder.isEmpty ? fileName : "\(cleanFolder)/\(fileName)"

        if destination == relativePath {
            return relativePath
        }

        let isCaseOnlyMove = destination.lowercased() == relativePath.lowercased()
        if !isCaseOnlyMove && fileSystem.fileExists(relativePath: destination) {
            let folderLabel = cleanFolder.isEmpty ? "All Notes" : "'\(cleanFolder)'"
            lastErrorMessage = "A note named '\(fileName)' already exists in \(folderLabel)."
            return nil
        }

        do {
            try fileSystem.moveItem(fromRelativePath: relativePath, toRelativePath: destination)
            remapNoteOrderPaths([relativePath: destination], movedToFolder: cleanFolder)
            reloadNotes()
            return destination
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    public func addTag(_ tag: String, toNote relativePath: String) {
        let norm = TagNormalizer.normalize(tag)
        guard !norm.isEmpty, let existing = note(at: relativePath) else { return }
        var tags = existing.frontmatterTags
        if !tags.contains(norm) {
            tags.append(norm)
            let frontmatterTitle = MarkdownParser.splitFrontmatter(existing.rawContent).title
            let raw = MarkdownParser.serialize(title: frontmatterTitle, frontmatterTags: tags, body: existing.body)
            do {
                try fileSystem.writeString(raw, relativePath: relativePath)
                reloadNotes()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func removeTag(_ tag: String, fromNote relativePath: String) {
        let norm = TagNormalizer.normalize(tag)
        guard let existing = note(at: relativePath) else { return }
        let updated = existing.frontmatterTags.filter { TagNormalizer.normalize($0) != norm }
        let frontmatterTitle = MarkdownParser.splitFrontmatter(existing.rawContent).title
        let raw = MarkdownParser.serialize(title: frontmatterTitle, frontmatterTags: updated, body: existing.body)
        do {
            try fileSystem.writeString(raw, relativePath: relativePath)
            reloadNotes()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Non-destructively deletes a tag across the vault by removing it from every note's frontmatter,
    /// inline Markdown body tags, and stored file tag records without deleting any notes or files.
    public func deleteTag(_ tag: String) {
        let norm = TagNormalizer.normalize(tag)
        guard !norm.isEmpty else { return }

        var notesModified = false
        for note in notes where note.allTags.contains(norm) {
            let updatedFrontmatter = note.frontmatterTags.filter { TagNormalizer.normalize($0) != norm }
            let updatedBody = MarkdownParser.removingInlineTag(norm, from: note.body)
            let frontmatterTitle = MarkdownParser.splitFrontmatter(note.rawContent).title
            let raw = MarkdownParser.serialize(
                title: frontmatterTitle,
                frontmatterTags: updatedFrontmatter,
                body: updatedBody
            )
            do {
                try fileSystem.writeString(raw, relativePath: note.relativePath)
                notesModified = true
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }

        var filesModified = false
        for (path, var record) in metadata.fileRecords {
            let filtered = record.tags.filter { TagNormalizer.normalize($0) != norm }
            if filtered.count != record.tags.count {
                record.tags = filtered
                metadata.fileRecords[path] = record
                filesModified = true
            }
        }

        if filesModified {
            saveMetadata()
            reloadStoredFiles()
        }
        if notesModified {
            reloadNotes()
        }
    }

    /// Moves a Markdown note to the vault's `trash/` folder instead of permanently deleting it.
    public func deleteNote(at relativePath: String, deletedAt: Date = Date()) {
        guard fileSystem.fileExists(relativePath: relativePath) else { return }
        let existingNote = note(at: relativePath)
        let fileName = (relativePath as NSString).lastPathComponent
        let fallbackTitle = (fileName as NSString).deletingPathExtension
        let title = existingNote?.title ?? fallbackTitle
        let wasPinned = isNotePinned(relativePath)
        let fileSize = Int64((try? fileSystem.readData(relativePath: relativePath).count) ?? 0)

        let id = UUID().uuidString
        let trashRelPath = "\(VaultPaths.trashDirectory)/\(id)-\(fileName)"

        do {
            try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.trashDirectory)
            try fileSystem.moveItem(fromRelativePath: relativePath, toRelativePath: trashRelPath)
            removeNoteFromOrders(relativePath, save: false)
            let item = TrashedItem(
                id: id,
                kind: .note,
                originalRelativePath: relativePath,
                trashRelativePath: trashRelPath,
                title: title,
                deletedAt: deletedAt,
                fileSize: fileSize,
                wasPinned: wasPinned,
                storedFileRecord: nil
            )
            metadata.trashedItems.append(item)
            saveMetadata()
            reloadNotes()
            reloadTrash()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Pinned Notes & Custom Note Sorting (All Notes & Per-Folder)

    public func isNotePinned(_ relativePath: String) -> Bool {
        metadata.pinnedNotePaths.contains(relativePath)
    }

    public func setNotePinned(_ pinned: Bool, at relativePath: String) {
        guard note(at: relativePath) != nil else { return }
        if pinned {
            if !metadata.pinnedNotePaths.contains(relativePath) {
                metadata.pinnedNotePaths.insert(relativePath, at: 0)
                saveMetadata()
            }
        } else {
            let before = metadata.pinnedNotePaths.count
            metadata.pinnedNotePaths.removeAll { $0 == relativePath }
            if metadata.pinnedNotePaths.count != before {
                saveMetadata()
            }
        }
    }

    public func toggleNotePinned(at relativePath: String) {
        setNotePinned(!isNotePinned(relativePath), at: relativePath)
    }

    public func hasCustomNoteOrder(inScope scope: String) -> Bool {
        guard let order = metadata.noteOrderByScope[scope] else { return false }
        return !order.isEmpty
    }

    /// Returns `candidates` sorted with pinned notes first, then by the persisted drag-and-drop order
    /// for `scope` (`""` for All Notes, or a folder's relative path), falling back to `modifiedAt` descending.
    public func sortedNotes(_ candidates: [NoteDocument], inScope scope: String) -> [NoteDocument] {
        let pinnedSet = Set(metadata.pinnedNotePaths)
        let savedOrder = metadata.noteOrderByScope[scope] ?? []
        var rankByPath: [String: Int] = [:]
        rankByPath.reserveCapacity(savedOrder.count)
        for (index, path) in savedOrder.enumerated() where rankByPath[path] == nil {
            rankByPath[path] = index
        }

        if pinnedSet.isEmpty && rankByPath.isEmpty {
            return candidates
        }

        return candidates.sorted { lhs, rhs in
            let lhsPinned = pinnedSet.contains(lhs.relativePath)
            let rhsPinned = pinnedSet.contains(rhs.relativePath)
            if lhsPinned != rhsPinned {
                return lhsPinned
            }

            if !rankByPath.isEmpty {
                let lhsRank = rankByPath[lhs.relativePath]
                let rhsRank = rankByPath[rhs.relativePath]
                switch (lhsRank, rhsRank) {
                case let (l?, r?):
                    return l < r
                case (nil, _?):
                    return true
                case (_?, nil):
                    return false
                case (nil, nil):
                    break
                }
            }
            return lhs.modifiedAt > rhs.modifiedAt
        }
    }

    /// Reorders `sourcePath` relative to `targetPath` within `scope` (`""` for All Notes or a folder path)
    /// and persists the resulting order in `.biseo/metadata.json`.
    public func reorderNote(
        sourcePath: String,
        targetPath: String,
        inScope scope: String,
        currentOrder: [String]
    ) {
        guard sourcePath != targetPath else { return }
        var order = currentOrder
        guard let sourceIndex = order.firstIndex(of: sourcePath),
              let targetIndex = order.firstIndex(of: targetPath) else {
            return
        }

        let moved = order.remove(at: sourceIndex)
        order.insert(moved, at: targetIndex)
        metadata.noteOrderByScope[scope] = order
        saveMetadata()
    }

    /// Clears custom drag-and-drop ordering for `scope`, reverting to default `modifiedAt` descending order.
    public func resetNoteOrder(inScope scope: String) {
        guard metadata.noteOrderByScope.removeValue(forKey: scope) != nil else { return }
        saveMetadata()
    }

    private func removeNoteFromOrders(_ relativePath: String, save: Bool = true) {
        var changed = false
        let pinnedBefore = metadata.pinnedNotePaths.count
        metadata.pinnedNotePaths.removeAll { $0 == relativePath }
        if metadata.pinnedNotePaths.count != pinnedBefore {
            changed = true
        }
        for (scope, paths) in metadata.noteOrderByScope {
            let filtered = paths.filter { $0 != relativePath }
            if filtered.count != paths.count {
                if filtered.isEmpty {
                    metadata.noteOrderByScope.removeValue(forKey: scope)
                } else {
                    metadata.noteOrderByScope[scope] = filtered
                }
                changed = true
            }
        }
        if changed && save {
            saveMetadata()
        }
    }

    private func remapNoteOrderPaths(
        _ mapping: [String: String],
        movedToFolder targetFolder: String? = nil,
        removedFolderScope: String? = nil
    ) {
        guard !mapping.isEmpty || removedFolderScope != nil else { return }
        var changed = false

        if let removedFolderScope {
            for key in Array(metadata.noteOrderByScope.keys) {
                if key == removedFolderScope || key.hasPrefix(removedFolderScope + "/") {
                    metadata.noteOrderByScope.removeValue(forKey: key)
                    changed = true
                }
            }
        }

        if !metadata.pinnedNotePaths.isEmpty {
            var updatedPinned: [String] = []
            var pinnedChanged = false
            for path in metadata.pinnedNotePaths {
                if let newPath = mapping[path] {
                    if !updatedPinned.contains(newPath) {
                        updatedPinned.append(newPath)
                    }
                    pinnedChanged = true
                } else if !updatedPinned.contains(path) {
                    updatedPinned.append(path)
                }
            }
            if pinnedChanged {
                metadata.pinnedNotePaths = updatedPinned
                changed = true
            }
        }

        for (scope, paths) in metadata.noteOrderByScope {
            var updated: [String] = []
            var scopeChanged = false
            for path in paths {
                if let newPath = mapping[path] {
                    scopeChanged = true
                    if scope.isEmpty {
                        updated.append(newPath)
                    } else if let targetFolder {
                        let belongsToScope = targetFolder == scope || targetFolder.hasPrefix(scope + "/")
                        if belongsToScope {
                            updated.append(newPath)
                        }
                    } else {
                        let newFolder = (newPath as NSString).deletingLastPathComponent
                        if newFolder == scope || newFolder.hasPrefix(scope + "/") {
                            updated.append(newPath)
                        }
                    }
                } else {
                    updated.append(path)
                }
            }
            if scopeChanged {
                if updated.isEmpty {
                    metadata.noteOrderByScope.removeValue(forKey: scope)
                } else {
                    metadata.noteOrderByScope[scope] = updated
                }
                changed = true
            }
        }

        if changed {
            saveMetadata()
        }
    }

    // MARK: - Tasks

    public func toggleTask(_ task: TaskItem) {
        do {
            let raw = try fileSystem.readString(relativePath: task.noteRelativePath)
            let updated = MarkdownParser.togglingTask(in: raw, atLine: task.lineIndex)
            try fileSystem.writeString(updated, relativePath: task.noteRelativePath)
            reloadNotes()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Creates a new task directly from the Tasks window, appending it to the chosen note (default `Tasks.md`).
    public func createTask(text: String, tags: [String] = [], inNoteRelativePath targetPath: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let notePath = targetPath ?? VaultPaths.defaultTasksNote
        if !fileSystem.fileExists(relativePath: notePath) {
            let initial = "# Tasks\n\n"
            try? fileSystem.writeString(initial, relativePath: notePath)
        }

        var taskLine = "- [ ] \(trimmed)"
        let existingInlineTags = Set(MarkdownParser.extractInlineTags(from: trimmed))
        let extraTags = tags
            .map(TagNormalizer.normalize)
            .filter { !$0.isEmpty && !existingInlineTags.contains($0) }
        if !extraTags.isEmpty {
            taskLine += " " + extraTags.map { "#\($0)" }.joined(separator: " ")
        }

        do {
            let raw = (try? fileSystem.readString(relativePath: notePath)) ?? "# Tasks\n\n"
            let separator = raw.isEmpty || raw.hasSuffix("\n") ? "" : "\n"
            let updated = raw + separator + taskLine + "\n"
            try fileSystem.writeString(updated, relativePath: notePath)
            reloadNotes()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Markdown Import

    @discardableResult
    public func importMarkdown(from urls: [URL], intoFolder folder: String = "") -> MarkdownImportSummary? {
        do {
            let summary = try importer.importURLs(urls, intoFolder: folder)
            reloadNotes()
            reloadStoredFiles()
            return summary
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Automatic Image Embedding

    public func embedImage(_ image: NSImage, preferredName: String = "image") -> String? {
        do {
            let path = try attachmentManager.saveImage(image, preferredName: preferredName)
            reloadStoredFiles()
            return path
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    public func embedImageFile(from url: URL) -> String? {
        do {
            let path = try attachmentManager.importImageFile(from: url)
            reloadStoredFiles()
            return path
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - In-Built File Storage & Tagging

    /// Imports a single external file into `files/<subfolder>/` and returns its vault-relative path.
    public func importStoredFile(
        from url: URL,
        preferredFileName: String? = nil,
        intoSubfolder subfolder: String = "",
        tags: [String] = []
    ) -> String? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }

        let cleanSub = subfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let baseDir = cleanSub.isEmpty ? VaultPaths.filesDirectory : "\(VaultPaths.filesDirectory)/\(cleanSub)"
        let normalizedTags = tags.map(TagNormalizer.normalize).filter { !$0.isEmpty }
        let rawName = preferredFileName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = (rawName?.isEmpty == false ? rawName! : url.lastPathComponent)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")

        do {
            try fileSystem.ensureDirectoryExists(relativePath: baseDir)
            let destPath = uniqueStoredFilePath(inDirectory: baseDir, fileName: fileName)
            try fileSystem.copyExternalFile(from: url, toRelativePath: destPath)
            if !normalizedTags.isEmpty {
                var rec = metadata.fileRecords[destPath] ?? StoredFileMetadataRecord()
                rec.tags = Array(Set(rec.tags + normalizedTags)).sorted()
                metadata.fileRecords[destPath] = rec
                saveMetadata()
            }
            reloadStoredFiles()
            return destPath
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    public func importStoredFiles(from urls: [URL], intoSubfolder subfolder: String = "", tags: [String] = []) {
        let cleanSub = subfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let baseDir = cleanSub.isEmpty ? VaultPaths.filesDirectory : "\(VaultPaths.filesDirectory)/\(cleanSub)"
        let normalizedTags = tags.map(TagNormalizer.normalize).filter { !$0.isEmpty }

        do {
            try fileSystem.ensureDirectoryExists(relativePath: baseDir)
            for url in urls {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    try importStoredDirectory(url, intoBase: "\(baseDir)/\(url.lastPathComponent)", tags: normalizedTags)
                } else {
                    let destPath = uniqueStoredFilePath(inDirectory: baseDir, fileName: url.lastPathComponent)
                    try fileSystem.copyExternalFile(from: url, toRelativePath: destPath)
                    if !normalizedTags.isEmpty {
                        var rec = metadata.fileRecords[destPath] ?? StoredFileMetadataRecord()
                        rec.tags = Array(Set(rec.tags + normalizedTags)).sorted()
                        metadata.fileRecords[destPath] = rec
                    }
                }
            }
            saveMetadata()
            reloadStoredFiles()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func importStoredDirectory(_ dirURL: URL, intoBase baseDir: String, tags: [String]) throws {
        try fileSystem.ensureDirectoryExists(relativePath: baseDir)
        guard let enumerator = FileManager.default.enumerator(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let prefix = dirURL.standardizedFileURL.path.hasSuffix("/")
            ? dirURL.standardizedFileURL.path
            : dirURL.standardizedFileURL.path + "/"

        for case let itemURL as URL in enumerator {
            let std = itemURL.standardizedFileURL
            let values = try? std.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true { continue }
            guard std.path.hasPrefix(prefix) else { continue }
            let rel = String(std.path.dropFirst(prefix.count))
            let parentRel = (rel as NSString).deletingLastPathComponent
            let targetDir = parentRel.isEmpty ? baseDir : "\(baseDir)/\(parentRel)"
            let destPath = uniqueStoredFilePath(inDirectory: targetDir, fileName: std.lastPathComponent)
            try fileSystem.copyExternalFile(from: std, toRelativePath: destPath)
            if !tags.isEmpty {
                var rec = metadata.fileRecords[destPath] ?? StoredFileMetadataRecord()
                rec.tags = Array(Set(rec.tags + tags)).sorted()
                metadata.fileRecords[destPath] = rec
            }
        }
    }

    public func createStoredFileFolder(named name: String, inSubfolder subfolder: String = "") {
        let sanitized = sanitizeNoteFileName(name)
        let cleanSub = subfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let rel = cleanSub.isEmpty
            ? "\(VaultPaths.filesDirectory)/\(sanitized)"
            : "\(VaultPaths.filesDirectory)/\(cleanSub)/\(sanitized)"
        do {
            try fileSystem.ensureDirectoryExists(relativePath: rel)
            reloadStoredFiles()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func addTag(_ tag: String, toStoredFile relativePath: String) {
        let norm = TagNormalizer.normalize(tag)
        guard !norm.isEmpty else { return }
        var record = metadata.fileRecords[relativePath] ?? StoredFileMetadataRecord()
        if !record.tags.contains(norm) {
            record.tags.append(norm)
            record.tags.sort()
            metadata.fileRecords[relativePath] = record
            saveMetadata()
            reloadStoredFiles()
        }
    }

    public func removeTag(_ tag: String, fromStoredFile relativePath: String) {
        let norm = TagNormalizer.normalize(tag)
        guard var record = metadata.fileRecords[relativePath] else { return }
        record.tags.removeAll { $0 == norm }
        metadata.fileRecords[relativePath] = record
        saveMetadata()
        reloadStoredFiles()
    }

    /// Moves a stored file to the vault's `trash/` folder instead of permanently deleting it.
    public func deleteStoredFile(at relativePath: String, deletedAt: Date = Date()) {
        guard fileSystem.fileExists(relativePath: relativePath) else { return }
        let existingFile = storedFiles.first { $0.relativePath == relativePath }
        let fileName = (relativePath as NSString).lastPathComponent
        let fileSize = existingFile?.fileSize ?? Int64((try? fileSystem.readData(relativePath: relativePath).count) ?? 0)

        let id = UUID().uuidString
        let trashRelPath = "\(VaultPaths.trashDirectory)/\(id)-\(fileName)"

        do {
            try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.trashDirectory)
            try fileSystem.moveItem(fromRelativePath: relativePath, toRelativePath: trashRelPath)
            let savedRecord = metadata.fileRecords.removeValue(forKey: relativePath)
            let item = TrashedItem(
                id: id,
                kind: .file,
                originalRelativePath: relativePath,
                trashRelativePath: trashRelPath,
                title: fileName,
                deletedAt: deletedAt,
                fileSize: fileSize,
                wasPinned: false,
                storedFileRecord: savedRecord
            )
            metadata.trashedItems.append(item)
            saveMetadata()
            reloadStoredFiles()
            reloadTrash()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Trash Folder Management

    /// Current auto-purge retention window in days (`0` = never auto-purge).
    public var trashRetentionDays: Int {
        metadata.trashRetentionDays
    }

    /// Updates the trash auto-purge timeframe in days (`0` disables automatic purging).
    public func setTrashRetentionDays(_ days: Int) {
        let clamped = max(0, days)
        guard metadata.trashRetentionDays != clamped else { return }
        metadata.trashRetentionDays = clamped
        saveMetadata()
    }

    public func trashedItem(id: String) -> TrashedItem? {
        trashedItems.first { $0.id == id }
    }

    /// Reads the plain Markdown contents of a trashed note for read-only preview.
    public func previewMarkdown(for item: TrashedItem) -> String? {
        guard item.kind == .note else { return nil }
        return try? fileSystem.readString(relativePath: item.trashRelativePath)
    }

    /// Restores a trashed note or stored file back to its original location (or a non-colliding sibling name if occupied).
    /// Returns the restored vault-relative path on success, or `nil` on failure.
    @discardableResult
    public func restoreTrashedItem(id: String) -> String? {
        guard let index = metadata.trashedItems.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let item = metadata.trashedItems[index]
        guard fileSystem.fileExists(relativePath: item.trashRelativePath) else {
            metadata.trashedItems.remove(at: index)
            saveMetadata()
            reloadTrash()
            return nil
        }

        let originalDir = (item.originalRelativePath as NSString).deletingLastPathComponent
        let originalFileName = (item.originalRelativePath as NSString).lastPathComponent
        let destination = uniquePath(inFolder: originalDir, fileName: originalFileName)

        do {
            if !originalDir.isEmpty {
                try fileSystem.ensureDirectoryExists(relativePath: originalDir)
            }
            try fileSystem.moveItem(fromRelativePath: item.trashRelativePath, toRelativePath: destination)
            metadata.trashedItems.remove(at: index)

            switch item.kind {
            case .note:
                if item.wasPinned && !metadata.pinnedNotePaths.contains(destination) {
                    metadata.pinnedNotePaths.insert(destination, at: 0)
                }
                saveMetadata()
                reloadNotes()
            case .file:
                if let record = item.storedFileRecord {
                    metadata.fileRecords[destination] = record
                }
                saveMetadata()
                reloadStoredFiles()
            }

            reloadTrash()
            return destination
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }

    /// Permanently deletes a single item from Trash. This cannot be undone.
    public func permanentlyDeleteTrashedItem(id: String) {
        guard let index = metadata.trashedItems.firstIndex(where: { $0.id == id }) else {
            return
        }
        let item = metadata.trashedItems[index]
        do {
            try fileSystem.deleteItem(relativePath: item.trashRelativePath)
            metadata.trashedItems.remove(at: index)
            saveMetadata()
            reloadTrash()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Permanently deletes all items currently in Trash. This cannot be undone.
    public func emptyTrash() {
        do {
            for item in metadata.trashedItems {
                try? fileSystem.deleteItem(relativePath: item.trashRelativePath)
            }
            if fileSystem.isDirectory(relativePath: VaultPaths.trashDirectory) {
                let leftovers = (try? fileSystem.listFilesRecursively(under: VaultPaths.trashDirectory)) ?? []
                for entry in leftovers {
                    try? fileSystem.deleteItem(relativePath: entry.relativePath)
                }
            }
            metadata.trashedItems.removeAll()
            saveMetadata()
            reloadTrash()
        }
    }

    /// Permanently removes any trashed items older than `trashRetentionDays` relative to `now`.
    /// Returns the number of purged items.
    @discardableResult
    public func purgeExpiredTrashItems(now: Date = Date()) -> Int {
        guard !isLocked else { return 0 }
        let retention = metadata.trashRetentionDays
        guard retention > 0 else { return 0 }

        var remaining: [TrashedItem] = []
        var purgedCount = 0

        for item in metadata.trashedItems {
            if item.isExpired(retentionDays: retention, now: now) {
                try? fileSystem.deleteItem(relativePath: item.trashRelativePath)
                purgedCount += 1
            } else {
                remaining.append(item)
            }
        }

        if purgedCount > 0 {
            metadata.trashedItems = remaining
            saveMetadata()
            reloadTrash()
        }
        return purgedCount
    }

    private func reloadTrash() {
        var validItems: [TrashedItem] = []
        var pruned = false
        for item in metadata.trashedItems {
            if fileSystem.fileExists(relativePath: item.trashRelativePath) {
                validItems.append(item)
            } else {
                pruned = true
            }
        }
        if pruned {
            metadata.trashedItems = validItems
            saveMetadata()
        }
        self.trashedItems = validItems.sorted { $0.deletedAt > $1.deletedAt }
    }

    public func resolvedURL(for relativePath: String) -> URL {
        fileSystem.resolvedURL(forRelativePath: relativePath)
    }

    /// Returns a URL readable by macOS frameworks (QuickLook, AVPlayer, NSWorkspace).
    /// For encrypted vaults, materializes a decrypted copy in an owner-only temporary session directory.
    public func readableFileURL(for relativePath: String) -> URL {
        fileSystem.readableFileURL(forRelativePath: relativePath)
    }

    /// Removes any decrypted temporary preview files created while the vault was unlocked.
    public func purgeDecryptedTemporaryFiles() {
        encryptedFileSystem?.purgeTemporaryFiles()
    }

    // MARK: - Vault Encryption Lifecycle

    /// Encrypts all existing vault files in-place using per-file AES-256-GCM and returns the generated recovery key.
    @discardableResult
    public func enableEncryption(passphrase: String, saveToKeychain: Bool = false) throws -> String {
        guard !isEncrypted else {
            throw VaultEncryptionError.vaultAlreadyEncrypted
        }

        let (manifest, masterKey, recoveryKey) = try VaultCrypto.createManifest(
            passphrase: passphrase,
            kdfIterations: kdfIterations,
            keychainUnlockEnabled: saveToKeychain
        )

        // Ensure metadata exists and reflects encryption state before encrypting all files.
        metadata.encryptionEnabled = true
        saveMetadata()

        let pathsToEncrypt = try collectEncryptableFilePaths()
        for path in pathsToEncrypt {
            let raw = try localFileSystem.readData(relativePath: path)
            if !VaultCrypto.isEncryptedFileData(raw) {
                let encrypted = try VaultCrypto.encryptFileData(raw, using: masterKey, vaultID: manifest.vaultID)
                try localFileSystem.writeData(encrypted, relativePath: path)
            }
        }

        try writeEncryptionManifest(manifest)

        if saveToKeychain {
            do {
                try keyStorage.saveMasterKey(masterKey, forVaultID: manifest.vaultID)
            } catch {
                // Keep encryption active even if Keychain save fails; update manifest flag cleanly.
                var fallbackManifest = manifest
                fallbackManifest.keychainUnlockEnabled = false
                try? writeEncryptionManifest(fallbackManifest)
                completeUnlock(with: masterKey, manifest: fallbackManifest)
                throw error
            }
        }

        completeUnlock(with: masterKey, manifest: manifest)
        return recoveryKey
    }

    /// Unlocks an encrypted vault using the user's passphrase.
    public func unlock(passphrase: String) throws {
        guard isEncrypted, let manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        let masterKey = try VaultCrypto.unwrapMasterKey(from: manifest, passphrase: passphrase)
        completeUnlock(with: masterKey, manifest: manifest)
    }

    /// Unlocks an encrypted vault using the recovery key.
    public func unlock(recoveryKey: String) throws {
        guard isEncrypted, let manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        let masterKey = try VaultCrypto.unwrapMasterKey(from: manifest, recoveryKey: recoveryKey)
        completeUnlock(with: masterKey, manifest: manifest)
    }

    /// Unlocks an encrypted vault using the master key saved in macOS Keychain (optionally guarded by Touch ID / system password).
    public func unlockWithKeychain(authenticateBiometrics: Bool = true) async throws {
        guard isEncrypted, let manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        guard manifest.keychainUnlockEnabled else {
            throw VaultEncryptionError.keychainError("Keychain unlock is not enabled for this vault.")
        }
        if authenticateBiometrics {
            try await keyStorage.authenticateUser(reason: "Unlock your encrypted Biseo vault")
        }
        guard let masterKey = try keyStorage.loadMasterKey(forVaultID: manifest.vaultID) else {
            throw VaultEncryptionError.keychainError("No saved vault key found in Keychain.")
        }
        // Verify key against encrypted metadata if present before unlocking.
        if localFileSystem.fileExists(relativePath: VaultPaths.metadataFile) {
            let raw = try localFileSystem.readData(relativePath: VaultPaths.metadataFile)
            if VaultCrypto.isEncryptedFileData(raw) {
                _ = try VaultCrypto.decryptFileData(raw, using: masterKey, vaultID: manifest.vaultID)
            }
        }
        completeUnlock(with: masterKey, manifest: manifest)
    }

    /// Locks the current encrypted vault, clearing decrypted notes/files/keys from memory and purging temporary files.
    public func lockVault() {
        guard isEncrypted, !isLocked else { return }
        encryptedFileSystem?.purgeTemporaryFiles()
        encryptedFileSystem = nil
        activeMasterKey = nil
        fileSystem = localFileSystem
        attachmentManager = AttachmentManager(fileSystem: localFileSystem)
        importer = MarkdownImporter(fileSystem: localFileSystem, attachmentManager: attachmentManager)
        notes = []
        noteFolders = []
        storedFiles = []
        fileFolders = []
        trashedItems = []
        metadata = VaultMetadata(encryptionEnabled: true)
        isLocked = true
    }

    /// Changes the vault passphrase without re-encrypting vault files (re-wraps the master key with a new salt).
    public func changePassphrase(currentPassphrase: String, newPassphrase: String) throws {
        guard isEncrypted, let manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        guard !isLocked else {
            throw VaultEncryptionError.vaultLocked
        }
        let verifiedMasterKey = try VaultCrypto.unwrapMasterKey(from: manifest, passphrase: currentPassphrase)
        let updated = try VaultCrypto.rewrapPassphrase(
            in: manifest,
            masterKey: verifiedMasterKey,
            newPassphrase: newPassphrase
        )
        try writeEncryptionManifest(updated)
        self.encryptionManifest = updated
    }

    /// Generates a new recovery key (invalidating the previous recovery key) after verifying the current passphrase.
    @discardableResult
    public func regenerateRecoveryKey(passphrase: String) throws -> String {
        guard isEncrypted, let manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        guard !isLocked else {
            throw VaultEncryptionError.vaultLocked
        }
        let verifiedMasterKey = try VaultCrypto.unwrapMasterKey(from: manifest, passphrase: passphrase)
        let (updated, newRecoveryKey) = try VaultCrypto.rewrapRecoveryKey(
            in: manifest,
            masterKey: verifiedMasterKey
        )
        try writeEncryptionManifest(updated)
        self.encryptionManifest = updated
        return newRecoveryKey
    }

    /// Enables or disables Touch ID / macOS Keychain unlock for the currently unlocked encrypted vault.
    public func setKeychainUnlockEnabled(_ enabled: Bool) throws {
        guard isEncrypted, var manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        guard !isLocked, let masterKey = activeMasterKey else {
            throw VaultEncryptionError.vaultLocked
        }

        if enabled {
            try keyStorage.saveMasterKey(masterKey, forVaultID: manifest.vaultID)
        } else {
            try keyStorage.deleteMasterKey(forVaultID: manifest.vaultID)
        }

        manifest.keychainUnlockEnabled = enabled
        manifest.updatedAt = Date()
        try writeEncryptionManifest(manifest)
        self.encryptionManifest = manifest
    }

    /// Decrypts all vault files back to plaintext on disk and disables vault encryption.
    public func disableEncryption(passphrase: String) throws {
        guard isEncrypted, let manifest = encryptionManifest else {
            throw VaultEncryptionError.vaultNotEncrypted
        }
        guard !isLocked else {
            throw VaultEncryptionError.vaultLocked
        }

        let masterKey = try VaultCrypto.unwrapMasterKey(from: manifest, passphrase: passphrase)
        let pathsToDecrypt = try collectEncryptableFilePaths()
        for path in pathsToDecrypt {
            let raw = try localFileSystem.readData(relativePath: path)
            if VaultCrypto.isEncryptedFileData(raw) {
                let plaintext = try VaultCrypto.decryptFileData(raw, using: masterKey, vaultID: manifest.vaultID)
                try localFileSystem.writeData(plaintext, relativePath: path)
            }
        }

        try localFileSystem.deleteItem(relativePath: VaultPaths.encryptionManifestFile)
        try? keyStorage.deleteMasterKey(forVaultID: manifest.vaultID)

        encryptedFileSystem?.purgeTemporaryFiles()
        encryptedFileSystem = nil
        activeMasterKey = nil
        fileSystem = localFileSystem
        attachmentManager = AttachmentManager(fileSystem: localFileSystem)
        importer = MarkdownImporter(fileSystem: localFileSystem, attachmentManager: attachmentManager)
        encryptionManifest = nil
        isEncrypted = false
        isLocked = false

        metadata.encryptionEnabled = false
        saveMetadata()
        refreshAll()
    }

    private func completeUnlock(with masterKey: VaultMasterKey, manifest: VaultEncryptionManifest) {
        encryptedFileSystem?.purgeTemporaryFiles()
        let encFS = EncryptedVaultFileSystem(
            underlying: localFileSystem,
            masterKey: masterKey,
            vaultID: manifest.vaultID
        )
        self.activeMasterKey = masterKey
        self.encryptedFileSystem = encFS
        self.fileSystem = encFS
        self.attachmentManager = AttachmentManager(fileSystem: encFS)
        self.importer = MarkdownImporter(fileSystem: encFS, attachmentManager: self.attachmentManager)
        self.encryptionManifest = manifest
        self.isEncrypted = true
        self.isLocked = false

        try? encFS.ensureDirectoryExists(relativePath: VaultPaths.metadataDirectory)
        try? encFS.ensureDirectoryExists(relativePath: VaultPaths.attachmentsDirectory)
        try? encFS.ensureDirectoryExists(relativePath: VaultPaths.filesDirectory)
        try? encFS.ensureDirectoryExists(relativePath: VaultPaths.trashDirectory)
        loadMetadata()
        purgeExpiredTrashItems()
        refreshAll()
    }

    private func loadEncryptionManifest() throws -> VaultEncryptionManifest {
        let data = try localFileSystem.readData(relativePath: VaultPaths.encryptionManifestFile)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(VaultEncryptionManifest.self, from: data)
        } catch {
            throw VaultEncryptionError.manifestCorrupted(error.localizedDescription)
        }
    }

    private func writeEncryptionManifest(_ manifest: VaultEncryptionManifest) throws {
        try localFileSystem.ensureDirectoryExists(relativePath: VaultPaths.metadataDirectory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try localFileSystem.writeData(data, relativePath: VaultPaths.encryptionManifestFile)
    }

    private func collectEncryptableFilePaths() throws -> [String] {
        var paths = Set<String>()

        // 1. All visible files under vault root (notes, attachments, files)
        for entry in try localFileSystem.listFilesRecursively(under: "") {
            paths.insert(entry.relativePath)
        }

        // 2. Metadata files inside `.biseo/` (excluding encryption.json and custom CSS themes)
        if localFileSystem.isDirectory(relativePath: VaultPaths.metadataDirectory) {
            for entry in try localFileSystem.listFilesRecursively(under: VaultPaths.metadataDirectory) {
                let norm = localFileSystem.normalizeRelativePath(entry.relativePath)
                if norm == VaultPaths.encryptionManifestFile { continue }
                if norm == VaultPaths.themesDirectory || norm.hasPrefix(VaultPaths.themesDirectory + "/") { continue }
                paths.insert(norm)
            }
        }

        return paths.sorted()
    }

    // MARK: - Metadata Persistence

    public func setPreferredEditorMode(_ mode: NoteEditorMode) {
        metadata.preferredEditorMode = mode
        saveMetadata()
    }

    private func loadMetadata() {
        guard fileSystem.fileExists(relativePath: VaultPaths.metadataFile),
              let data = try? fileSystem.readData(relativePath: VaultPaths.metadataFile),
              let decoded = try? JSONDecoder().decode(VaultMetadata.self, from: data) else {
            return
        }
        self.metadata = decoded
    }

    private func saveMetadata() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(metadata)
            try fileSystem.writeData(data, relativePath: VaultPaths.metadataFile)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Helpers & Starter Seed

    private func uniquePath(inFolder folder: String, fileName: String) -> String {
        let cleanFolder = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let nsName = fileName as NSString
        let base = nsName.deletingPathExtension
        let ext = nsName.pathExtension

        var candidate = cleanFolder.isEmpty ? fileName : "\(cleanFolder)/\(fileName)"
        var counter = 1
        while fileSystem.fileExists(relativePath: candidate) {
            let numbered = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = cleanFolder.isEmpty ? numbered : "\(cleanFolder)/\(numbered)"
            counter += 1
        }
        return candidate
    }

    private func uniqueStoredFilePath(inDirectory dir: String, fileName: String) -> String {
        var candidate = "\(dir)/\(fileName)"
        let nsName = fileName as NSString
        let base = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        var counter = 1
        while fileSystem.fileExists(relativePath: candidate) {
            let numbered = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = "\(dir)/\(numbered)"
            counter += 1
        }
        return candidate
    }

    private func sanitizeNoteFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: invalid)
            .joined(separator: "-")
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    private func seedStarterNotes() {
        let welcomeBody = """
        # Welcome to Biseo

        Biseo is your native macOS desktop assistant built on plain, portable Markdown files. Before using Biseo in your daily workflow, please read the [[Obligatory Disclaimer]].

        ## Key Features
        - **Easy & Pro Modes**: Switch between visual rich-text editing (**Easy**) and raw Markdown with syntax highlighting and optional split preview (**Pro**) anytime using the toggle above (`⌥⌘1` / `⌥⌘2`).
        - **Slash Commands & Command Palette**: Type `/` anywhere in a note for quick Markdown formatting, tables, dividers, dates, images, and links. Press `⇧⌘P` for the app-wide Command Palette.
        - **Wiki-Links & External Links**: Click [[Getting Started]] or type any `[[New Note]]` link — clicking an uncreated link automatically creates the Markdown file! Use **Web Link** in the formatting bar (or `/url`) to add external `[text](url)` links from highlighted text or fields.
        - **Tasks Everywhere**: Tasks (`- [ ]` / `- [x]`) written inside any note automatically appear in the **Tasks** view with `#tag` filtering and in-place toggling.
        - **Embedded Images & File Vault**: Paste (`⌘V`) or drag-and-drop images directly into a note to store them automatically in `attachments/`, and store arbitrary files in **Files** organized with `#tags` and QuickLook preview.
        - **CSS Themes & System Schedule**: Open **Settings (`⌘,`) → Appearance** to pick from built-in light and dark theme families (Biseo, Catppuccin, Ayu, Dainty, GitHub, Dracula, Tokyo Night, and more), follow macOS's light/dark schedule automatically, or import custom `.css` themes.
        - **Optional AI Assistant (BYOK)**: AI features stay hidden until you configure a provider in **Settings (`⌘,`) → AI Agent** (OpenRouter, OpenAI, Anthropic, Google Gemini, local Ollama, or custom endpoints, plus optional image/video generation).

        ## Quick Tasks
        - [ ] Read the [[Obligatory Disclaimer]] #onboarding
        - [ ] Try typing `/` in a note to explore Slash Commands, or press `⇧⌘P` for the Command Palette #onboarding
        - [ ] Try switching between Easy and Pro mode (`⌥⌘1` / `⌥⌘2`) #onboarding
        - [ ] Click [[Project Ideas]] to auto-create a linked note #onboarding
        - [ ] Pick a theme or enable Follow System Appearance in Settings (`⌘,`) #onboarding
        - [ ] Drag a file into the Files vault and add a tag #files
        """

        let gettingStartedBody = """
        # Getting Started

        All of your notes are stored as standard `.md` files inside your vault folder, making it easy to back up, export, or open them with any other editor.

        ## Tips & Shortcuts
        - **Formatting & Links**: Highlight text and click **Web Link** in the formatting bar to turn it into a clickable external link, or click **Link Note** to insert a `[[Wiki-Link]]`.
        - **Inline Slash Commands (`/`)**: Type `/h1`, `/todo`, `/table`, `/url`, `/photo`, `/date`, and more right where you're writing.
        - **Inspector (`⌥⌘I`)**: Toggle the right-hand inspector to see outgoing links, backlinks, and tasks for the current note.
        - **Themes (`⌘,`)**: Choose Light, Dark, or **Auto (System)** for theme families that include both modes, or drop custom `.css` files into `~/Library/Application Support/Biseo/Themes`.
        - **Optional AI Agent (`⌘,`)**: If you want AI writing or media generation, add your API key (or choose local Ollama) in **Settings → AI Agent** to unlock **Ask AI (`⌘K`)** and AI slash commands.

        See also: [[Welcome to Biseo]] · [[Obligatory Disclaimer]]

        ## Setup Checklist
        - [ ] Import an existing Markdown folder via **File → Import Markdown Files or Folder...** (`⇧⌘I`) #setup
        - [ ] Set up regular backups for your vault folder #setup
        - [x] Create your Biseo vault #setup
        """

        let disclaimerBody = """
        # Obligatory Disclaimer

        The Biseo app is a personal project that I am opening up to the wider world to get useful feedback and possible feature requests. It is alpha software and does not come with any warranty. While I wouldn't do it purposely, it is entirely possible that, through unforseen error, it could completely bork your data. I highly encourage you to keep backups of your files if you decide to use Biseo as part of your daily workflow.

        ## Feature Requests

        Anyone is welcome to file bug reports or feature requests via the [Github Repository](https://github.com/knightlightdigital/Biseo/issues). Features will be prioritized by upvotes and completed as time allows. Anyone who wishes to contribute can download the code, make changes, and create a pull request.

        ## Related Disclaimers

        Biseo includes AI features which require you to plugin your own API keys from OpenRouter. Please remember you are responsible for any charges incurred through your OpenRouter account. Image and video models, which Biseo supports, can get extremely expensive. Make sure you know what you're doing if you integrate AI services in the app.

        A helpful note: OpenRouter has a number of models (such as Z.ai GLM Free) that are free to use and good for general purposes. Other providers such as DeepSeek and Kimi provide more advanced models that are inexpensive and more capable. Biseo makes it easy to select other models in the AI settings panel so try them out and see what works best for you.

        ## Contact

        E-mail: [david@knightlight.digital](mailto:david@knightlight.digital)
        Web: [Knightlight Digital LLC](https://knightlight.digital)
        Github: [https://github.com/knightlightdigital/Biseo](https://github.com/knightlightdigital/Biseo)
        """

        let rawWelcome = MarkdownParser.serialize(title: nil, frontmatterTags: ["welcome", "guide"], body: welcomeBody)
        let rawGettingStarted = MarkdownParser.serialize(title: nil, frontmatterTags: ["guide"], body: gettingStartedBody)
        let rawDisclaimer = MarkdownParser.serialize(title: nil, frontmatterTags: ["welcome", "disclaimer"], body: disclaimerBody)

        try? fileSystem.writeString(rawWelcome, relativePath: "Welcome to Biseo.md")
        try? fileSystem.writeString(rawGettingStarted, relativePath: "Getting Started.md")
        try? fileSystem.writeString(rawDisclaimer, relativePath: "Obligatory Disclaimer.md")
    }
}
