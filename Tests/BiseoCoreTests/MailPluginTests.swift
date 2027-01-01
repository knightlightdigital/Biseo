import Foundation
import Testing
@testable import BiseoCore

private final class MailTestKeyStorage: APIKeyStorage, @unchecked Sendable {
    func saveAPIKey(_ key: String, for account: String) throws {}
    func loadAPIKey(for account: String) throws -> String? { nil }
    func deleteAPIKey(for account: String) throws {}
}

private struct MockMailBackend: MailBackend {
    var connectionStatus: String = "Connected to Apple Mail (1 message selected)."
    var mailboxes: [MailMailbox] = []
    var emails: [CapturedEmail] = []
    var mailboxEmails: [CapturedEmail] = []
    var errorToThrow: Error?

    func checkConnection() async throws -> String {
        if let errorToThrow { throw errorToThrow }
        return connectionStatus
    }

    func fetchMailboxes() async throws -> [MailMailbox] {
        if let errorToThrow { throw errorToThrow }
        return mailboxes
    }

    func fetchSelectedEmails(includeAttachments: Bool) async throws -> [CapturedEmail] {
        if let errorToThrow { throw errorToThrow }
        if emails.isEmpty {
            throw MailPluginError.noSelectedMessages
        }
        return emails
    }

    func fetchEmails(
        inMailbox mailboxName: String,
        accountName: String?,
        limit: Int,
        includeAttachments: Bool
    ) async throws -> [CapturedEmail] {
        if let errorToThrow { throw errorToThrow }
        return Array(mailboxEmails.prefix(limit))
    }
}

@Suite("Apple Mail Plugin & Manual Capture")
struct MailPluginTests {
    private func makeTempVaultURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-mail-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("CapturedEmail generates percent-encoded message:// deep links")
    func messageDeepLinkEncoding() {
        let email = CapturedEmail(
            messageID: "abc-123@mail.example.com",
            subject: "Budget",
            sender: "alex@example.com",
            bodyText: "Hello"
        )
        #expect(email.normalizedMessageID == "<abc-123@mail.example.com>")
        #expect(email.mailDeepLinkURLString == "message://%3Cabc-123@mail.example.com%3E")

        let alreadyBracketed = CapturedEmail(
            messageID: "<xyz@example.com>",
            subject: "Budget",
            sender: "alex@example.com",
            bodyText: "Hello"
        )
        #expect(alreadyBracketed.mailDeepLinkURLString == "message://%3Cxyz@example.com%3E")
    }

    @Test("safeExternalURL allows message:// deep links while blocking unsafe schemes")
    @MainActor
    func safeExternalURLAllowsMessageScheme() {
        let link = "message://%3Cabc-123@mail.example.com%3E"
        #expect(MarkdownRichTextConverter.safeExternalURL(from: link)?.absoluteString == link)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "message://") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "javascript:alert(1)") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "file:///etc/passwd") == nil)
    }

