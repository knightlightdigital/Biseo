import Foundation

/// Transparent per-file AES-256-GCM encryption layer wrapping `LocalVaultFileSystem`.
/// Preserves folder and filename structure on disk (cloud-sync friendly) while encrypting
/// every file's contents using the unlocked 256-bit vault master key.
public final class EncryptedVaultFileSystem: VaultFileSystem, @unchecked Sendable {
    public let underlying: LocalVaultFileSystem
    public let vaultID: String
    private let masterKey: VaultMasterKey
    private let tempLock = NSLock()
    private let tempSessionDirectory: URL
    private var materializedPaths: Set<String> = []

    public var rootURL: URL {
        underlying.rootURL
    }

    public init(underlying: LocalVaultFileSystem, masterKey: VaultMasterKey, vaultID: String) {
        self.underlying = underlying
        self.masterKey = masterKey
        self.vaultID = vaultID
        self.tempSessionDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-decrypted-\(UUID().uuidString)", isDirectory: true)
    }

    deinit {
        purgeTemporaryFiles()
    }

    private func isUnencryptedPath(_ relativePath: String) -> Bool {
        let norm = underlying.normalizeRelativePath(relativePath)
        return norm == VaultPaths.encryptionManifestFile
            || norm == VaultPaths.themesDirectory
            || norm.hasPrefix(VaultPaths.themesDirectory + "/")
    }

    public func ensureDirectoryExists(relativePath: String) throws {
        try underlying.ensureDirectoryExists(relativePath: relativePath)
    }

    public func fileExists(relativePath: String) -> Bool {
        underlying.fileExists(relativePath: relativePath)
    }

    public func isDirectory(relativePath: String) -> Bool {
        underlying.isDirectory(relativePath: relativePath)
    }

    public func readData(relativePath: String) throws -> Data {
        let raw = try underlying.readData(relativePath: relativePath)
        if isUnencryptedPath(relativePath) {
            return raw
        }
        return try VaultCrypto.decryptFileData(raw, using: masterKey, vaultID: vaultID)
    }

    public func readString(relativePath: String) throws -> String {
        let data = try readData(relativePath: relativePath)
        guard let string = String(data: data, encoding: .utf8) else {
            throw VaultFileSystemError.encodingError(relativePath)
        }
        return string
    }

    public func writeData(_ data: Data, relativePath: String) throws {
        if isUnencryptedPath(relativePath) {
            try underlying.writeData(data, relativePath: relativePath)
            return
        }
        let encrypted = try VaultCrypto.encryptFileData(data, using: masterKey, vaultID: vaultID)
        try underlying.writeData(encrypted, relativePath: relativePath)
        invalidateMaterializedCopy(forRelativePath: relativePath)
    }

    public func writeString(_ string: String, relativePath: String) throws {
        guard let data = string.data(using: .utf8) else {
            throw VaultFileSystemError.encodingError(relativePath)
        }
        try writeData(data, relativePath: relativePath)
    }

    public func copyExternalFile(from sourceURL: URL, toRelativePath relativePath: String) throws {
        let plaintext = try Data(contentsOf: sourceURL)
        try writeData(plaintext, relativePath: relativePath)
    }

    public func moveItem(fromRelativePath source: String, toRelativePath destination: String) throws {
        try underlying.moveItem(fromRelativePath: source, toRelativePath: destination)
        invalidateMaterializedCopy(forRelativePath: source)
        invalidateMaterializedCopy(forRelativePath: destination)
    }

    public func deleteItem(relativePath: String) throws {
        try underlying.deleteItem(relativePath: relativePath)
        invalidateMaterializedCopy(forRelativePath: relativePath)
    }

    public func listFilesRecursively(under relativePath: String = "") throws -> [VaultFileEntry] {
        let entries = try underlying.listFilesRecursively(under: relativePath)
        return entries.map { entry in
            let adjustedSize = max(0, entry.fileSize - Int64(VaultCrypto.fileEnvelopeOverhead))
            return VaultFileEntry(
                relativePath: entry.relativePath,
                fileSize: adjustedSize,
                createdAt: entry.createdAt,
                modifiedAt: entry.modifiedAt,
                isDirectory: entry.isDirectory
            )
        }
    }

    public func listDirectoriesRecursively(under relativePath: String = "") throws -> [String] {
        try underlying.listDirectoriesRecursively(under: relativePath)
    }

    public func resolvedURL(forRelativePath relativePath: String) -> URL {
        underlying.resolvedURL(forRelativePath: relativePath)
    }

    /// Decrypts `relativePath` into an owner-only (`0700`) temporary session directory so macOS
    /// QuickLook, AVPlayer, or external apps can read the file without decrypting the vault on disk.
    /// All temporary files are deleted when `purgeTemporaryFiles()` is called on lock/quit.
    public func readableFileURL(forRelativePath relativePath: String) -> URL {
        let normalized = underlying.normalizeRelativePath(relativePath)
        guard !normalized.isEmpty, !isUnencryptedPath(normalized) else {
            return underlying.resolvedURL(forRelativePath: relativePath)
        }

        // Validate path stays inside vault root before constructing temp path.
        let resolvedInVault = underlying.resolvedURL(forRelativePath: normalized)
        let rootPath = underlying.rootURL.path
        guard resolvedInVault.path == rootPath || resolvedInVault.path.hasPrefix(rootPath + "/") else {
            return resolvedInVault
        }

        tempLock.lock()
        defer { tempLock.unlock() }

        let tempURL = tempSessionDirectory.appendingPathComponent(normalized).standardizedFileURL
        guard tempURL.path.hasPrefix(tempSessionDirectory.standardizedFileURL.path + "/") else {
            return resolvedInVault
        }

        do {
            let fm = FileManager.default
            if !fm.fileExists(atPath: tempSessionDirectory.path) {
                try fm.createDirectory(
                    at: tempSessionDirectory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            }
            let parent = tempURL.deletingLastPathComponent()
            try fm.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )

            let plaintext = try readData(relativePath: normalized)
            try plaintext.write(to: tempURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
            materializedPaths.insert(normalized)
            return tempURL
        } catch {
            return resolvedInVault
        }
    }

    private func invalidateMaterializedCopy(forRelativePath relativePath: String) {
        let normalized = underlying.normalizeRelativePath(relativePath)
        tempLock.lock()
        defer { tempLock.unlock() }
        if materializedPaths.remove(normalized) != nil {
            let tempURL = tempSessionDirectory.appendingPathComponent(normalized)
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    /// Removes all decrypted temporary preview files created during this unlocked session.
    public func purgeTemporaryFiles() {
        tempLock.lock()
        defer { tempLock.unlock() }
        materializedPaths.removeAll()
        if FileManager.default.fileExists(atPath: tempSessionDirectory.path) {
            try? FileManager.default.removeItem(at: tempSessionDirectory)
        }
    }
}
