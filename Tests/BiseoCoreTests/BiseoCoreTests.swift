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

        // Attachments (images & videos in attachments/) are also surfaced in storedFiles
        let savedVideoPath = try store.attachmentManager.saveImageData(Data([0x00, 0x00, 0x00, 0x18]), fileExtension: "mp4", preferredName: "clip")
        store.refreshStoredFiles()
        let attachmentFile = try #require(store.storedFiles.first { $0.relativePath == savedVideoPath })
        #expect(attachmentFile.folderPath == VaultPaths.attachmentsDirectory)
        #expect(attachmentFile.category == .media)
        #expect(store.fileFolders.contains(VaultPaths.attachmentsDirectory))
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

    @Test("Moves notes between folders and root while preventing collisions and reserved targets")
    @MainActor
    func movesNotesBetweenFolders() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        store.createNoteFolder(named: "Projects")
        store.createNoteFolder(named: "Archive")

        let note = try #require(store.createNote(title: "Roadmap", tags: ["work"], initialBody: "# Roadmap\n\n- [ ] Ship drag and drop\n"))
        #expect(note.relativePath == "Roadmap.md")
        #expect(note.folderPath == "")

        // 1. Move root note into Projects folder
        let movedToProjects = try #require(store.moveNote(at: note.relativePath, toFolder: "Projects"))
        #expect(movedToProjects == "Projects/Roadmap.md")
        #expect(store.note(at: "Roadmap.md") == nil)
        let projectNote = try #require(store.note(at: "Projects/Roadmap.md"))
        #expect(projectNote.folderPath == "Projects")
        #expect(projectNote.frontmatterTags == ["work"])
        #expect(projectNote.tasks.count == 1)

        // 2. Moving into the same folder is a no-op
        let samePath = try #require(store.moveNote(at: movedToProjects, toFolder: "Projects"))
        #expect(samePath == "Projects/Roadmap.md")
        #expect(store.lastErrorMessage == nil)

        // 3. Move from Projects to Archive
        let movedToArchive = try #require(store.moveNote(at: movedToProjects, toFolder: "Archive"))
        #expect(movedToArchive == "Archive/Roadmap.md")
        #expect(store.note(at: "Projects/Roadmap.md") == nil)
        #expect(store.note(at: "Archive/Roadmap.md")?.folderPath == "Archive")

        // 4. Move back to vault root ("")
        let movedToRoot = try #require(store.moveNote(at: movedToArchive, toFolder: ""))
        #expect(movedToRoot == "Roadmap.md")
        #expect(store.note(at: "Archive/Roadmap.md") == nil)
        #expect(store.note(at: "Roadmap.md")?.folderPath == "")

        // 5. Reject filename collision in destination folder
        let existingInProjects = try #require(store.createNote(title: "Roadmap", inFolder: "Projects", initialBody: "# Existing\n"))
        #expect(existingInProjects.relativePath == "Projects/Roadmap.md")
        let collisionResult = store.moveNote(at: "Roadmap.md", toFolder: "Projects")
        #expect(collisionResult == nil)
        #expect(store.lastErrorMessage != nil)
        #expect(store.note(at: "Roadmap.md") != nil)
        #expect(store.note(at: "Projects/Roadmap.md")?.body.contains("Existing") == true)

        // 6. Reject reserved top-level folders and path traversal
        store.lastErrorMessage = nil
        #expect(store.moveNote(at: "Roadmap.md", toFolder: "attachments") == nil)
        #expect(store.lastErrorMessage != nil)

        store.lastErrorMessage = nil
        #expect(store.moveNote(at: "Roadmap.md", toFolder: "../outside") == nil)
        #expect(store.lastErrorMessage != nil)
    }

    @Test("Non-destructively deletes note folders by moving notes to parent folder and avoiding collisions")
    @MainActor
    func deletesNoteFoldersNonDestructively() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        store.createNoteFolder(named: "Projects")
        store.createNoteFolder(named: "2026", parentFolder: "Projects")

        let rootNote = try #require(store.createNote(title: "Plan", initialBody: "# Root Plan\n"))
        let projectNote = try #require(store.createNote(title: "Plan", inFolder: "Projects", initialBody: "# Project Plan\n"))
        let nestedNote = try #require(store.createNote(title: "Q1", inFolder: "Projects/2026", initialBody: "# Q1 Goals\n"))

        // 1. Delete nested folder Projects/2026 -> note moves up to Projects/
        let nestedMoved = store.deleteNoteFolder("Projects/2026")
        #expect(nestedMoved[nestedNote.relativePath] == "Projects/Q1.md")
        #expect(!store.noteFolders.contains("Projects/2026"))
        #expect(store.note(at: "Projects/Q1.md")?.body.contains("# Q1 Goals") == true)

        // 2. Delete top-level folder Projects -> notes move to vault root without overwriting existing Plan.md
        let topMoved = store.deleteNoteFolder("Projects")
        #expect(!store.noteFolders.contains("Projects"))
        #expect(store.note(at: rootNote.relativePath)?.body.contains("# Root Plan") == true)

        let movedProjectPlanPath = try #require(topMoved[projectNote.relativePath])
        #expect(movedProjectPlanPath != rootNote.relativePath)
        #expect(store.note(at: movedProjectPlanPath)?.body.contains("# Project Plan") == true)
        #expect(store.note(at: "Q1.md")?.body.contains("# Q1 Goals") == true)
        #expect(store.notes.count == 3)

        // 3. Reject deleting reserved directories
        store.lastErrorMessage = nil
        let reservedResult = store.deleteNoteFolder("attachments")
        #expect(reservedResult.isEmpty)
        #expect(store.lastErrorMessage != nil)
    }

    @Test("Non-destructively deletes tags from frontmatter, inline note bodies, and stored files without deleting items")
    @MainActor
    func deletesTagsNonDestructively() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let noteBody = """
        # Sprint

        - [ ] Ship feature #work #release
        Discuss #Work with team and keep #workflow intact.
        Code sample: `#work`
        ```
        #work
        ```
        """
        let note = try #require(store.createNote(title: "Sprint", tags: ["work", "planning"], initialBody: noteBody))

        let sampleFile = dir.deletingLastPathComponent().appendingPathComponent("external-spec-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: sampleFile) }
        try "spec".write(to: sampleFile, atomically: true, encoding: .utf8)
        store.importStoredFiles(from: [sampleFile], tags: ["work", "docs"])
        let stored = try #require(store.storedFiles.first)

        #expect(store.allTagsWithCounts.contains { $0.tag == "work" })

        store.deleteTag("work")

        // Tag is gone from the vault aggregate list
        #expect(!store.allTagsWithCounts.contains { $0.tag == "work" })

        // Note still exists with other tags, unrelated text, and code blocks preserved
        let updatedNote = try #require(store.note(at: note.relativePath))
        #expect(updatedNote.frontmatterTags == ["planning"])
        #expect(!updatedNote.allTags.contains("work"))
        #expect(updatedNote.allTags.contains("release"))
        #expect(updatedNote.allTags.contains("workflow"))
        #expect(updatedNote.body.contains("- [ ] Ship feature #release"))
        #expect(updatedNote.body.contains("Discuss with team and keep #workflow intact."))
        #expect(updatedNote.body.contains("Code sample: `#work`"))
        #expect(updatedNote.body.contains("```\n#work\n```"))

        // Stored file still exists with other tags preserved
        let updatedFile = try #require(store.storedFiles.first { $0.relativePath == stored.relativePath })
        #expect(updatedFile.tags == ["docs"])
    }

    @Test("Persists drag-and-drop note ordering independently for All Notes and folders")
    @MainActor
    func persistsCustomNoteOrderingAcrossScopes() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let alpha = try #require(store.createNote(title: "Alpha", inFolder: ""))
        let beta = try #require(store.createNote(title: "Beta", inFolder: "Projects"))
        let gamma = try #require(store.createNote(title: "Gamma", inFolder: "Projects"))
        let delta = try #require(store.createNote(title: "Delta", inFolder: "Projects"))

        // 1. Reorder in All Notes scope ("")
        let allInitial = [alpha.relativePath, beta.relativePath, gamma.relativePath, delta.relativePath]
        store.reorderNote(
            sourcePath: delta.relativePath,
            targetPath: alpha.relativePath,
            inScope: "",
            currentOrder: allInitial
        )
        let allSorted = store.sortedNotes(store.notes, inScope: "").map(\.relativePath)
        #expect(allSorted == [delta.relativePath, alpha.relativePath, beta.relativePath, gamma.relativePath])
        #expect(store.hasCustomNoteOrder(inScope: ""))
        #expect(!store.hasCustomNoteOrder(inScope: "Projects"))

        // 2. Reorder independently inside "Projects" folder
        let projectsInitial = [beta.relativePath, gamma.relativePath, delta.relativePath]
        store.reorderNote(
            sourcePath: beta.relativePath,
            targetPath: delta.relativePath,
            inScope: "Projects",
            currentOrder: projectsInitial
        )
        let projectsNotes = store.notes.filter { $0.folderPath == "Projects" }
        let projectsSorted = store.sortedNotes(projectsNotes, inScope: "Projects").map(\.relativePath)
        #expect(projectsSorted == [gamma.relativePath, delta.relativePath, beta.relativePath])

        // 3. Survives reload from disk (.biseo/metadata.json)
        let reloaded = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        #expect(reloaded.sortedNotes(reloaded.notes, inScope: "").map(\.relativePath) == allSorted)
        let reloadedProjects = reloaded.notes.filter { $0.folderPath == "Projects" }
        #expect(reloaded.sortedNotes(reloadedProjects, inScope: "Projects").map(\.relativePath) == projectsSorted)

        // 4. Renaming a note preserves its slot in both scopes
        let renamedPath = try #require(reloaded.renameNote(at: gamma.relativePath, toNewTitle: "Gamma Prime"))
        let afterRenameProjects = reloaded.sortedNotes(
            reloaded.notes.filter { $0.folderPath == "Projects" },
            inScope: "Projects"
        ).map(\.relativePath)
        #expect(afterRenameProjects == [renamedPath, delta.relativePath, beta.relativePath])

        // 5. Resetting order clears custom order for that scope only
        reloaded.resetNoteOrder(inScope: "Projects")
        #expect(!reloaded.hasCustomNoteOrder(inScope: "Projects"))
        #expect(reloaded.hasCustomNoteOrder(inScope: ""))
    }

    @Test("Pins notes to the top of All Notes and keeps pin state across reloads, renames, moves, and deletes")
    @MainActor
    func pinsNotesAndPreservesPinState() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        let first = try #require(store.createNote(title: "First", inFolder: ""))
        let second = try #require(store.createNote(title: "Second", inFolder: ""))
        let third = try #require(store.createNote(title: "Third", inFolder: ""))

        store.toggleNotePinned(at: first.relativePath)
        #expect(store.isNotePinned(first.relativePath))
        #expect(store.sortedNotes(store.notes, inScope: "").first?.relativePath == first.relativePath)

        // Persists across reload
        let reloaded = VaultStore(vaultURL: dir, seedSampleContentIfEmpty: false)
        #expect(reloaded.isNotePinned(first.relativePath))
        #expect(reloaded.sortedNotes(reloaded.notes, inScope: "").first?.relativePath == first.relativePath)

        // Preserves pin across rename & move
        let renamed = try #require(reloaded.renameNote(at: first.relativePath, toNewTitle: "Important"))
        #expect(reloaded.isNotePinned(renamed))
        #expect(!reloaded.isNotePinned(first.relativePath))

        reloaded.createNoteFolder(named: "Archive")
        let moved = try #require(reloaded.moveNote(at: renamed, toFolder: "Archive"))
        #expect(reloaded.isNotePinned(moved))
        #expect(reloaded.sortedNotes(reloaded.notes, inScope: "").first?.relativePath == moved)

        // Unpin removes pin
        reloaded.toggleNotePinned(at: moved)
        #expect(!reloaded.isNotePinned(moved))

        // Delete cleans up pin state
        reloaded.setNotePinned(true, at: second.relativePath)
        #expect(reloaded.isNotePinned(second.relativePath))
        reloaded.deleteNote(at: second.relativePath)
        #expect(!reloaded.isNotePinned(second.relativePath))
        #expect(reloaded.note(at: third.relativePath) != nil)
    }

    @Test("MarkdownImporter and AttachmentManager block path traversal and symlink escapes")
    @MainActor
    func blocksPathTraversalOnMarkdownImageImport() throws {
        let vaultDir = try makeTempDir()
        let workspaceDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: vaultDir)
            try? FileManager.default.removeItem(at: workspaceDir)
        }

        let importDir = workspaceDir.appendingPathComponent("ImportBundle", isDirectory: true)
        try FileManager.default.createDirectory(at: importDir, withIntermediateDirectories: true)

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        // Image outside the imported directory
        let outsideImage = workspaceDir.appendingPathComponent("secret.png")
        try pngBytes.write(to: outsideImage)

        // Symlink inside the imported directory pointing outside
        let escapingSymlink = importDir.appendingPathComponent("escape.png")
        try FileManager.default.createSymbolicLink(at: escapingSymlink, withDestinationURL: outsideImage)

        // Legitimate image inside the imported directory
        let validImage = importDir.appendingPathComponent("valid.png")
        try pngBytes.write(to: validImage)

        let md = """
        # Import Test
        ![traversal](../secret.png)
        ![absolute](\(outsideImage.path))
        ![symlink](escape.png)
        ![valid](valid.png)
        """
        try md.write(to: importDir.appendingPathComponent("Note.md"), atomically: true, encoding: .utf8)

        let store = VaultStore(vaultURL: vaultDir, seedSampleContentIfEmpty: false)
        let summary = try #require(store.importMarkdown(from: [importDir]))

        // Only the legitimate in-directory image should be imported
        #expect(summary.importedNotesCount == 1)
        #expect(summary.importedAttachmentsCount == 1)

        let importedNote = try #require(store.note(at: "ImportBundle/Note.md"))
        #expect(importedNote.body.contains("![traversal](../secret.png)"))
        #expect(importedNote.body.contains("![symlink](escape.png)"))
        #expect(importedNote.body.contains("![valid](attachments/"))

        // AttachmentManager directly enforces allowedDirectory containment
        #expect(throws: AttachmentError.self) {
            _ = try store.attachmentManager.importImageFile(from: outsideImage, allowedDirectory: importDir)
        }
        #expect(throws: AttachmentError.self) {
            _ = try store.attachmentManager.importImageFile(from: escapingSymlink, allowedDirectory: importDir)
        }
    }
}
