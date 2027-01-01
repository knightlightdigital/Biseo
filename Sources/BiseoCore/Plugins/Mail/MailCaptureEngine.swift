import Foundation

/// A saved attachment reference linked from a captured email note.
public struct SavedEmailAttachmentLink: Equatable, Sendable {
    public let fileName: String
    public let relativePath: String
    public let isImage: Bool

    public init(fileName: String, relativePath: String, isImage: Bool) {
        self.fileName = fileName
        self.relativePath = relativePath
        self.isImage = isImage
    }
}

/// Formats captured Apple Mail messages into clean, portable Markdown notes and inline snippets.
public enum EmailNoteFormatter {
    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    /// Formats a full Markdown note body for a captured email.
    public static func formatNoteBody(
        for email: CapturedEmail,
        configuration: MailConfiguration,
        savedAttachments: [SavedEmailAttachmentLink] = []
    ) -> String {
        let cleanSubject = email.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanSubject.isEmpty ? "Untitled Email" : cleanSubject

        var lines: [String] = []
        lines.append("# \(title)")
        lines.append("")

        if !email.sender.isEmpty {
            lines.append("- **From:** \(email.sender)")
        }
        if !email.recipients.isEmpty {
            lines.append("- **To:** \(email.recipients.joined(separator: ", "))")
        }
        if !email.ccRecipients.isEmpty {
            lines.append("- **CC:** \(email.ccRecipients.joined(separator: ", "))")
        }
        if let date = email.displayDate {
            lines.append("- **Date:** \(displayDateFormatter.string(from: date))")
        }
        if let mailbox = email.mailboxName, !mailbox.isEmpty {
            let location = (email.accountName?.isEmpty == false)
                ? "\(email.accountName!) / \(mailbox)"
                : mailbox
            lines.append("- **Mailbox:** \(location)")
        }
        if configuration.includeMailDeepLink, let mailLink = email.mailDeepLinkURLString {
            lines.append("- **Original:** [Open in Apple Mail](\(mailLink))")
        }

        lines.append("")
        lines.append("---")
        lines.append("")

        let cleanedBody = cleanEmailBody(email.bodyText)
        if !cleanedBody.isEmpty {
            lines.append(cleanedBody)
        }

        if !savedAttachments.isEmpty {
            lines.append("")
            lines.append("## Attachments")
            lines.append("")
            for attachment in savedAttachments {
                let escapedName = attachment.fileName.replacingOccurrences(of: "]", with: "\\]")
                if attachment.isImage {
                    lines.append("![\(escapedName)](\(attachment.relativePath))")
                } else {
                    lines.append("- **\(escapedName)** (`\(attachment.relativePath)`)")
                }
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// Formats a compact Markdown reference block for inserting into an existing note (`/mail`).
    public static func formatInlineSnippet(
        for email: CapturedEmail,
        includeMailDeepLink: Bool = true,
        maxExcerptCharacters: Int = 500
    ) -> String {
        let cleanSubject = email.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanSubject.isEmpty ? "Untitled Email" : cleanSubject

        var lines: [String] = []
        if includeMailDeepLink, let mailLink = email.mailDeepLinkURLString {
            lines.append("### [\(title)](\(mailLink))")
        } else {
            lines.append("### \(title)")
        }

        var metaParts: [String] = []
        if !email.sender.isEmpty {
            metaParts.append("**From:** \(email.sender)")
        }
        if let date = email.displayDate {
            metaParts.append("**Date:** \(displayDateFormatter.string(from: date))")
        }
        if !metaParts.isEmpty {
            lines.append(metaParts.joined(separator: " · "))
        }

        let cleanedBody = cleanEmailBody(email.bodyText)
        if !cleanedBody.isEmpty {
            let excerpt: String
            if cleanedBody.count > maxExcerptCharacters {
                excerpt = String(cleanedBody.prefix(maxExcerptCharacters)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            } else {
                excerpt = cleanedBody
            }
            lines.append("")
            for bodyLine in excerpt.components(separatedBy: "\n") {
                lines.append(bodyLine.isEmpty ? ">" : "> \(bodyLine)")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// Normalizes line endings and trims excessive blank lines in plain-text email bodies.
    public static func cleanEmailBody(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else { return "" }

        var outputLines: [String] = []
        var consecutiveBlankCount = 0
        for line in normalized.components(separatedBy: "\n") {
            let trimmedRight = line.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
            if trimmedRight.trimmingCharacters(in: .whitespaces).isEmpty {
                consecutiveBlankCount += 1
                if consecutiveBlankCount <= 2 {
                    outputLines.append("")
                }
            } else {
                consecutiveBlankCount = 0
                outputLines.append(trimmedRight)
            }
        }
        return outputLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Captures manually selected Apple Mail messages into Biseo Markdown notes.
public final class MailCaptureEngine: Sendable {
    public let backend: any MailBackend

    public init(backend: any MailBackend = AppleMailBackend()) {
        self.backend = backend
    }

    @MainActor
    public func captureSelectedEmails(
        into vaultStore: VaultStore,
        configuration: MailConfiguration
    ) async throws -> MailCaptureReport {
        guard !vaultStore.isLocked else {
            throw MailPluginError.vaultLocked
        }

        let emails = try await backend.fetchSelectedEmails(includeAttachments: configuration.includeAttachments)
        defer {
            cleanupTemporaryAttachments(in: emails)
        }

        return try captureEmails(
            emails,
            into: vaultStore,
            configuration: configuration,
            deduplicate: configuration.deduplicateByMessageID
        )
    }

    /// Scans the configured watched Apple Mail folder and captures any new messages into Biseo notes.
    /// Always deduplicates by `Message-ID` so repeated polls never create duplicate notes.
    @MainActor
    public func syncWatchedMailbox(
        into vaultStore: VaultStore,
        configuration: MailConfiguration
    ) async throws -> MailCaptureReport {
        guard !vaultStore.isLocked else {
            throw MailPluginError.vaultLocked
        }

        let mailboxName = configuration.resolvedWatchedMailboxName
        guard !mailboxName.isEmpty else {
            throw MailPluginError.watchedMailboxNotConfigured
        }

        let emails = try await backend.fetchEmails(
            inMailbox: mailboxName,
            accountName: configuration.watchedAccountName,
            limit: configuration.clampedWatchedMaxMessages,
            includeAttachments: configuration.includeAttachments
        )
        defer {
            cleanupTemporaryAttachments(in: emails)
        }

        guard !emails.isEmpty else {
            return MailCaptureReport()
        }

        return try captureEmails(
            emails,
            into: vaultStore,
            configuration: configuration,
            deduplicate: true
        )
    }

    @MainActor
    private func captureEmails(
        _ emails: [CapturedEmail],
        into vaultStore: VaultStore,
        configuration: MailConfiguration,
        deduplicate: Bool
    ) throws -> MailCaptureReport {
        let fileSystem = vaultStore.fileSystem
        var index = loadIndex(from: fileSystem)

        let targetFolder = configuration.resolvedTargetFolder
        let defaultTags = configuration.normalizedDefaultTags

        var capturedPaths: [String] = []
        var existingPaths: [String] = []
        var skippedDuplicates = 0
        var savedAttachmentCount = 0

        for email in emails {
            if deduplicate,
               let normalizedID = email.normalizedMessageID,
               let existingPath = index.capturedMessagePaths[normalizedID],
               vaultStore.note(at: existingPath) != nil {
                existingPaths.append(existingPath)
                skippedDuplicates += 1
                continue
            }

            var savedLinks: [SavedEmailAttachmentLink] = []
            if configuration.includeAttachments {
                for attachment in email.attachments {
                    guard let tempURL = attachment.tempFileURL,
                          FileManager.default.fileExists(atPath: tempURL.path) else {
                        continue
                    }

                    if attachment.isImage, let embeddedPath = vaultStore.embedImageFile(from: tempURL) {
                        savedLinks.append(SavedEmailAttachmentLink(
                            fileName: attachment.fileName,
                            relativePath: embeddedPath,
                            isImage: true
                        ))
                        savedAttachmentCount += 1
                    } else if let storedPath = vaultStore.importStoredFile(
                        from: tempURL,
                        preferredFileName: attachment.fileName,
                        intoSubfolder: "Email",
                        tags: defaultTags
                    ) {
                        savedLinks.append(SavedEmailAttachmentLink(
                            fileName: attachment.fileName,
                            relativePath: storedPath,
                            isImage: false
                        ))
                        savedAttachmentCount += 1
                    }
                }
            }

            let noteBody = EmailNoteFormatter.formatNoteBody(
                for: email,
                configuration: configuration,
                savedAttachments: savedLinks
            )

            guard let created = vaultStore.createNote(
                title: email.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Email" : email.subject,
                inFolder: targetFolder,
                tags: defaultTags,
                initialBody: noteBody
            ) else {
                throw MailPluginError.noteCreationFailed
            }

            capturedPaths.append(created.relativePath)
            if let normalizedID = email.normalizedMessageID {
                index.capturedMessagePaths[normalizedID] = created.relativePath
            }
        }

        if !capturedPaths.isEmpty {
            saveIndex(index, to: fileSystem)
        }

        return MailCaptureReport(
            capturedNotePaths: capturedPaths,
            existingNotePaths: existingPaths,
            skippedDuplicates: skippedDuplicates,
            savedAttachments: savedAttachmentCount
        )
    }

    // MARK: - Persistence & Cleanup

    private func loadIndex(from fileSystem: VaultFileSystem) -> MailCaptureIndex {
        guard fileSystem.fileExists(relativePath: MailCaptureIndex.relativePath),
              let data = try? fileSystem.readData(relativePath: MailCaptureIndex.relativePath),
              let decoded = try? JSONDecoder().decode(MailCaptureIndex.self, from: data) else {
            return MailCaptureIndex()
        }
        return decoded
    }

    private func saveIndex(_ index: MailCaptureIndex, to fileSystem: VaultFileSystem) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(index) {
            try? fileSystem.writeData(data, relativePath: MailCaptureIndex.relativePath)
        }
    }

    private func cleanupTemporaryAttachments(in emails: [CapturedEmail]) {
        var directories = Set<URL>()
        for email in emails {
            for attachment in email.attachments {
                if let url = attachment.tempFileURL {
                    try? FileManager.default.removeItem(at: url)
                    let parent = url.deletingLastPathComponent()
                    if parent.lastPathComponent.hasPrefix("biseo-mail-attachments-") {
                        directories.insert(parent)
                    }
                }
            }
        }
        for dir in directories {
            try? FileManager.default.removeItem(at: dir)
        }
    }
}
