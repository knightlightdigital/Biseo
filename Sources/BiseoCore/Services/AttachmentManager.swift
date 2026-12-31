import AppKit
import Foundation

/// Handles automatic storage of pasted or dropped images inside the vault's `attachments/` folder.
public final class AttachmentManager: Sendable {
    private let fileSystem: VaultFileSystem

    public init(fileSystem: VaultFileSystem) {
        self.fileSystem = fileSystem
    }

    /// Saves an `NSImage` as PNG into `attachments/` and returns its relative vault path.
    public func saveImage(_ image: NSImage, preferredName: String = "image") throws -> String {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw AttachmentError.unableToEncodeImage
        }
        return try saveImageData(pngData, fileExtension: "png", preferredName: preferredName)
    }

    /// Copies an external image file into `attachments/` and returns its relative vault path.
    public func importImageFile(from sourceURL: URL) throws -> String {
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let data = try Data(contentsOf: sourceURL)
        return try saveImageData(data, fileExtension: ext, preferredName: baseName)
    }

    /// Saves raw image bytes into `attachments/` with a unique sanitized filename.
    public func saveImageData(_ data: Data, fileExtension: String, preferredName: String = "image") throws -> String {
        try fileSystem.ensureDirectoryExists(relativePath: VaultPaths.attachmentsDirectory)

        let sanitized = sanitizeFilename(preferredName)
        let timestamp = Self.timestampString()
        var candidate = "\(VaultPaths.attachmentsDirectory)/\(timestamp)-\(sanitized).\(fileExtension)"
        var counter = 1
        while fileSystem.fileExists(relativePath: candidate) {
            candidate = "\(VaultPaths.attachmentsDirectory)/\(timestamp)-\(sanitized)-\(counter).\(fileExtension)"
            counter += 1
        }

        try fileSystem.writeData(data, relativePath: candidate)
        return candidate
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned)
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "image" : String(collapsed.prefix(48))
    }

    private static func timestampString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }
}

public enum AttachmentError: LocalizedError, Sendable {
    case unableToEncodeImage

    public var errorDescription: String? {
        switch self {
        case .unableToEncodeImage:
            return "Unable to encode image to PNG data."
        }
    }
}
