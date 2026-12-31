import AppKit
import BiseoCore
import Foundation
import Testing

@Suite("BiseoCore Tests")
struct BiseoCoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Parses frontmatter tags, inline tags, wiki-links, and tasks")
    func parsesMarkdownDocument() {
        let raw = """
        ---
        title: "Sprint Plan"
        tags: [work, planning]
        ---

        # Sprint Plan

        See [[Architecture Overview]] and [[Meetings/Standup|Daily Standup]].

        - [ ] Draft storage protocol #backend @2026-12-31
        - [x] Setup repository #infra
        """

        let parsed = MarkdownParser.parse(rawContent: raw, relativePath: "Sprint Plan.md", fallbackTitle: "Sprint Plan")
        #expect(parsed.title == "Sprint Plan")
        #expect(parsed.frontmatterTags == ["planning", "work"])
        #expect(parsed.inlineTags == ["backend", "infra"])
        #expect(parsed.outgoingLinks.count == 2)
        #expect(parsed.outgoingLinks[0].target == "Architecture Overview")
        #expect(parsed.outgoingLinks[1].target == "Meetings/Standup")
        #expect(parsed.outgoingLinks[1].alias == "Daily Standup")
        #expect(parsed.tasks.count == 2)
        #expect(parsed.tasks[0].isCompleted == false)
        #expect(parsed.tasks[0].dueDate == "2026-12-31")
        #expect(parsed.tasks[0].allTags.contains("work"))
        #expect(parsed.tasks[0].allTags.contains("backend"))
        #expect(parsed.tasks[1].isCompleted == true)
    }

    @Test("Toggles a task in-place without modifying surrounding Markdown")
    func togglesTaskInPlace() {
        let raw = "# Notes\n\n- [ ] First task\n- [x] Second task\n"
        let toggled = MarkdownParser.togglingTask(in: raw, atLine: 2)
        #expect(toggled == "# Notes\n\n- [x] First task\n- [x] Second task\n")
        let toggledBack = MarkdownParser.togglingTask(in: toggled, atLine: 2)
        #expect(toggledBack == raw)
    }

    @Test("Easy mode round-trips Markdown to NSAttributedString and back")
    @MainActor
    func easyModeRoundTrip() {
        let original = """
        # Heading One
        ## Heading Two
        Regular text with **bold**, *italic*, `code`, and [[Linked Note]].
        - Bullet item
        - [ ] Open task
        - [x] Done task
        """

        let attributed = MarkdownRichTextConverter.attributedString(from: original, vaultRootURL: nil)
        let roundTripped = MarkdownRichTextConverter.markdown(from: attributed)
        #expect(roundTripped.contains("# Heading One"))
        #expect(roundTripped.contains("## Heading Two"))
        #expect(roundTripped.contains("**bold**"))
        #expect(roundTripped.contains("*italic*"))
        #expect(roundTripped.contains("`code`"))
        #expect(roundTripped.contains("[[Linked Note]]"))
        #expect(roundTripped.contains("- Bullet item"))
        #expect(roundTripped.contains("- [ ] Open task"))
        #expect(roundTripped.contains("- [x] Done task"))

        let withVideo = "# Clips\n\n[🎬 Saturn rotating](attachments/ai-video-123.mp4)\n"
        let videoAttr = MarkdownRichTextConverter.attributedString(from: withVideo, vaultRootURL: nil)
        var foundVideoPath: String?
        videoAttr.enumerateAttribute(.biseoVideoRelativePath, in: NSRange(location: 0, length: videoAttr.length), options: []) { val, _, _ in
            if let path = val as? String {
                foundVideoPath = path
            }
        }
        #expect(foundVideoPath == "attachments/ai-video-123.mp4")
        let videoRoundTripped = MarkdownRichTextConverter.markdown(from: videoAttr)
        #expect(videoRoundTripped.contains("[🎬 Saturn rotating](attachments/ai-video-123.mp4)"))
    }

    @Test("Auto-creates linked notes on wiki-link navigation and tracks backlinks")
    @MainActor
    func wikiLinkAutoCreatesNotes() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let home = try #require(store.createNote(title: "Home", initialBody: "# Home\n\nLink to [[Auto Created Note]]."))
        #expect(store.resolveNote(matching: "Auto Created Note") == nil)

        let created = try #require(store.openOrCreateLinkedNote(target: "Auto Created Note"))
        #expect(created.title == "Auto Created Note")
        #expect(store.fileSystem.fileExists(relativePath: created.relativePath))

        let backlinks = store.backlinks(for: created)
        #expect(backlinks.map(\.relativePath) == [home.relativePath])
    }

    @Test("Discovers tasks across notes, supports direct task input, and toggles on disk")
    @MainActor
    func taskDiscoveryAndCreation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        _ = store.createNote(title: "Project", tags: ["project"], initialBody: "# Project\n\n- [ ] Ship v1 #release\n")
        store.createTask(text: "Buy coffee", tags: ["personal"])

        #expect(store.allTasks.count == 2)
        let shipTask = try #require(store.allTasks.first { $0.text.contains("Ship v1") })
        #expect(shipTask.allTags.contains("project"))
        #expect(shipTask.allTags.contains("release"))
        #expect(shipTask.isCompleted == false)

        store.toggleTask(shipTask)
        let updatedShipTask = try #require(store.allTasks.first { $0.text.contains("Ship v1") })
        #expect(updatedShipTask.isCompleted == true)
    }

    @Test("Imports Markdown folder preserving hierarchy, tags, and local images")
    @MainActor
    func importsMarkdownFolderWithStructureAndImages() throws {
        let vaultDir = try makeTempDir()
        let importSource = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: vaultDir)
            try? FileManager.default.removeItem(at: importSource)
        }

        let subDir = importSource.appendingPathComponent("Work/Specs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        // Write a tiny valid 1x1 PNG
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        let tiff = try #require(image.tiffRepresentation)
        let bmp = try #require(NSBitmapImageRep(data: tiff))
        let pngData = try #require(bmp.representation(using: .png, properties: [:]))
        let imgURL = subDir.appendingPathComponent("diagram.png")
        try pngData.write(to: imgURL)

        let mdContent = """
        ---
        tags: [spec, imported]
        ---

        # Design Spec

        ![Architecture](diagram.png)
        - [ ] Review spec #review
        """
        try mdContent.write(to: subDir.appendingPathComponent("Design.md"), atomically: true, encoding: .utf8)

        let store = VaultStore(vaultURL: vaultDir, seedSampleContentIfEmpty: false)
        let summary = try #require(store.importMarkdown(from: [importSource]))

        #expect(summary.importedNotesCount == 1)
        #expect(summary.importedAttachmentsCount == 1)

        let importedNote = try #require(store.notes.first)
        #expect(importedNote.folderPath.hasSuffix("Work/Specs"))
        #expect(importedNote.allTags.contains("spec"))
        #expect(importedNote.allTags.contains("imported"))
        #expect(importedNote.allTags.contains("review"))
        #expect(importedNote.body.contains("![Architecture](attachments/"))
    }

    @Test("Stores arbitrary files in files/ vault and persists tags")
    @MainActor
    func storedFilesAndTagging() throws {
        let vaultDir = try makeTempDir()
        let externalFile = vaultDir.deletingLastPathComponent().appendingPathComponent("sample-receipt-\(UUID().uuidString).txt")
        defer {
            try? FileManager.default.removeItem(at: vaultDir)
            try? FileManager.default.removeItem(at: externalFile)
        }

        try "Receipt #123".write(to: externalFile, atomically: true, encoding: .utf8)

        let store = VaultStore(vaultURL: vaultDir, seedSampleContentIfEmpty: false)
        store.importStoredFiles(from: [externalFile], intoSubfolder: "Receipts", tags: ["finance", "2026"])

        #expect(store.storedFiles.count == 1)
        let stored = try #require(store.storedFiles.first)
        #expect(stored.folderPath == "Receipts")
        #expect(stored.tags == ["2026", "finance"])

        store.addTag("tax", toStoredFile: stored.relativePath)
        let reloaded = VaultStore(vaultURL: vaultDir, seedSampleContentIfEmpty: false)
        let persisted = try #require(reloaded.storedFiles.first)
        #expect(persisted.tags == ["2026", "finance", "tax"])
    }

    @Test("Renames notes including frontmatter titles, case-only changes, and special characters")
    @MainActor
    func renamesNotesReliably() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = VaultStore(vaultURL: vaultDir, seedSampleContentIfEmpty: false)

        // 1. Standard rename also syncs leading H1 heading in the document body
        let created = try #require(store.createNote(title: "Untitled Note", initialBody: "# Untitled Note\n\nBody"))
        let renamedPath = try #require(store.renameNote(at: created.relativePath, toNewTitle: "Project Alpha"))
        #expect(renamedPath == "Project Alpha.md")
        #expect(store.note(at: renamedPath)?.title == "Project Alpha")
        #expect(store.note(at: renamedPath)?.body.hasPrefix("# Project Alpha\n") == true)

        // 2. Editing the leading H1 heading in the document updates the note title in the list
        store.saveNoteBody("# Kickoff Notes\n\nAgenda items\n", for: renamedPath)
        #expect(store.note(at: renamedPath)?.title == "Kickoff Notes")

        // 3. Case-only rename on macOS case-insensitive filesystem
        let lowerPath = try #require(store.renameNote(at: renamedPath, toNewTitle: "project alpha"))
        #expect(lowerPath == "project alpha.md")
        #expect(store.note(at: lowerPath)?.title == "project alpha")
        #expect(store.note(at: lowerPath)?.body.hasPrefix("# project alpha\n") == true)

        // 4. Note with YAML frontmatter title updates title instead of keeping stale frontmatter title
        let rawWithFrontmatter = """
        ---
        title: "Old Frontmatter Title"
        tags: [work]
        ---

        # Body
        """
        try store.fileSystem.writeString(rawWithFrontmatter, relativePath: "Old Frontmatter Title.md")
        store.refreshAll()
        #expect(store.note(at: "Old Frontmatter Title.md")?.title == "Old Frontmatter Title")

        let updatedPath = try #require(store.renameNote(at: "Old Frontmatter Title.md", toNewTitle: "Fresh Title"))
        #expect(updatedPath == "Fresh Title.md")
        let updatedNote = try #require(store.note(at: updatedPath))
        #expect(updatedNote.title == "Fresh Title")
        #expect(updatedNote.frontmatterTags == ["work"])
        #expect(updatedNote.body.hasPrefix("# Fresh Title"))

        // 5. Title with characters sanitized in filename preserves display title across body/tag edits
        let specialPath = try #require(store.renameNote(at: updatedPath, toNewTitle: "Q1: Roadmap"))
        #expect(specialPath == "Q1- Roadmap.md")
        #expect(store.note(at: specialPath)?.title == "Q1: Roadmap")

        store.saveNoteBody("Updated body without heading\n", for: specialPath)
        #expect(store.note(at: specialPath)?.title == "Q1: Roadmap")
        store.addTag("planning", toNote: specialPath)
        #expect(store.note(at: specialPath)?.title == "Q1: Roadmap")

        // 6. Changing leading H1 heading overrides stale frontmatter title
        store.saveNoteBody("# Q2: Launch Plan\n\nDetails\n", for: specialPath)
        #expect(store.note(at: specialPath)?.title == "Q2: Launch Plan")
    }

    @Test("Easy mode round-trips external Markdown links and normalizes URLs")
    @MainActor
    func roundTripsExternalLinks() {
        let md = "Visit [Knightlight Digital](https://knightlight.digital) or email [Support](mailto:david@knightlight.digital)."
        let attributed = MarkdownRichTextConverter.attributedString(from: md, vaultRootURL: nil)
        let roundTripped = MarkdownRichTextConverter.markdown(from: attributed)

        #expect(attributed.string == "Visit Knightlight Digital or email Support.")
        #expect(roundTripped == md)

        #expect(MarkdownRichTextConverter.normalizedExternalURLString("knightlight.digital") == "https://knightlight.digital")
        #expect(MarkdownRichTextConverter.normalizedExternalURLString("https://knightlight.digital") == "https://knightlight.digital")
        #expect(MarkdownRichTextConverter.normalizedExternalURLString("david@knightlight.digital") == "mailto:david@knightlight.digital")

        let manager = BiseoPluginManager.makeDefault(includeAI: false)
        #expect(manager.slashCommands.command(forTrigger: "url") != nil)
        #expect(manager.slashCommands.command(forTrigger: "weblink") != nil)
    }

    @Test("Seeds default starter notes including Obligatory Disclaimer on fresh vaults")
    @MainActor
    func seedsStarterNotesWithDisclaimer() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: true)
        let welcome = try #require(store.note(at: "Welcome to Biseo.md"))
        let gettingStarted = try #require(store.note(at: "Getting Started.md"))
        let disclaimer = try #require(store.note(at: "Obligatory Disclaimer.md"))

        #expect(welcome.outgoingLinks.contains { $0.target == "Obligatory Disclaimer" })
        #expect(welcome.outgoingLinks.contains { $0.target == "Getting Started" })
        #expect(gettingStarted.outgoingLinks.contains { $0.target == "Obligatory Disclaimer" })
        #expect(disclaimer.title == "Obligatory Disclaimer")
        #expect(disclaimer.body.contains("alpha software"))
        #expect(disclaimer.body.contains("https://github.com/knightlightdigital/Biseo/issues"))
    }

    @Test("safeExternalURL allows http, https, and mailto while blocking unsafe schemes")
    @MainActor
    func safeExternalURLFiltersSchemes() {
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "https://example.com/docs")?.absoluteString == "https://example.com/docs")
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "http://example.com")?.absoluteString == "http://example.com")
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "example.com/path")?.absoluteString == "https://example.com/path")
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "mailto:support@example.com")?.absoluteString == "mailto:support@example.com")
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "support@example.com")?.absoluteString == "mailto:support@example.com")

        #expect(MarkdownRichTextConverter.safeExternalURL(from: "file:///etc/passwd") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "javascript:alert(1)") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "data:text/html,<script>alert(1)</script>") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "ssh://example.com") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "tel:+15551234567") == nil)
        #expect(MarkdownRichTextConverter.safeExternalURL(from: "   ") == nil)
    }
}
