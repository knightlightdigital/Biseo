import BiseoCore
import Foundation
import Testing

@Suite("Trash Folder & Auto-Purge Tests")
struct TrashTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-trash-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Deleting notes and stored files moves them to Trash and excludes them from active lists")
    @MainActor
    func deletingMovesToTrashInsteadOfImmediatePurge() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        #expect(store.trashRetentionDays == 7)

        let note = try #require(store.createNote(title: "Draft Proposal", inFolder: "Work", initialBody: "# Draft Proposal\n\nSecret content"))
        store.setNotePinned(true, at: note.relativePath)

        // Import a stored file with tags
        let sampleFile = dir.appendingPathComponent("outside-sample.txt")
        try "invoice data".write(to: sampleFile, atomically: true, encoding: .utf8)
        let storedPath = try #require(store.importStoredFile(from: sampleFile, preferredFileName: "invoice.txt", intoSubfolder: "Receipts", tags: ["finance", "tax"]))
        try? FileManager.default.removeItem(at: sampleFile)

        // Delete both
        store.deleteNote(at: note.relativePath)
        store.deleteStoredFile(at: storedPath)

        #expect(store.notes.isEmpty)
        #expect(store.storedFiles.isEmpty)
        #expect(!store.isNotePinned(note.relativePath))
        #expect(store.trashedItems.count == 2)

        let trashedNote = try #require(store.trashedItems.first { $0.kind == .note })
        #expect(trashedNote.title == "Draft Proposal")
        #expect(trashedNote.originalRelativePath == note.relativePath)
        #expect(trashedNote.wasPinned)
        #expect(store.fileSystem.fileExists(relativePath: trashedNote.trashRelativePath))
        #expect(store.previewMarkdown(for: trashedNote)?.contains("Secret content") == true)

        let trashedFile = try #require(store.trashedItems.first { $0.kind == .file })
        #expect(trashedFile.title == "invoice.txt")
        #expect(trashedFile.originalRelativePath == storedPath)
        #expect(trashedFile.storedFileRecord?.tags == ["finance", "tax"])
        #expect(store.fileSystem.fileExists(relativePath: trashedFile.trashRelativePath))

        // Verify trash persists across VaultStore reload and does not leak into notes/folders
        let reloaded = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        #expect(reloaded.notes.isEmpty)
        #expect(reloaded.storedFiles.isEmpty)
        #expect(!reloaded.noteFolders.contains(VaultPaths.trashDirectory))
        #expect(reloaded.trashedItems.count == 2)
    }

    @Test("Restores trashed notes and stored files including pin state, tags, and collision avoidance")
    @MainActor
    func restoresTrashedItemsCleanly() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let note = try #require(store.createNote(title: "Meeting Notes", inFolder: "Work", initialBody: "# Meeting Notes\n\nOriginal"))
        store.setNotePinned(true, at: note.relativePath)
        store.deleteNote(at: note.relativePath)

        // Create a colliding note at the same path before restoring
        _ = try #require(store.createNote(title: "Meeting Notes", inFolder: "Work", initialBody: "# Meeting Notes\n\nReplacement"))

        let trashedNote = try #require(store.trashedItems.first { $0.kind == .note })
        let restoredPath = try #require(store.restoreTrashedItem(id: trashedNote.id))
        #expect(restoredPath != note.relativePath)
        #expect(restoredPath.hasPrefix("Work/Meeting Notes "))
        #expect(store.note(at: restoredPath)?.body.contains("Original") == true)
        #expect(store.isNotePinned(restoredPath))
        #expect(store.trashedItems.isEmpty)

        // Stored file restore preserves tags
        let tmpFile = dir.appendingPathComponent("doc.txt")
        try "contract".write(to: tmpFile, atomically: true, encoding: .utf8)
        let storedPath = try #require(store.importStoredFile(from: tmpFile, preferredFileName: "contract.txt", tags: ["legal"]))
        try? FileManager.default.removeItem(at: tmpFile)

        store.deleteStoredFile(at: storedPath)
        let trashedFile = try #require(store.trashedItems.first { $0.kind == .file })
        let restoredFilePath = try #require(store.restoreTrashedItem(id: trashedFile.id))
        #expect(restoredFilePath == storedPath)
        let restoredFile = try #require(store.storedFiles.first { $0.relativePath == storedPath })
        #expect(restoredFile.tags == ["legal"])
        #expect(store.trashedItems.isEmpty)
    }

    @Test("Auto-purges items after default 7 days and respects custom retention timeframe setting")
    @MainActor
    func autoPurgeRespectsRetentionTimeframe() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let now = Date()
        let eightDaysAgo = now.addingTimeInterval(-8 * 86_400)
        let fourDaysAgo = now.addingTimeInterval(-4 * 86_400)
        let oneDayAgo = now.addingTimeInterval(-1 * 86_400)

        let oldNote = try #require(store.createNote(title: "Old Note"))
        let midNote = try #require(store.createNote(title: "Mid Note"))
        let freshNote = try #require(store.createNote(title: "Fresh Note"))

        store.deleteNote(at: oldNote.relativePath, deletedAt: eightDaysAgo)
        store.deleteNote(at: midNote.relativePath, deletedAt: fourDaysAgo)
        store.deleteNote(at: freshNote.relativePath, deletedAt: oneDayAgo)
        #expect(store.trashedItems.count == 3)

        // Default 7-day retention purges only the 8-day-old note
        let purgedDefault = store.purgeExpiredTrashItems(now: now)
        #expect(purgedDefault == 1)
        #expect(store.trashedItems.count == 2)
        #expect(!store.trashedItems.contains { $0.title == "Old Note" })

        // Lowering retention to 3 days persists and purges the 4-day-old note
        store.setTrashRetentionDays(3)
        let reloaded = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        #expect(reloaded.trashRetentionDays == 3)
        // Reload automatically ran purgeExpiredTrashItems(), so Mid Note is already purged
        #expect(reloaded.trashedItems.count == 1)
        #expect(reloaded.trashedItems.first?.title == "Fresh Note")

        // Setting retention to 0 (Never) prevents auto-purge even far in the future
        reloaded.setTrashRetentionDays(0)
        let farFuture = now.addingTimeInterval(365 * 86_400)
        let purgedWhenDisabled = reloaded.purgeExpiredTrashItems(now: farFuture)
        #expect(purgedWhenDisabled == 0)
        #expect(reloaded.trashedItems.count == 1)
    }

    @Test("Permanently deletes individual trashed items and empties Trash completely")
    @MainActor
    func permanentDeleteAndEmptyTrash() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let n1 = try #require(store.createNote(title: "One"))
        let n2 = try #require(store.createNote(title: "Two"))
        let n3 = try #require(store.createNote(title: "Three"))

        store.deleteNote(at: n1.relativePath)
        store.deleteNote(at: n2.relativePath)
        store.deleteNote(at: n3.relativePath)
        #expect(store.trashedItems.count == 3)

        let firstTrash = try #require(store.trashedItems.first { $0.title == "One" })
        store.permanentlyDeleteTrashedItem(id: firstTrash.id)
        #expect(store.trashedItems.count == 2)
        #expect(!store.fileSystem.fileExists(relativePath: firstTrash.trashRelativePath))

        store.emptyTrash()
        #expect(store.trashedItems.isEmpty)
        let remainingDiskFiles = try store.fileSystem.listFilesRecursively(under: VaultPaths.trashDirectory)
        #expect(remainingDiskFiles.isEmpty)
    }

    @Test("Trash works transparently with encrypted vaults")
    @MainActor
    func trashWorksWithEncryptedVault() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false, kdfIterations: 10_000)
        let note = try #require(store.createNote(title: "Confidential", initialBody: "# Confidential\n\nTop secret body"))
        _ = try store.enableEncryption(passphrase: "correct-horse-battery-staple", saveToKeychain: false)

        store.deleteNote(at: note.relativePath)
        let trashed = try #require(store.trashedItems.first)
        #expect(store.previewMarkdown(for: trashed)?.contains("Top secret body") == true)

        // Verify file on disk in trash/ is encrypted (not plaintext)
        let rawOnDisk = try Data(contentsOf: dir.appendingPathComponent(trashed.trashRelativePath))
        #expect(VaultCrypto.isEncryptedFileData(rawOnDisk))

        // Lock clears trash from memory; unlock restores it
        store.lockVault()
        #expect(store.trashedItems.isEmpty)

        try store.unlock(passphrase: "correct-horse-battery-staple")
        #expect(store.trashedItems.count == 1)

        let restoredPath = try #require(store.restoreTrashedItem(id: trashed.id))
        #expect(store.note(at: restoredPath)?.body.contains("Top secret body") == true)
    }
}
