import Foundation

public struct MarkdownImportSummary: Sendable {
    public let importedNotesCount: Int
    public let importedAttachmentsCount: Int
    public let importedNotePaths: [String]
}

/// Imports external Markdown files or entire folders into the vault,
/// preserving folder hierarchy, YAML frontmatter, inline tags, and relative embedded images.
public final class MarkdownImporter: Sendable {
    private let fileSystem: VaultFileSystem
    private let attachmentManager: AttachmentManager

    private static let markdownImageRegex = try! NSRegularExpression(pattern: #"!\[([^\]]*)\]\(([^)]+)\)"#)
    private static let supportedMarkdownExtensions: Set<String> = ["md", "markdown", "mdown"]
    private static let supportedImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg"]

    public init(fileSystem: VaultFileSystem, attachmentManager: AttachmentManager) {
        self.fileSystem = fileSystem
        self.attachmentManager = attachmentManager
    }

    /// Imports one or more URLs (folders and/or individual `.md` files) into `targetFolder` (relative to vault root).
    public func importURLs(_ urls: [URL], intoFolder targetFolder: String = "") throws -> MarkdownImportSummary {
        var importedNotes: [String] = []
        var importedImages = 0

        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                let rootFolderName = url.lastPathComponent
                let destinationBase = joinRelative(targetFolder, rootFolderName)
                let (notes, images) = try importDirectory(at: url, destinationBase: destinationBase)
                importedNotes.append(contentsOf: notes)
                importedImages += images
            } else if Self.supportedMarkdownExtensions.contains(url.pathExtension.lowercased()) {
                let (notePath, images) = try importSingleMarkdownFile(
                    at: url,
                    destinationRelativeFolder: targetFolder,
                    allowedRoot: url.deletingLastPathComponent()
                )
                importedNotes.append(notePath)
                importedImages += images
            }
        }

        return MarkdownImportSummary(
            importedNotesCount: importedNotes.count,
            importedAttachmentsCount: importedImages,
            importedNotePaths: importedNotes
        )
    }

    private func importDirectory(at sourceDir: URL, destinationBase: String) throws -> ([String], Int) {
        var importedNotes: [String] = []
        var importedImages = 0

        guard let enumerator = FileManager.default.enumerator(
            at: sourceDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }

        let sourceBasePath = sourceDir.standardizedFileURL.path
        let prefix = sourceBasePath.hasSuffix("/") ? sourceBasePath : sourceBasePath + "/"

        for case let itemURL as URL in enumerator {
            let standardized = itemURL.standardizedFileURL
            let values = try? standardized.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true { continue }

            let ext = standardized.pathExtension.lowercased()
            guard Self.supportedMarkdownExtensions.contains(ext) else { continue }

            guard standardized.path.hasPrefix(prefix) else { continue }
            let relativeInsideSource = String(standardized.path.dropFirst(prefix.count))
            let parentRel = (relativeInsideSource as NSString).deletingLastPathComponent
            let destFolder = joinRelative(destinationBase, parentRel)

            let (notePath, imgCount) = try importSingleMarkdownFile(
                at: standardized,
                destinationRelativeFolder: destFolder,
                allowedRoot: sourceDir
            )
            importedNotes.append(notePath)
            importedImages += imgCount
        }

        return (importedNotes, importedImages)
    }

    private func importSingleMarkdownFile(
        at sourceURL: URL,
        destinationRelativeFolder: String,
        allowedRoot: URL
    ) throws -> (String, Int) {
        let rawContent = try String(contentsOf: sourceURL, encoding: .utf8)
        let sourceDir = sourceURL.deletingLastPathComponent()

        // Rewrite relative image links and copy referenced images into `attachments/`.
        let (rewrittenContent, copiedImagesCount) = rewriteAndCopyImages(
            in: rawContent,
            relativeTo: sourceDir,
            allowedRoot: allowedRoot
        )

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let uniqueRelPath = uniqueNotePath(folder: destinationRelativeFolder, baseName: baseName)
        try fileSystem.writeString(rewrittenContent, relativePath: uniqueRelPath)

        return (uniqueRelPath, copiedImagesCount)
    }

    private func rewriteAndCopyImages(
        in markdown: String,
        relativeTo sourceDir: URL,
        allowedRoot: URL
    ) -> (String, Int) {
        let nsText = markdown as NSString
        let matches = Self.markdownImageRegex.matches(in: markdown, range: NSRange(location: 0, length: nsText.length))
        if matches.isEmpty { return (markdown, 0) }

        let resolvedRoot = allowedRoot.resolvingSymlinksInPath().standardizedFileURL
        let allowedRootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"

        var mutable = markdown
        var copiedCount = 0

        // Iterate in reverse so NSRange replacements stay valid.
        for match in matches.reversed() {
            let alt = nsText.substring(with: match.range(at: 1))
            let rawPath = nsText.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)

            // Skip remote URLs and absolute/home paths
            let lowerRaw = rawPath.lowercased()
            if lowerRaw.hasPrefix("http://") || lowerRaw.hasPrefix("https://") || lowerRaw.hasPrefix("data:") || lowerRaw.hasPrefix("file://") {
                continue
            }

            let decodedPath = rawPath.removingPercentEncoding ?? rawPath
            if decodedPath.isEmpty || decodedPath.hasPrefix("/") || decodedPath.hasPrefix("~") {
                continue
            }

            let candidateURL = sourceDir.appendingPathComponent(decodedPath).resolvingSymlinksInPath().standardizedFileURL
            // Prevent path traversal or symlinks escaping the imported directory root.
            guard candidateURL.path.hasPrefix(allowedRootPrefix),
                  FileManager.default.fileExists(atPath: candidateURL.path),
                  Self.supportedImageExtensions.contains(candidateURL.pathExtension.lowercased()) else {
                continue
            }

            if let newVaultRelPath = try? attachmentManager.importImageFile(from: candidateURL, allowedDirectory: resolvedRoot) {
                let replacement = "![\(alt)](\(newVaultRelPath))"
                if let swiftRange = Range(match.range, in: mutable) {
                    mutable.replaceSubrange(swiftRange, with: replacement)
                    copiedCount += 1
                }
            }
        }

        return (mutable, copiedCount)
    }

    private func uniqueNotePath(folder: String, baseName: String) -> String {
        var candidate = joinRelative(folder, "\(baseName).md")
        var counter = 1
        while fileSystem.fileExists(relativePath: candidate) {
            candidate = joinRelative(folder, "\(baseName) \(counter).md")
            counter += 1
        }
        return candidate
    }

    private func joinRelative(_ a: String, _ b: String) -> String {
        let cleanA = a.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let cleanB = b.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if cleanA.isEmpty { return cleanB }
        if cleanB.isEmpty { return cleanA }
        return "\(cleanA)/\(cleanB)"
    }
}