    @Test("EmailNoteFormatter formats full note body and inline snippet")
    func formatsNoteAndSnippet() {
        let date = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
        let email = CapturedEmail(
            messageID: "<note-1@example.com>",
            subject: "Q1 Planning",
            sender: "Alex Rivera <alex@example.com>",
            recipients: ["david@knightlight.digital"],
            ccRecipients: ["team@example.com"],
            dateReceived: date,
            mailboxName: "INBOX",
            accountName: "Work",
            bodyText: "Hi David,\r\n\r\n\r\n\r\nLet's review the roadmap.\r\n"
        )

        let body = EmailNoteFormatter.formatNoteBody(
            for: email,
            configuration: MailConfiguration(),
            savedAttachments: [
                SavedEmailAttachmentLink(fileName: "chart.png", relativePath: "attachments/chart.png", isImage: true),
                SavedEmailAttachmentLink(fileName: "proposal.pdf", relativePath: "files/Email/proposal.pdf", isImage: false)
            ]
        )

        #expect(body.contains("# Q1 Planning"))
        #expect(body.contains("- **From:** Alex Rivera <alex@example.com>"))
        #expect(body.contains("- **To:** david@knightlight.digital"))
        #expect(body.contains("- **CC:** team@example.com"))
        #expect(body.contains("- **Mailbox:** Work / INBOX"))
        #expect(body.contains("[Open in Apple Mail](message://%3Cnote-1@example.com%3E)"))
        #expect(body.contains("Let's review the roadmap."))
        #expect(body.contains("![chart.png](attachments/chart.png)"))
        #expect(body.contains("- **proposal.pdf** (`files/Email/proposal.pdf`)"))

        let snippet = EmailNoteFormatter.formatInlineSnippet(for: email, includeMailDeepLink: true)
        #expect(snippet.contains("### [Q1 Planning](message://%3Cnote-1@example.com%3E)"))
        #expect(snippet.contains("> Hi David,"))
        #expect(snippet.contains("> Let's review the roadmap."))
    }

    @Test("AppleMailBackend parses delimited AppleScript output")
    func parsesAppleScriptOutput() {
        let output = [
            "<msg-1@example.com>",
            "Design Review",
            "sam@example.com",
            "david@knightlight.digital<<<BISEO_MAIL_LST_7F3A>>>ops@example.com",
            "cc@example.com",
            "2026-06-15T10:30:00",
            "2026-06-15T10:29:45",
            "INBOX",
            "iCloud",
            "Line 1\nLine 2",
            "spec.pdf<<<BISEO_MAIL_AMETA_7F3A>>>application/pdf<<<BISEO_MAIL_AMETA_7F3A>>>/tmp/spec.pdf"
        ].joined(separator: "<<<BISEO_MAIL_FLD_7F3A>>>")

        let parsed = AppleMailBackend.parseMessagesOutput(output)
        #expect(parsed.count == 1)
        let first = parsed[0]
        #expect(first.messageID == "<msg-1@example.com>")
        #expect(first.subject == "Design Review")
        #expect(first.sender == "sam@example.com")
        #expect(first.recipients == ["david@knightlight.digital", "ops@example.com"])
        #expect(first.ccRecipients == ["cc@example.com"])
        #expect(first.mailboxName == "INBOX")
        #expect(first.accountName == "iCloud")
        #expect(first.bodyText == "Line 1\nLine 2")
        #expect(first.attachments.count == 1)
        #expect(first.attachments[0].fileName == "spec.pdf")
        #expect(first.attachments[0].mimeType == "application/pdf")
        #expect(first.attachments[0].isImage == false)
    }

    @Test("MailCaptureEngine captures notes, saves attachments, and deduplicates by Message-ID")
    @MainActor
    func captureEngineCreatesNotesAndDeduplicates() async throws {
        let vaultURL = try makeTempVaultURL()
        defer { try? FileManager.default.removeItem(at: vaultURL) }

        let tempAttachmentDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-mail-attachments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempAttachmentDir, withIntermediateDirectories: true)
        let pdfURL = tempAttachmentDir.appendingPathComponent("1_1_invoice.pdf")
        try Data("PDF-BYTES".utf8).write(to: pdfURL)

        let email = CapturedEmail(
            messageID: "<invoice-42@example.com>",
            subject: "Invoice 42",
            sender: "billing@example.com",
            recipients: ["david@knightlight.digital"],
            bodyText: "Please see attached invoice.",
            attachments: [
                CapturedEmailAttachment(
                    fileName: "invoice.pdf",
                    mimeType: "application/pdf",
                    tempFileURL: pdfURL
                )
            ]
        )

        let store = VaultStore(vaultURL: vaultURL)
        let backend = MockMailBackend(emails: [email])
        let engine = MailCaptureEngine(backend: backend)
        let config = MailConfiguration(
            targetFolder: "Email",
            defaultTags: ["email", "finance"],
            includeAttachments: true,
            includeMailDeepLink: true,
            deduplicateByMessageID: true,
            openCapturedNote: true
        )

