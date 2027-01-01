import Foundation

/// Abstraction over vault file I/O.
/// Designed so future encryption (e.g. AES-GCM container), cloud sync (iCloud/S3/WebDAV),
/// or virtual providers can wrap or replace `LocalVaultFileSystem` without changing domain or UI code.
public protocol VaultFileSystem: Sendable {
    var rootURL: URL { get }

    func ensureDirectoryExists(relativePath: String) throws
    func fileExists(relativePath: String) -> Bool
    func isDirectory(relativePath: String) -> Bool
    func readData(relativePath: String) throws -> Data
    func readString(relativePath: String) throws -> String
    func writeData(_ data: Data, relativePath: String) throws
    func writeString(_ string: String, relativePath: String) throws
    func copyExternalFile(from sourceURL: URL, toRelativePath relativePath: String) throws
    func moveItem(fromRelativePath source: String, toRelativePath destination: String) throws
    func deleteItem(relativePath: String) throws
    func listFilesRecursively(under relativePath: String) throws -> [VaultFileEntry]
    func listDirectoriesRecursively(under relativePath: String) throws -> [String]
    func resolvedURL(forRelativePath relativePath: String) -> URL
    /// Returns a URL whose contents can be read directly by macOS frameworks (QuickLook, AVPlayer, NSWorkspace).
    /// For plain vaults this is identical to `resolvedURL`; for encrypted vaults it materializes a temporary decrypted file.
    func readableFileURL(forRelativePath relativePath: String) -> URL
}

public extension VaultFileSystem {
    func readableFileURL(forRelativePath relativePath: String) -> URL {
        resolvedURL(forRelativePath: relativePath)
    }
}

public struct VaultFileEntry: Sendable, Hashable {
    public let relativePath: String
    public let fileSize: Int64
    public let createdAt: Date
    public let modifiedAt: Date
    public let isDirectory: Bool

    public init(
        relativePath: String,
        fileSize: Int64,
        createdAt: Date,
        modifiedAt: Date,
        isDirectory: Bool
    ) {
        self.relativePath = relativePath
        self.fileSize = fileSize
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.isDirectory = isDirectory
    }
}

public enum VaultFileSystemError: LocalizedError, Sendable {
    case invalidRelativePath(String)
    case fileNotFound(String)
    case encodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRelativePath(let path):
            return "Invalid vault path: \(path)"
        case .fileNotFound(let path):
            return "File not found in vault: \(path)"
        case .encodingError(let path):
            return "Unable to decode UTF-8 text from: \(path)"
        }
    }
}

/// Default local filesystem implementation storing plain files on disk.
public final class LocalVaultFileSystem: VaultFileSystem, @unchecked Sendable {
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }

    public func resolvedURL(forRelativePath relativePath: String) -> URL {
        let cleaned = normalizeRelativePath(relativePath)
        if cleaned.isEmpty {
            return rootURL
        }
        return rootURL.appendingPathComponent(cleaned).standardizedFileURL
    }

    private func validatedURL(forRelativePath relativePath: String) throws -> URL {
        let url = resolvedURL(forRelativePath: relativePath)
        let rootPath = rootURL.path
        guard url.path == rootPath || url.path.hasPrefix(rootPath + "/") else {
            throw VaultFileSystemError.invalidRelativePath(relativePath)
        }
        return url
    }

    public func normalizeRelativePath(_ path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix("/") {
            result.removeFirst()
        }
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    public func ensureDirectoryExists(relativePath: String) throws {
        let url = try validatedURL(forRelativePath: relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func fileExists(relativePath: String) -> Bool {
        guard let url = try? validatedURL(forRelativePath: relativePath) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    public func isDirectory(relativePath: String) -> Bool {
        guard let url = try? validatedURL(forRelativePath: relativePath) else { return false }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return exists && isDir.boolValue
    }

    public func readData(relativePath: String) throws -> Data {
        let url = try validatedURL(forRelativePath: relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw VaultFileSystemError.fileNotFound(relativePath)
        }
        return try Data(contentsOf: url)
    }

    public func readString(relativePath: String) throws -> String {
        let data = try readData(relativePath: relativePath)
        guard let string = String(data: data, encoding: .utf8) else {
            throw VaultFileSystemError.encodingError(relativePath)
        }
        return string
    }

    public func writeData(_ data: Data, relativePath: String) throws {
        let url = try validatedURL(forRelativePath: relativePath)
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public func writeString(_ string: String, relativePath: String) throws {
        guard let data = string.data(using: .utf8) else {
            throw VaultFileSystemError.encodingError(relativePath)
        }
        try writeData(data, relativePath: relativePath)
    }

    public func copyExternalFile(from sourceURL: URL, toRelativePath relativePath: String) throws {
        let destinationURL = try validatedURL(forRelativePath: relativePath)
        let parent = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    }

    public func moveItem(fromRelativePath source: String, toRelativePath destination: String) throws {
        let srcURL = try validatedURL(forRelativePath: source)
        let dstURL = try validatedURL(forRelativePath: destination)
        let parent = dstURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: srcURL, to: dstURL)
    }

    public func deleteItem(relativePath: String) throws {
        let url = try validatedURL(forRelativePath: relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func listFilesRecursively(under relativePath: String = "") throws -> [VaultFileEntry] {
        let baseURL = try validatedURL(forRelativePath: relativePath)
        guard FileManager.default.fileExists(atPath: baseURL.path) else { return [] }

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: baseURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        var entries: [VaultFileEntry] = []

        for case let fileURL as URL in enumerator {
            let standardized = fileURL.standardizedFileURL
            guard standardized.path.hasPrefix(rootPrefix) else { continue }
            let rel = String(standardized.path.dropFirst(rootPrefix.count))

            let values = try? standardized.resourceValues(forKeys: Set(keys))
            let isDir = values?.isDirectory ?? false
            if isDir { continue }

            entries.append(
                VaultFileEntry(
                    relativePath: rel,
                    fileSize: Int64(values?.fileSize ?? 0),
                    createdAt: values?.creationDate ?? Date(),
                    modifiedAt: values?.contentModificationDate ?? Date(),
                    isDirectory: false
                )
            )
        }

        return entries.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    public func listDirectoriesRecursively(under relativePath: String = "") throws -> [String] {
        let baseURL = try validatedURL(forRelativePath: relativePath)
        guard FileManager.default.fileExists(atPath: baseURL.path) else { return [] }

        guard let enumerator = FileManager.default.enumerator(
            at: baseURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        var dirs: [String] = []

        for case let dirURL as URL in enumerator {
            let standardized = dirURL.standardizedFileURL
            let values = try? standardized.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { continue }
            guard standardized.path.hasPrefix(rootPrefix) else { continue }
            let rel = String(standardized.path.dropFirst(rootPrefix.count))
            dirs.append(rel)
        }

        return dirs.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
