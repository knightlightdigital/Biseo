import Foundation
import Testing
@testable import BiseoCore

@Suite("Cloud Sync Tests")
struct CloudSyncTests {

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Path Validation & Exclusions

    @Test("Path validator rejects traversal and excludes device-local sync files")
    func pathValidationAndExclusions() throws {
        #expect(try CloudSyncPathValidator.normalizeAndValidate("Notes/Hello.md") == "Notes/Hello.md")
        #expect(try CloudSyncPathValidator.normalizeAndValidate("/Notes/Hello.md/") == "Notes/Hello.md")

        #expect(throws: CloudSyncError.self) {
            _ = try CloudSyncPathValidator.normalizeAndValidate("../escape.md")
        }
        #expect(throws: CloudSyncError.self) {
            _ = try CloudSyncPathValidator.normalizeAndValidate("a/../../b.md")
        }
        #expect(throws: CloudSyncError.self) {
            _ = try CloudSyncPathValidator.normalizeAndValidate("bad\\path.md")
        }

        // Exclusions
        #expect(CloudSyncPathValidator.isExcludedFromSync(".biseo/cloud-sync-state.json"))
        #expect(CloudSyncPathValidator.isExcludedFromSync(".biseo/reminders-sync.json"))
        #expect(CloudSyncPathValidator.isExcludedFromSync(".DS_Store"))
        #expect(CloudSyncPathValidator.isExcludedFromSync("Notes/.note.md.icloud"))
        #expect(CloudSyncPathValidator.isExcludedFromSync(".git/config"))

        // Allowed vault metadata & content
        #expect(!CloudSyncPathValidator.isExcludedFromSync(".biseo/metadata.json"))
        #expect(!CloudSyncPathValidator.isExcludedFromSync(".biseo/encryption.json"))
        #expect(!CloudSyncPathValidator.isExcludedFromSync(".biseo/themes/custom.css"))
        #expect(!CloudSyncPathValidator.isExcludedFromSync("Projects/Roadmap.md"))
    }

    // MARK: - Two-Way Folder Sync & Conflict Resolution

    @Test("Two-way folder sync propagates uploads, downloads, edits, deletions, and conflict copies")
    func twoWayFolderSyncAndConflicts() async throws {
        let vaultA = try makeTempDir("biseo-vault-a")
        let vaultB = try makeTempDir("biseo-vault-b")
        let cloudFolder = try makeTempDir("biseo-cloud")
        defer {
            try? FileManager.default.removeItem(at: vaultA)
            try? FileManager.default.removeItem(at: vaultB)
            try? FileManager.default.removeItem(at: cloudFolder)
        }

        let provider = FolderCloudSyncProvider(rootURL: cloudFolder)
        try await provider.testConnection()

        let engineA = CloudSyncEngine(vaultRootURL: vaultA, provider: provider)
        let engineB = CloudSyncEngine(vaultRootURL: vaultB, provider: provider)

        // 1. Device A creates a note and syncs up.
        let noteAURL = vaultA.appendingPathComponent("Projects/Plan.md")
        try FileManager.default.createDirectory(at: noteAURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# Plan\nInitial version".utf8).write(to: noteAURL)

        let report1 = try await engineA.sync()
        #expect(report1.uploaded == ["Projects/Plan.md"])
        #expect(report1.downloaded.isEmpty)

        // 2. Device B syncs down and receives the note.
        let report2 = try await engineB.sync()
        #expect(report2.downloaded == ["Projects/Plan.md"])
        let noteBURL = vaultB.appendingPathComponent("Projects/Plan.md")
        #expect(try String(contentsOf: noteBURL, encoding: .utf8) == "# Plan\nInitial version")

        // 3. Device B creates a second note, Device A edits the first note.
        try Data("# Plan\nEdited on A".utf8).write(to: noteAURL)
        let note2BURL = vaultB.appendingPathComponent("Ideas.md")
        try Data("# Ideas\nFrom B".utf8).write(to: note2BURL)

        let report3 = try await engineA.sync()
        #expect(report3.uploaded == ["Projects/Plan.md"])

        let report4 = try await engineB.sync()
        #expect(report4.uploaded == ["Ideas.md"])
        #expect(report4.downloaded == ["Projects/Plan.md"])
        #expect(try String(contentsOf: noteBURL, encoding: .utf8) == "# Plan\nEdited on A")

        let report5 = try await engineA.sync()
        #expect(report5.downloaded == ["Ideas.md"])
        #expect(try String(contentsOf: vaultA.appendingPathComponent("Ideas.md"), encoding: .utf8) == "# Ideas\nFrom B")

        // 4. Deletion propagation: Device A deletes Ideas.md -> removed on cloud & Device B.
        try FileManager.default.removeItem(at: vaultA.appendingPathComponent("Ideas.md"))
        let report6 = try await engineA.sync()
        #expect(report6.deletedRemote == ["Ideas.md"])

        let report7 = try await engineB.sync()
        #expect(report7.deletedLocal == ["Ideas.md"])
        #expect(!FileManager.default.fileExists(atPath: note2BURL.path))

        // 5. Conflict resolution (.keepBoth): both A and B edit Projects/Plan.md offline.
        try Data("# Plan\nConflict version from A".utf8).write(to: noteAURL)
        try Data("# Plan\nConflict version from B".utf8).write(to: noteBURL)

        _ = try await engineA.sync(conflictPolicy: .keepBoth)
        let conflictReportB = try await engineB.sync(conflictPolicy: .keepBoth)
        #expect(conflictReportB.conflicts == ["Projects/Plan.md"])

        // Device B keeps its own text in Projects/Plan.md and saves A's version in a conflict copy.
        #expect(try String(contentsOf: noteBURL, encoding: .utf8) == "# Plan\nConflict version from B")
        let projectFiles = try FileManager.default.contentsOfDirectory(
            atPath: vaultB.appendingPathComponent("Projects").path
        )
        let conflictFile = projectFiles.first { $0.contains("(Conflict ") && $0.hasSuffix(".md") }
        #expect(conflictFile != nil)
        if let conflictFile {
            let conflictContent = try String(
                contentsOf: vaultB.appendingPathComponent("Projects").appendingPathComponent(conflictFile),
                encoding: .utf8
            )
            #expect(conflictContent == "# Plan\nConflict version from A")
        }
    }

    // MARK: - End-to-End Encrypted Vault Sync

    @Test("Encrypted vault syncs ciphertext end-to-end and unlocks on a second device")
    @MainActor
    func encryptedVaultEndToEndSync() async throws {
        let vaultA = try makeTempDir("biseo-enc-a")
        let vaultB = try makeTempDir("biseo-enc-b")
        let cloudFolder = try makeTempDir("biseo-enc-cloud")
        defer {
            try? FileManager.default.removeItem(at: vaultA)
            try? FileManager.default.removeItem(at: vaultB)
            try? FileManager.default.removeItem(at: cloudFolder)
        }

        let storeA = VaultStore(
            vaultURL: vaultA,
            seedSampleContentIfEmpty: false,
            keyStorage: InMemoryVaultKeyStorage(),
            kdfIterations: 10_000
        )
        _ = try storeA.enableEncryption(passphrase: "sync-secret-passphrase", saveToKeychain: false)
        let created = storeA.createNote(title: "Secret Note", initialBody: "Top secret payload 998877")
        #expect(created != nil)

        let provider = FolderCloudSyncProvider(rootURL: cloudFolder)
        let engineA = CloudSyncEngine(vaultRootURL: vaultA, provider: provider)
        let syncA = try await engineA.sync()
        #expect(syncA.uploaded.contains("Secret Note.md"))
        #expect(syncA.uploaded.contains(VaultPaths.encryptionManifestFile))

        // Verify remote file on cloud is ciphertext, NOT plaintext!
        let remoteBytes = try Data(contentsOf: cloudFolder.appendingPathComponent("Secret Note.md"))
        #expect(VaultCrypto.isEncryptedFileData(remoteBytes))
        #expect(String(data: remoteBytes, encoding: .utf8)?.contains("Top secret payload 998877") != true)

        // Device B starts empty, syncs down, detects encryption manifest, locks, and unlocks.
        let storeB = VaultStore(
            vaultURL: vaultB,
            seedSampleContentIfEmpty: false,
            keyStorage: InMemoryVaultKeyStorage(),
            kdfIterations: 10_000
        )
        #expect(!storeB.isEncrypted)

        let engineB = CloudSyncEngine(vaultRootURL: vaultB, provider: provider)
        let syncB = try await engineB.sync()
        #expect(syncB.downloaded.contains("Secret Note.md"))
        #expect(syncB.downloaded.contains(VaultPaths.encryptionManifestFile))

        storeB.reloadAfterExternalSync()
        #expect(storeB.isEncrypted)
        #expect(storeB.isLocked)

        try storeB.unlock(passphrase: "sync-secret-passphrase")
        #expect(!storeB.isLocked)
        let syncedNote = storeB.note(at: "Secret Note.md")
        #expect(syncedNote?.body.contains("Top secret payload 998877") == true)
    }

    // MARK: - S3-Compatible Provider (SigV4 + XML + Pagination)

    @Test("S3CloudSyncProvider signs requests with AWS4-HMAC-SHA256 and handles paginated list, put, get, delete")
    func s3ProviderOperations() async throws {
        let storage = MockObjectStore()

        let transport: CloudSyncHTTPTransport = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            #expect(auth.hasPrefix("AWS4-HMAC-SHA256 Credential=AKIAEXAMPLE/"))
            #expect(auth.contains("/us-east-1/s3/aws4_request"))
            #expect(request.value(forHTTPHeaderField: "x-amz-date") != nil)
            #expect(request.value(forHTTPHeaderField: "x-amz-content-sha256") != nil)

            let url = request.url!
            let method = request.httpMethod ?? "GET"
            let path = url.path // e.g. /my-bucket or /my-bucket/biseo/Note.md

            func response(_ code: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
                HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
            }

            if method == "GET", let query = url.query, query.contains("list-type=2") {
                let items = storage.allKeys().sorted()
                let isPage2 = query.contains("continuation-token=page2")
                let slice: [String]
                let truncated: Bool
                if items.count > 1 && !isPage2 {
                    slice = [items[0]]
                    truncated = true
                } else if isPage2 {
                    slice = Array(items.dropFirst())
                    truncated = false
                } else {
                    slice = items
                    truncated = false
                }

                var xml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
                  <IsTruncated>\(truncated ? "true" : "false")</IsTruncated>
                """
                if truncated {
                    xml += "<NextContinuationToken>page2</NextContinuationToken>"
                }
                for key in slice {
                    let data = storage.get(key) ?? Data()
                    xml += """
                    <Contents>
                      <Key>\(key)</Key>
                      <LastModified>2027-01-01T01:00:00.000Z</LastModified>
                      <ETag>"\(CloudSyncPathValidator.sha256Hex(data))"</ETag>
                      <Size>\(data.count)</Size>
                    </Contents>
                    """
                }
                xml += "</ListBucketResult>"
                return (Data(xml.utf8), response(200))
            }

            // Strip /my-bucket/
            let bucketPrefix = "/my-bucket/"
            guard path.hasPrefix(bucketPrefix) else {
                return (Data("Bad bucket".utf8), response(404))
            }
            let key = String(path.dropFirst(bucketPrefix.count))

            switch method {
            case "PUT":
                let body = request.httpBody ?? Data()
                storage.set(key, data: body)
                return (Data(), response(200, headers: ["ETag": "\"\(CloudSyncPathValidator.sha256Hex(body))\""]))
            case "GET":
                if let data = storage.get(key) {
                    return (data, response(200))
                }
                return (Data("NotFound".utf8), response(404))
            case "DELETE":
                storage.delete(key)
                return (Data(), response(204))
            default:
                return (Data(), response(405))
            }
        }

        let provider = S3CloudSyncProvider(
            endpointURL: URL(string: "https://s3.us-east-1.amazonaws.com")!,
            region: "us-east-1",
            bucket: "my-bucket",
            prefix: "biseo",
            usePathStyle: true,
            accessKeyID: "AKIAEXAMPLE",
            secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            transport: transport
        )

        try await provider.testConnection()

        let up1 = try await provider.uploadFile(Data("Hello S3".utf8), relativePath: "Welcome.md")
        #expect(up1?.relativePath == "Welcome.md")
        _ = try await provider.uploadFile(Data("Nested".utf8), relativePath: "Work/Tasks.md")

        let listed = try await provider.listFiles()
        #expect(listed.map(\.relativePath) == ["Welcome.md", "Work/Tasks.md"])

        let downloaded = try await provider.downloadFile(relativePath: "Work/Tasks.md")
        #expect(String(data: downloaded, encoding: .utf8) == "Nested")

        try await provider.deleteFile(relativePath: "Welcome.md")
        let afterDelete = try await provider.listFiles()
        #expect(afterDelete.map(\.relativePath) == ["Work/Tasks.md"])
    }

    // MARK: - WebDAV Provider (PROPFIND + Depth: 1 Fallback + MKCOL)

    @Test("WebDAVCloudSyncProvider supports Basic Auth, Depth: 1 fallback, MKCOL, PUT, GET, DELETE")
    func webdavProviderOperations() async throws {
        let storage = MockObjectStore()

        let transport: CloudSyncHTTPTransport = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            let expectedToken = Data("alice:app-secret".utf8).base64EncodedString()
            #expect(auth == "Basic \(expectedToken)")

            let url = request.url!
            let method = request.httpMethod ?? "GET"
            let path = url.path

            func response(_ code: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
                HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
            }

            let basePrefix = "/dav/biseo"
            let rel: String
            if path.hasPrefix(basePrefix + "/") {
                rel = String(path.dropFirst((basePrefix + "/").count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else {
                rel = ""
            }

            switch method {
            case "PROPFIND":
                let depth = request.value(forHTTPHeaderField: "Depth") ?? "0"
                if depth == "infinity" {
                    // Simulate Nextcloud/Apache forbidding Depth: infinity -> triggers Depth: 1 fallback!
                    return (Data("Forbidden".utf8), response(403))
                }
                if depth == "0" {
                    let xml = """
                    <?xml version="1.0" encoding="utf-8"?>
                    <d:multistatus xmlns:d="DAV:">
                      <d:response>
                        <d:href>\(basePrefix)/</d:href>
                        <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
                      </d:response>
                    </d:multistatus>
                    """
                    return (Data(xml.utf8), response(207))
                }

                // Depth: 1 listing for `rel`
                var responses = """
                <d:response>
                  <d:href>\(basePrefix)/\(rel.isEmpty ? "" : rel + "/")</d:href>
                  <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
                </d:response>
                """

                var emittedDirs = Set<String>()
                for key in storage.allKeys().sorted() {
                    let childPath: String
                    if rel.isEmpty {
                        childPath = key
                    } else if key.hasPrefix(rel + "/") {
                        childPath = String(key.dropFirst(rel.count + 1))
                    } else {
                        continue
                    }

                    if let slash = childPath.firstIndex(of: "/") {
                        let subDir = String(childPath[..<slash])
                        if emittedDirs.insert(subDir).inserted {
                            let fullDir = rel.isEmpty ? subDir : "\(rel)/\(subDir)"
                            responses += """
                            <d:response>
                              <d:href>\(basePrefix)/\(fullDir)/</d:href>
                              <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
                            </d:response>
                            """
                        }
                    } else {
                        let data = storage.get(key) ?? Data()
                        responses += """
                        <d:response>
                          <d:href>\(basePrefix)/\(key)</d:href>
                          <d:propstat>
                            <d:prop>
                              <d:resourcetype/>
                              <d:getcontentlength>\(data.count)</d:getcontentlength>
                              <d:getlastmodified>Fri, 01 Jan 2027 01:00:00 GMT</d:getlastmodified>
                              <d:getetag>"\(CloudSyncPathValidator.sha256Hex(data))"</d:getetag>
                            </d:prop>
                          </d:propstat>
                        </d:response>
                        """
                    }
                }
                let xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><d:multistatus xmlns:d=\"DAV:\">\(responses)</d:multistatus>"
                return (Data(xml.utf8), response(207))

            case "MKCOL":
                return (Data(), response(201))

            case "PUT":
                let body = request.httpBody ?? Data()
                storage.set(rel, data: body)
                return (Data(), response(201, headers: ["ETag": "\"\(CloudSyncPathValidator.sha256Hex(body))\""]))

            case "GET":
                if let data = storage.get(rel) {
                    return (data, response(200))
                }
                return (Data(), response(404))

            case "DELETE":
                storage.delete(rel)
                return (Data(), response(204))

            default:
                return (Data(), response(405))
            }
        }

        let provider = WebDAVCloudSyncProvider(
            baseURL: URL(string: "https://cloud.example.com/dav/biseo")!,
            username: "alice",
            password: "app-secret",
            transport: transport
        )

        try await provider.testConnection()
        _ = try await provider.uploadFile(Data("Root note".utf8), relativePath: "Root.md")
        _ = try await provider.uploadFile(Data("Deep note".utf8), relativePath: "Folder/Sub/Deep.md")

        let listed = try await provider.listFiles()
        #expect(listed.map(\.relativePath) == ["Folder/Sub/Deep.md", "Root.md"])

        let downloaded = try await provider.downloadFile(relativePath: "Folder/Sub/Deep.md")
        #expect(String(data: downloaded, encoding: .utf8) == "Deep note")

        try await provider.deleteFile(relativePath: "Root.md")
        let afterDelete = try await provider.listFiles()
        #expect(afterDelete.map(\.relativePath) == ["Folder/Sub/Deep.md"])
    }

    // MARK: - Factory Validation

    @Test("CloudSyncProviderFactory rejects vault self-sync and invalid endpoints")
    func factoryValidation() throws {
        let vaultURL = URL(fileURLWithPath: "/tmp/biseo-test-vault", isDirectory: true)

        var sameFolderConfig = CloudSyncConfiguration(isEnabled: true, provider: .folder, folderPath: vaultURL.path)
        #expect(throws: CloudSyncError.self) {
            _ = try CloudSyncProviderFactory.makeProvider(configuration: sameFolderConfig, vaultRootURL: vaultURL)
        }

        sameFolderConfig.folderPath = vaultURL.appendingPathComponent("subfolder").path
        #expect(throws: CloudSyncError.self) {
            _ = try CloudSyncProviderFactory.makeProvider(configuration: sameFolderConfig, vaultRootURL: vaultURL)
        }

        let badSchemeWebDAV = CloudSyncConfiguration(isEnabled: true, provider: .webdav, webdavBaseURL: "file:///etc/passwd")
        #expect(throws: CloudSyncError.self) {
            _ = try CloudSyncProviderFactory.makeProvider(configuration: badSchemeWebDAV, vaultRootURL: vaultURL)
        }
    }
}

private final class MockObjectStore: @unchecked Sendable {
    private let lock = NSLock()
    private var objects: [String: Data] = [:]

    func get(_ key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return objects[key]
    }

    func set(_ key: String, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        objects[key] = data
    }

    func delete(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        objects.removeValue(forKey: key)
    }

    func allKeys() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(objects.keys)
    }
}