        let firstReport = try await engine.captureSelectedEmails(into: store, configuration: config)
        #expect(firstReport.capturedNotePaths == ["Email/Invoice 42.md"])
        #expect(firstReport.skippedDuplicates == 0)
        #expect(firstReport.savedAttachments == 1)

        // Temp file should be cleaned up after import
        #expect(!FileManager.default.fileExists(atPath: pdfURL.path))

        let note = try #require(store.note(at: "Email/Invoice 42.md"))
        #expect(note.allTags.contains("email"))
        #expect(note.allTags.contains("finance"))
        #expect(note.body.contains("Please see attached invoice."))
        #expect(note.body.contains("files/Email/invoice.pdf"))
        #expect(store.fileSystem.fileExists(relativePath: "files/Email/invoice.pdf"))

        // Second capture with same Message-ID should be skipped
        let secondReport = try await engine.captureSelectedEmails(into: store, configuration: config)
        #expect(secondReport.capturedNotePaths.isEmpty)
        #expect(secondReport.skippedDuplicates == 1)
        #expect(secondReport.primaryNotePath == "Email/Invoice 42.md")
    }

    @Test("MailBiseoPlugin registers /mail slash command and palette actions")
    func pluginRegistrationAndSlashCommand() async throws {
        let email = CapturedEmail(
            messageID: "<slash-1@example.com>",
            subject: "Launch Checklist",
            sender: "pm@example.com",
            bodyText: "All items are green."
        )
        let backend = MockMailBackend(emails: [email])
        let plugin = MailBiseoPlugin(
            backend: backend,
            configurationProvider: { MailConfiguration() }
        )

        let manager = BiseoPluginManager()
        manager.register(plugin)

        let slashCommands = manager.slashCommands(forPluginID: MailBiseoPlugin.pluginID)
        let paletteCommands = manager.paletteCommands(forPluginID: MailBiseoPlugin.pluginID)
        #expect(slashCommands.count == 1)
        #expect(slashCommands.first?.trigger == "mail")
        #expect(paletteCommands.count == 3)
        #expect(paletteCommands.contains { $0.id == "\(MailBiseoPlugin.pluginID).palette.syncWatchedMailbox" })

        let mailCmd = try #require(slashCommands.first)
        let ctx = SlashCommandContext(
            noteTitle: "Daily",
            noteBody: "",
            noteRelativePath: "Daily.md",
            arguments: "",
            aiConfiguration: AIAgentConfiguration(),
            aiClient: AIAgentClient(keyStorage: MailTestKeyStorage()),
            saveAttachment: { _, _, _ in "attachments/test.png" }
        )
        let result = try await mailCmd.handler(ctx)
        if case .insertMarkdown(let md) = result {
            #expect(md.contains("### [Launch Checklist](message://%3Cslash-1@example.com%3E)"))
            #expect(md.contains("> All items are green."))
        } else {
            Issue.record("Expected .insertMarkdown from /mail slash command")
        }
    }

    @Test("AppleMailBackend parses mailbox list output with account and On My Mac folders")
    func parsesMailboxesOutput() {
        let output = [
            "<<<BISEO_MAIL_FLD_7F3A>>>Biseo",
            "iCloud<<<BISEO_MAIL_FLD_7F3A>>>Biseo",
            "Work<<<BISEO_MAIL_FLD_7F3A>>>INBOX",
            "iCloud<<<BISEO_MAIL_FLD_7F3A>>>Biseo" // duplicate should be deduplicated
        ].joined(separator: "<<<BISEO_MAIL_MSG_7F3A>>>")

        let boxes = AppleMailBackend.parseMailboxesOutput(output)
        #expect(boxes.count == 3)
        #expect(boxes.contains(MailMailbox(name: "Biseo", accountName: nil)))
        #expect(boxes.contains(MailMailbox(name: "Biseo", accountName: "iCloud")))
        #expect(boxes.contains(MailMailbox(name: "INBOX", accountName: "Work")))
    }

    @Test("MailCaptureEngine syncWatchedMailbox captures new emails and deduplicates across polls")
    @MainActor
    func syncWatchedMailboxCapturesAndDeduplicates() async throws {
        let vaultURL = try makeTempVaultURL()
        defer { try? FileManager.default.removeItem(at: vaultURL) }

        let email1 = CapturedEmail(
            messageID: "<watch-1@example.com>",
            subject: "Weekly Digest",
            sender: "news@example.com",
            bodyText: "First watched email."
        )
        let email2 = CapturedEmail(
            messageID: "<watch-2@example.com>",
            subject: "Receipt",
            sender: "shop@example.com",
            bodyText: "Second watched email."
        )

        let store = VaultStore(vaultURL: vaultURL)

        // Unconfigured watched mailbox throws
        let unconfiguredEngine = MailCaptureEngine(backend: MockMailBackend(mailboxEmails: [email1]))
        await #expect(throws: MailPluginError.watchedMailboxNotConfigured) {
            _ = try await unconfiguredEngine.syncWatchedMailbox(into: store, configuration: MailConfiguration())
        }

        // First poll captures email1 (even if manual deduplicateByMessageID is false, watched sync always deduplicates)
        let config = MailConfiguration(
            targetFolder: "Email",
            defaultTags: ["email"],
            includeAttachments: false,
            deduplicateByMessageID: false,
            watchedMailboxName: "Biseo",
            watchedAccountName: "iCloud",
            watchedMailboxAutoSyncEnabled: true,
            watchedMailboxSyncIntervalMinutes: 5,
            watchedMailboxMaxMessages: 25
        )
        let engine1 = MailCaptureEngine(backend: MockMailBackend(mailboxEmails: [email1]))
        let firstReport = try await engine1.syncWatchedMailbox(into: store, configuration: config)
        #expect(firstReport.capturedNotePaths == ["Email/Weekly Digest.md"])
        #expect(firstReport.skippedDuplicates == 0)

        // Second poll with email1 + email2 skips email1 and captures only email2
        let engine2 = MailCaptureEngine(backend: MockMailBackend(mailboxEmails: [email1, email2]))
        let secondReport = try await engine2.syncWatchedMailbox(into: store, configuration: config)
        #expect(secondReport.capturedNotePaths == ["Email/Receipt.md"])
        #expect(secondReport.skippedDuplicates == 1)

        // Empty mailbox returns empty report without error
        let emptyEngine = MailCaptureEngine(backend: MockMailBackend(mailboxEmails: []))
        let emptyReport = try await emptyEngine.syncWatchedMailbox(into: store, configuration: config)
        #expect(emptyReport.capturedNotePaths.isEmpty)
        #expect(emptyReport.skippedDuplicates == 0)
    }

    @Test("MailConfiguration decodes legacy JSON without watched-folder keys")
    func decodesLegacyMailConfiguration() throws {
        let legacyJSON = """
        {
          "targetFolder": "Inbox/Mail",
          "defaultTags": ["email"],
          "includeAttachments": true,
          "includeMailDeepLink": true,
          "deduplicateByMessageID": true,
          "openCapturedNote": false
        }
        """
        let decoded = try JSONDecoder().decode(MailConfiguration.self, from: Data(legacyJSON.utf8))
        #expect(decoded.targetFolder == "Inbox/Mail")
        #expect(decoded.openCapturedNote == false)
        #expect(decoded.watchedMailboxName == "")
        #expect(decoded.watchedAccountName == nil)
        #expect(decoded.watchedMailboxAutoSyncEnabled == false)
        #expect(decoded.watchedMailboxSyncIntervalMinutes == 5)
        #expect(decoded.watchedMailboxMaxMessages == 25)
    }
}
