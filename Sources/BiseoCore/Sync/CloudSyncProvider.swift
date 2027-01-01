import CryptoKit
import Foundation

/// Abstraction for executing HTTP requests so S3 and WebDAV providers can be unit-tested offline.
public typealias CloudSyncHTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Common interface implemented by all cloud sync storage backends.
public protocol CloudSyncProvider: Sendable {
    func testConnection() async throws
    func listFiles() async throws -> [CloudSyncRemoteEntry]
    func downloadFile(relativePath: String) async throws -> Data
    func uploadFile(_ data: Data, relativePath: String) async throws -> CloudSyncRemoteEntry?
    func deleteFile(relativePath: String) async throws
}

/// Default `URLSession`-backed HTTP transport.
public enum CloudSyncDefaultTransport {
    public static let shared: CloudSyncHTTPTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudSyncError.invalidResponse("Non-HTTP response received.")
        }
        return (data, http)
    }
}

/// Validates and normalizes relative vault paths for safe cross-provider sync.
public enum CloudSyncPathValidator {
    public static func normalizeAndValidate(_ relativePath: String) throws -> String {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CloudSyncError.invalidRelativePath(relativePath)
        }
        guard !trimmed.contains("\0"), !trimmed.contains("\\") else {
            throw CloudSyncError.invalidRelativePath(relativePath)
        }

        var cleaned = trimmed
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        guard !cleaned.isEmpty else {
            throw CloudSyncError.invalidRelativePath(relativePath)
        }

        let components = cleaned.split(separator: "/", omittingEmptySubsequences: false)
        for comp in components {
            if comp.isEmpty || comp == "." || comp == ".." {
                throw CloudSyncError.invalidRelativePath(relativePath)
            }
        }
        return cleaned
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Computes whether `path` is excluded from cloud sync (device-local state, OS junk, VCS).
    public static func isExcludedFromSync(_ relativePath: String) -> Bool {
        let normalized = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalized.isEmpty { return true }
        if normalized == CloudSyncState.relativePath { return true }
        if normalized == ".biseo/reminders-sync.json" { return true }

        let components = normalized.split(separator: "/").map(String.init)
        guard let last = components.last else { return true }

        if last == ".DS_Store" || last == "Thumbs.db" || last == "desktop.ini" {
            return true
        }
        if last.hasSuffix(".icloud") || last.hasSuffix(".tmp") || last.hasPrefix("~$") {
            return true
        }
        if components.contains(".git") || components.contains(".Trash") {
            return true
        }
        // Only sync known `.biseo/` files (`metadata.json`, `encryption.json`, `themes/**`), skip other hidden root folders.
        if let first = components.first, first.hasPrefix(".") {
            if first == VaultPaths.metadataDirectory {
                if normalized == VaultPaths.metadataFile || normalized == VaultPaths.encryptionManifestFile {
                    return false
                }
                if normalized.hasPrefix(VaultPaths.themesDirectory + "/") {
                    return false
                }
                return true
            }
            return true
        }
        return false
    }
}

/// Factory that builds a concrete `CloudSyncProvider` from `CloudSyncConfiguration` and `APIKeyStorage`.
public enum CloudSyncProviderFactory {
    public static func makeProvider(
        configuration: CloudSyncConfiguration,
        vaultRootURL: URL,
        keyStorage: any APIKeyStorage = DefaultAPIKeyStorage(),
        transport: @escaping CloudSyncHTTPTransport = CloudSyncDefaultTransport.shared
    ) throws -> any CloudSyncProvider {
        switch configuration.provider {
        case .folder:
            let path = configuration.folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else {
                throw CloudSyncError.notConfigured("Please choose a target sync folder (such as iCloud Drive).")
            }
            let expanded = (path as NSString).expandingTildeInPath
            let targetURL = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
            let vaultStd = vaultRootURL.standardizedFileURL
            if targetURL.path == vaultStd.path
                || targetURL.path.hasPrefix(vaultStd.path + "/")
                || vaultStd.path.hasPrefix(targetURL.path + "/") {
                throw CloudSyncError.folderMatchesVaultRoot
            }
            return FolderCloudSyncProvider(rootURL: targetURL)

        case .s3:
            let endpoint = configuration.s3Endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            let region = configuration.s3Region.trimmingCharacters(in: .whitespacesAndNewlines)
            let bucket = configuration.s3Bucket.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !endpoint.isEmpty, !region.isEmpty, !bucket.isEmpty else {
                throw CloudSyncError.notConfigured("S3 endpoint, region, and bucket are required.")
            }
            guard let endpointURL = URL(string: endpoint),
                  let scheme = endpointURL.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  endpointURL.host != nil else {
                throw CloudSyncError.invalidEndpoint(endpoint)
            }
            let accessKey = (try? keyStorage.loadAPIKey(for: CloudSyncSecretKey.s3AccessKeyID.rawValue))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let secretKey = (try? keyStorage.loadAPIKey(for: CloudSyncSecretKey.s3SecretAccessKey.rawValue))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !accessKey.isEmpty, !secretKey.isEmpty else {
                throw CloudSyncError.missingCredentials("S3 Access Key ID and Secret Access Key are required.")
            }
            return S3CloudSyncProvider(
                endpointURL: endpointURL,
                region: region,
                bucket: bucket,
                prefix: configuration.normalizedS3Prefix,
                usePathStyle: configuration.s3UsePathStyle,
                accessKeyID: accessKey,
                secretAccessKey: secretKey,
                transport: transport
            )

        case .webdav:
            let rawURL = configuration.webdavBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawURL.isEmpty else {
                throw CloudSyncError.notConfigured("WebDAV server URL is required.")
            }
            guard let baseURL = URL(string: rawURL),
                  let scheme = baseURL.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  baseURL.host != nil else {
                throw CloudSyncError.invalidEndpoint(rawURL)
            }
            let username = configuration.webdavUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let password = (try? keyStorage.loadAPIKey(for: CloudSyncSecretKey.webdavPassword.rawValue)) ?? ""
            return WebDAVCloudSyncProvider(
                baseURL: baseURL,
                username: username,
                password: password,
                transport: transport
            )
        }
    }
}

// MARK: - 1. Folder / iCloud Drive Sync Provider

/// Syncs vault files with any local or cloud-backed folder (iCloud Drive, Dropbox, Google Drive, NAS).
public final class FolderCloudSyncProvider: CloudSyncProvider, @unchecked Sendable {
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }

    private func validatedURL(forRelativePath relativePath: String) throws -> URL {
        let normalized = try CloudSyncPathValidator.normalizeAndValidate(relativePath)
        let candidate = rootURL.appendingPathComponent(normalized).standardizedFileURL
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else {
            throw CloudSyncError.invalidRelativePath(relativePath)
        }
        return candidate
    }

    public func testConnection() async throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw CloudSyncError.invalidEndpoint(rootURL.path)
        }
        // Verify writeability using a temporary probe file.
        let probe = rootURL.appendingPathComponent(".biseo-sync-probe-\(UUID().uuidString)")
        try Data("ok".utf8).write(to: probe, options: .atomic)
        try? FileManager.default.removeItem(at: probe)
    }

    public func listFiles() async throws -> [CloudSyncRemoteEntry] {
        try listFilesSync()
    }

    private func listFilesSync() throws -> [CloudSyncRemoteEntry] {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }

        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        var entries: [CloudSyncRemoteEntry] = []

        for case let url as URL in enumerator {
            let std = url.standardizedFileURL
            guard std.path.hasPrefix(rootPrefix) else { continue }
            let rel = String(std.path.dropFirst(rootPrefix.count))

            let values = try? std.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if rel == ".git" || rel == ".Trash" {
                    enumerator.skipDescendants()
                }
                continue
            }

            if CloudSyncPathValidator.isExcludedFromSync(rel) {
                continue
            }

            guard let validated = try? CloudSyncPathValidator.normalizeAndValidate(rel) else {
                continue
            }

            let data = (try? Data(contentsOf: std)) ?? Data()
            let etag = CloudSyncPathValidator.sha256Hex(data)
            entries.append(
                CloudSyncRemoteEntry(
                    relativePath: validated,
                    size: Int64(values?.fileSize ?? data.count),
                    modifiedAt: values?.contentModificationDate ?? Date(),
                    etag: etag
                )
            )
        }

        return entries.sorted { $0.relativePath < $1.relativePath }
    }

    public func downloadFile(relativePath: String) async throws -> Data {
        let url = try validatedURL(forRelativePath: relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CloudSyncError.httpError(statusCode: 404, message: "File not found: \(relativePath)")
        }
        return try Data(contentsOf: url)
    }

    public func uploadFile(_ data: Data, relativePath: String) async throws -> CloudSyncRemoteEntry? {
        let url = try validatedURL(forRelativePath: relativePath)
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)

        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return CloudSyncRemoteEntry(
            relativePath: try CloudSyncPathValidator.normalizeAndValidate(relativePath),
            size: Int64(values?.fileSize ?? data.count),
            modifiedAt: values?.contentModificationDate ?? Date(),
            etag: CloudSyncPathValidator.sha256Hex(data)
        )
    }

    public func deleteFile(relativePath: String) async throws {
        let url = try validatedURL(forRelativePath: relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - 2. S3-Compatible Sync Provider (AWS Signature V4)

/// Pure-Swift S3-compatible client supporting AWS S3, Cloudflare R2, Backblaze B2, MinIO, etc.
public final class S3CloudSyncProvider: CloudSyncProvider, Sendable {
    public let endpointURL: URL
    public let region: String
    public let bucket: String
    public let prefix: String
    public let usePathStyle: Bool
    private let accessKeyID: String
    private let secretAccessKey: String
    private let transport: CloudSyncHTTPTransport

    public init(
        endpointURL: URL,
        region: String,
        bucket: String,
        prefix: String = "",
        usePathStyle: Bool = true,
        accessKeyID: String,
        secretAccessKey: String,
        transport: @escaping CloudSyncHTTPTransport = CloudSyncDefaultTransport.shared
    ) {
        self.endpointURL = endpointURL
        self.region = region
        self.bucket = bucket
        var cleanPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleanPrefix.hasPrefix("/") { cleanPrefix.removeFirst() }
        while cleanPrefix.hasSuffix("/") { cleanPrefix.removeLast() }
        self.prefix = cleanPrefix
        self.usePathStyle = usePathStyle
        self.accessKeyID = accessKeyID
        self.secretAccessKey = secretAccessKey
        self.transport = transport
    }

    private func fullObjectKey(forRelativePath relativePath: String) throws -> String {
        let normalized = try CloudSyncPathValidator.normalizeAndValidate(relativePath)
        if prefix.isEmpty {
            return normalized
        }
        return "\(prefix)/\(normalized)"
    }

    private func relativePath(fromObjectKey key: String) -> String? {
        if prefix.isEmpty {
            return try? CloudSyncPathValidator.normalizeAndValidate(key)
        }
        let expectedPrefix = prefix + "/"
        guard key.hasPrefix(expectedPrefix) else { return nil }
        let stripped = String(key.dropFirst(expectedPrefix.count))
        return try? CloudSyncPathValidator.normalizeAndValidate(stripped)
    }

    private func buildRequest(
        method: String,
        objectKey: String? = nil,
        queryItems: [(String, String)] = [],
        body: Data = Data(),
        contentType: String? = nil,
        date: Date = Date()
    ) throws -> URLRequest {
        guard var components = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false),
              let originalHost = components.host else {
            throw CloudSyncError.invalidEndpoint(endpointURL.absoluteString)
        }

        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var pathSegments: [String] = []
        if !basePath.isEmpty {
            pathSegments.append(contentsOf: basePath.split(separator: "/").map(String.init))
        }

        if usePathStyle {
            pathSegments.append(bucket)
        } else {
            components.host = "\(bucket).\(originalHost)"
        }

        if let objectKey, !objectKey.isEmpty {
            pathSegments.append(contentsOf: objectKey.split(separator: "/").map(String.init))
        }

        let encodedPath: String
        if pathSegments.isEmpty {
            encodedPath = "/"
        } else {
            encodedPath = "/" + pathSegments.map { Self.awsPercentEncode($0) }.joined(separator: "/")
        }

        // Canonical query string sorted lexicographically by encoded key then value.
        let sortedQuery = queryItems
            .map { (Self.awsPercentEncode($0.0), Self.awsPercentEncode($0.1)) }
            .sorted { lhs, rhs in
                if lhs.0 == rhs.0 { return lhs.1 < rhs.1 }
                return lhs.0 < rhs.0
            }
        let canonicalQuery = sortedQuery.map { "\($0.0)=\($0.1)" }.joined(separator: "&")

        components.percentEncodedPath = encodedPath
        components.percentEncodedQuery = canonicalQuery.isEmpty ? nil : canonicalQuery

        guard let finalURL = components.url else {
            throw CloudSyncError.invalidEndpoint(endpointURL.absoluteString)
        }

        var request = URLRequest(url: finalURL)
        request.httpMethod = method
        if !body.isEmpty {
            request.httpBody = body
        }

        let hostHeader: String
        if let port = components.port {
            hostHeader = "\(components.host ?? originalHost):\(port)"
        } else {
            hostHeader = components.host ?? originalHost
        }

        let amzDate = Self.amzDateFormatter.string(from: date)
        let dateStamp = Self.dateStampFormatter.string(from: date)
        let payloadHash = CloudSyncPathValidator.sha256Hex(body)

        var headersToSign: [(String, String)] = [
            ("host", hostHeader),
            ("x-amz-content-sha256", payloadHash),
            ("x-amz-date", amzDate)
        ]
        if let contentType {
            headersToSign.append(("content-type", contentType))
        }
        headersToSign.sort { $0.0 < $1.0 }

        let canonicalHeaders = headersToSign.map { "\($0.0):\($0.1)\n" }.joined()
        let signedHeaders = headersToSign.map { $0.0 }.joined(separator: ";")

        let canonicalRequest = [
            method,
            encodedPath,
            canonicalQuery,
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let canonicalRequestHash = CloudSyncPathValidator.sha256Hex(Data(canonicalRequest.utf8))
        let credentialScope = "\(dateStamp)/\(region)/s3/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            canonicalRequestHash
        ].joined(separator: "\n")

        let signingKey = Self.deriveSigningKey(
            secretAccessKey: secretAccessKey,
            dateStamp: dateStamp,
            region: region,
            service: "s3"
        )
        let signature = Self.hmacSHA256Hex(key: signingKey, message: stringToSign)
        let authorization = "AWS4-HMAC-SHA256 Credential=\(accessKeyID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        request.setValue(hostHeader, forHTTPHeaderField: "Host")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        request.setValue(authorization, forHTTPHeaderField: "Authorization")

        return request
    }

    public func testConnection() async throws {
        var query: [(String, String)] = [
            ("list-type", "2"),
            ("max-keys", "1")
        ]
        if !prefix.isEmpty {
            query.append(("prefix", prefix + "/"))
        }
        let request = try buildRequest(method: "GET", queryItems: query)
        let (data, response) = try await transport(request)
        guard (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: data, encoding: .utf8) ?? ""
            )
        }
    }

    public func listFiles() async throws -> [CloudSyncRemoteEntry] {
        var allEntries: [CloudSyncRemoteEntry] = []
        var continuationToken: String? = nil

        repeat {
            var query: [(String, String)] = [("list-type", "2")]
            if !prefix.isEmpty {
                query.append(("prefix", prefix + "/"))
            }
            if let token = continuationToken {
                query.append(("continuation-token", token))
            }

            let request = try buildRequest(method: "GET", queryItems: query)
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                throw CloudSyncError.httpError(
                    statusCode: response.statusCode,
                    message: String(data: data, encoding: .utf8) ?? ""
                )
            }

            let page = try S3ListObjectsParser.parse(data: data)
            for obj in page.objects {
                if obj.key.hasSuffix("/") { continue }
                guard let rel = relativePath(fromObjectKey: obj.key) else { continue }
                if CloudSyncPathValidator.isExcludedFromSync(rel) { continue }
                allEntries.append(
                    CloudSyncRemoteEntry(
                        relativePath: rel,
                        size: obj.size,
                        modifiedAt: obj.lastModified,
                        etag: obj.etag
                    )
                )
            }

            continuationToken = page.isTruncated ? page.nextContinuationToken : nil
        } while continuationToken != nil

        return allEntries.sorted { $0.relativePath < $1.relativePath }
    }

    public func downloadFile(relativePath: String) async throws -> Data {
        let key = try fullObjectKey(forRelativePath: relativePath)
        let request = try buildRequest(method: "GET", objectKey: key)
        let (data, response) = try await transport(request)
        guard (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: data, encoding: .utf8) ?? ""
            )
        }
        return data
    }

    public func uploadFile(_ data: Data, relativePath: String) async throws -> CloudSyncRemoteEntry? {
        let normalized = try CloudSyncPathValidator.normalizeAndValidate(relativePath)
        let key = try fullObjectKey(forRelativePath: normalized)
        let request = try buildRequest(
            method: "PUT",
            objectKey: key,
            body: data,
            contentType: "application/octet-stream"
        )
        let (respData, response) = try await transport(request)
        guard (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: respData, encoding: .utf8) ?? ""
            )
        }
        let etag = response.value(forHTTPHeaderField: "ETag")?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return CloudSyncRemoteEntry(
            relativePath: normalized,
            size: Int64(data.count),
            modifiedAt: Date(),
            etag: etag
        )
    }

    public func deleteFile(relativePath: String) async throws {
        let key = try fullObjectKey(forRelativePath: relativePath)
        let request = try buildRequest(method: "DELETE", objectKey: key)
        let (respData, response) = try await transport(request)
        // S3 returns 204 No Content (or 200 / 404 if already gone)
        guard (200...299).contains(response.statusCode) || response.statusCode == 404 else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: respData, encoding: .utf8) ?? ""
            )
        }
    }

    // MARK: AWS SigV4 Helpers

    private static let amzDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    private static let dateStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    private static func deriveSigningKey(
        secretAccessKey: String,
        dateStamp: String,
        region: String,
        service: String
    ) -> SymmetricKey {
        let kSecret = SymmetricKey(data: Data(("AWS4" + secretAccessKey).utf8))
        let kDate = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(dateStamp.utf8), using: kSecret)))
        let kRegion = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(region.utf8), using: kDate)))
        let kService = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(service.utf8), using: kRegion)))
        return SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data("aws4_request".utf8), using: kService)))
    }

    private static func hmacSHA256Hex(key: SymmetricKey, message: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// Strict RFC 3986 percent-encoding required by AWS Signature V4.
    public static func awsPercentEncode(_ input: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        var result = ""
        for byte in input.utf8 {
            let scalar = UnicodeScalar(byte)
            if unreserved.contains(scalar) {
                result.append(Character(scalar))
            } else {
                result.append(String(format: "%%%02X", byte))
            }
        }
        return result
    }
}

private struct S3ParsedObject {
    let key: String
    let size: Int64
    let lastModified: Date
    let etag: String?
}

private struct S3ListObjectsPage {
    let objects: [S3ParsedObject]
    let isTruncated: Bool
    let nextContinuationToken: String?
}

private final class S3ListObjectsParser: NSObject, XMLParserDelegate {
    private var objects: [S3ParsedObject] = []
    private var isTruncated = false
    private var nextContinuationToken: String?

    private var inContents = false
    private var currentElement = ""
    private var currentText = ""

    private var currentKey = ""
    private var currentSize: Int64 = 0
    private var currentLastModified: Date = Date()
    private var currentETag: String?

    private let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private let isoFormatterStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(data: Data) throws -> S3ListObjectsPage {
        let delegate = S3ListObjectsParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw CloudSyncError.invalidResponse("Failed to parse S3 ListObjectsV2 XML.")
        }
        return S3ListObjectsPage(
            objects: delegate.objects,
            isTruncated: delegate.isTruncated,
            nextContinuationToken: delegate.nextContinuationToken
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        currentText = ""
        if elementName == "Contents" {
            inContents = true
            currentKey = ""
            currentSize = 0
            currentLastModified = Date()
            currentETag = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if inContents {
            switch elementName {
            case "Key":
                currentKey = trimmed
            case "Size":
                currentSize = Int64(trimmed) ?? 0
            case "LastModified":
                currentLastModified = isoFormatterWithFractional.date(from: trimmed)
                    ?? isoFormatterStandard.date(from: trimmed)
                    ?? Date()
            case "ETag":
                currentETag = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            case "Contents":
                if !currentKey.isEmpty {
                    objects.append(
                        S3ParsedObject(
                            key: currentKey,
                            size: currentSize,
                            lastModified: currentLastModified,
                            etag: currentETag
                        )
                    )
                }
                inContents = false
            default:
                break
            }
        } else {
            switch elementName {
            case "IsTruncated":
                isTruncated = trimmed.lowercased() == "true"
            case "NextContinuationToken":
                if !trimmed.isEmpty {
                    nextContinuationToken = trimmed
                }
            default:
                break
            }
        }
        currentText = ""
    }
}

// MARK: - 3. WebDAV Sync Provider (RFC 4918)

/// Pure-Swift WebDAV client supporting Nextcloud, OwnCloud, Fastmail, Synology NAS, etc.
public final class WebDAVCloudSyncProvider: CloudSyncProvider, Sendable {
    public let baseURL: URL
    private let username: String
    private let password: String
    private let transport: CloudSyncHTTPTransport

    public init(
        baseURL: URL,
        username: String = "",
        password: String = "",
        transport: @escaping CloudSyncHTTPTransport = CloudSyncDefaultTransport.shared
    ) {
        // Ensure trailing slash on baseURL so relative resolution is consistent.
        if baseURL.absoluteString.hasSuffix("/") {
            self.baseURL = baseURL
        } else {
            self.baseURL = baseURL.appendingPathComponent("", isDirectory: true)
        }
        self.username = username
        self.password = password
        self.transport = transport
    }

    private func authorizedRequest(url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !username.isEmpty || !password.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func fileURL(forRelativePath relativePath: String) throws -> URL {
        let normalized = try CloudSyncPathValidator.normalizeAndValidate(relativePath)
        var url = baseURL
        for component in normalized.split(separator: "/").map(String.init) {
            url = url.appendingPathComponent(component)
        }
        return url
    }

    public func testConnection() async throws {
        var request = authorizedRequest(url: baseURL, method: "PROPFIND")
        request.setValue("0", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.propfindBody.utf8)

        let (data, response) = try await transport(request)
        if response.statusCode == 404 {
            // Try creating the base collection if it doesn't exist yet.
            let mkcol = authorizedRequest(url: baseURL, method: "MKCOL")
            let (mkData, mkResp) = try await transport(mkcol)
            guard (200...299).contains(mkResp.statusCode) || mkResp.statusCode == 405 else {
                throw CloudSyncError.httpError(
                    statusCode: mkResp.statusCode,
                    message: String(data: mkData, encoding: .utf8) ?? ""
                )
            }
            return
        }
        guard response.statusCode == 207 || (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: data, encoding: .utf8) ?? ""
            )
        }
    }

    public func listFiles() async throws -> [CloudSyncRemoteEntry] {
        // Try Depth: infinity first; if server forbids it (403/400/501), fall back to recursive Depth: 1.
        do {
            let items = try await propfind(url: baseURL, depth: "infinity")
            return extractFiles(from: items)
        } catch let error as CloudSyncError {
            if case .httpError(let code, _) = error, code == 403 || code == 400 || code == 501 {
                return try await listFilesRecursivelyDepth1()
            }
            throw error
        }
    }

    private func listFilesRecursivelyDepth1() async throws -> [CloudSyncRemoteEntry] {
        var result: [CloudSyncRemoteEntry] = []
        var queue: [URL] = [baseURL]
        var visitedPaths: Set<String> = [normalizedURLPath(baseURL.path)]

        while !queue.isEmpty {
            let current = queue.removeFirst()
            let items = try await propfind(url: current, depth: "1")
            let currentNormPath = normalizedURLPath(current.path)

            for item in items {
                let itemNormPath = normalizedURLPath(item.decodedPath)
                if itemNormPath == currentNormPath { continue }

                if item.isCollection {
                    if visitedPaths.insert(itemNormPath).inserted,
                       let rel = relativePathFromWebDAVPath(itemNormPath),
                       !CloudSyncPathValidator.isExcludedFromSync(rel + "/probe") {
                        if let dirURL = try? fileURL(forRelativePath: rel) {
                            queue.append(dirURL)
                        }
                    }
                } else if let rel = relativePathFromWebDAVPath(itemNormPath),
                          !CloudSyncPathValidator.isExcludedFromSync(rel) {
                    result.append(
                        CloudSyncRemoteEntry(
                            relativePath: rel,
                            size: item.size,
                            modifiedAt: item.modifiedAt,
                            etag: item.etag
                        )
                    )
                }
            }
        }
        return result.sorted { $0.relativePath < $1.relativePath }
    }

    private func extractFiles(from items: [WebDAVParsedItem]) -> [CloudSyncRemoteEntry] {
        let baseNormPath = normalizedURLPath(baseURL.path)
        var entries: [CloudSyncRemoteEntry] = []

        for item in items {
            if item.isCollection { continue }
            let itemNormPath = normalizedURLPath(item.decodedPath)
            if itemNormPath == baseNormPath { continue }
            guard let rel = relativePathFromWebDAVPath(itemNormPath) else { continue }
            if CloudSyncPathValidator.isExcludedFromSync(rel) { continue }

            entries.append(
                CloudSyncRemoteEntry(
                    relativePath: rel,
                    size: item.size,
                    modifiedAt: item.modifiedAt,
                    etag: item.etag
                )
            )
        }
        return entries.sorted { $0.relativePath < $1.relativePath }
    }

    private func propfind(url: URL, depth: String) async throws -> [WebDAVParsedItem] {
        var request = authorizedRequest(url: url, method: "PROPFIND")
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.propfindBody.utf8)

        let (data, response) = try await transport(request)
        if response.statusCode == 404 {
            return []
        }
        guard response.statusCode == 207 || (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: data, encoding: .utf8) ?? ""
            )
        }
        return try WebDAVMultistatusParser.parse(data: data)
    }

    public func downloadFile(relativePath: String) async throws -> Data {
        let url = try fileURL(forRelativePath: relativePath)
        let request = authorizedRequest(url: url, method: "GET")
        let (data, response) = try await transport(request)
        guard (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: data, encoding: .utf8) ?? ""
            )
        }
        return data
    }

    public func uploadFile(_ data: Data, relativePath: String) async throws -> CloudSyncRemoteEntry? {
        let normalized = try CloudSyncPathValidator.normalizeAndValidate(relativePath)
        try await ensureParentCollectionsExist(forRelativePath: normalized)

        let url = try fileURL(forRelativePath: normalized)
        var request = authorizedRequest(url: url, method: "PUT")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data

        let (respData, response) = try await transport(request)
        guard (200...299).contains(response.statusCode) else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: respData, encoding: .utf8) ?? ""
            )
        }

        let etag = response.value(forHTTPHeaderField: "ETag")?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return CloudSyncRemoteEntry(
            relativePath: normalized,
            size: Int64(data.count),
            modifiedAt: Date(),
            etag: etag
        )
    }

    public func deleteFile(relativePath: String) async throws {
        let url = try fileURL(forRelativePath: relativePath)
        let request = authorizedRequest(url: url, method: "DELETE")
        let (respData, response) = try await transport(request)
        guard (200...299).contains(response.statusCode) || response.statusCode == 404 else {
            throw CloudSyncError.httpError(
                statusCode: response.statusCode,
                message: String(data: respData, encoding: .utf8) ?? ""
            )
        }
    }

    private func ensureParentCollectionsExist(forRelativePath normalized: String) async throws {
        let components = normalized.split(separator: "/").map(String.init)
        guard components.count > 1 else { return }

        var currentURL = baseURL
        for dirComponent in components.dropLast() {
            currentURL = currentURL.appendingPathComponent(dirComponent, isDirectory: true)
            let req = authorizedRequest(url: currentURL, method: "MKCOL")
            let (_, resp) = try await transport(req)
            // 201 Created, 405 Method Not Allowed (already exists), 301/409 handled gracefully
            if !(200...299).contains(resp.statusCode) && resp.statusCode != 405 && resp.statusCode != 301 {
                // Ignore if parent already exists; actual PUT will report any real permission failure.
                continue
            }
        }
    }

    private func normalizedURLPath(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") && result.count > 1 {
            result.removeLast()
        }
        return result
    }

    private func relativePathFromWebDAVPath(_ itemNormalizedPath: String) -> String? {
        let baseNorm = normalizedURLPath(baseURL.path)
        let prefix = baseNorm == "/" ? "/" : baseNorm + "/"
        guard itemNormalizedPath.hasPrefix(prefix) else { return nil }
        let rel = String(itemNormalizedPath.dropFirst(prefix.count))
        return try? CloudSyncPathValidator.normalizeAndValidate(rel)
    }

    private static let propfindBody = """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:">
      <d:prop>
        <d:resourcetype/>
        <d:getcontentlength/>
        <d:getlastmodified/>
        <d:getetag/>
      </d:prop>
    </d:propfind>
    """
}

private struct WebDAVParsedItem {
    let decodedPath: String
    let isCollection: Bool
    let size: Int64
    let modifiedAt: Date
    let etag: String?
}

private final class WebDAVMultistatusParser: NSObject, XMLParserDelegate {
    private var items: [WebDAVParsedItem] = []

    private var inResponse = false
    private var inResourceType = false
    private var currentText = ""

    private var currentHref = ""
    private var currentIsCollection = false
    private var currentSize: Int64 = 0
    private var currentModifiedAt = Date()
    private var currentETag: String?

    private let rfc1123Formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(data: Data) throws -> [WebDAVParsedItem] {
        let delegate = WebDAVMultistatusParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw CloudSyncError.invalidResponse("Failed to parse WebDAV multistatus XML.")
        }
        return delegate.items
    }

    private static func localName(_ elementName: String) -> String {
        if let idx = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: idx)...]).lowercased()
        }
        return elementName.lowercased()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = Self.localName(elementName)
        currentText = ""
        if name == "response" {
            inResponse = true
            inResourceType = false
            currentHref = ""
            currentIsCollection = false
            currentSize = 0
            currentModifiedAt = Date()
            currentETag = nil
        } else if inResponse && name == "resourcetype" {
            inResourceType = true
        } else if inResponse && inResourceType && name == "collection" {
            currentIsCollection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = Self.localName(elementName)
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inResponse {
            switch name {
            case "href":
                if currentHref.isEmpty {
                    currentHref = trimmed
                }
            case "resourcetype":
                inResourceType = false
            case "getcontentlength":
                currentSize = Int64(trimmed) ?? 0
            case "getlastmodified":
                currentModifiedAt = rfc1123Formatter.date(from: trimmed)
                    ?? isoFormatter.date(from: trimmed)
                    ?? Date()
            case "getetag":
                currentETag = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            case "response":
                if !currentHref.isEmpty {
                    let rawPath: String
                    if let parsedURL = URL(string: currentHref) {
                        rawPath = parsedURL.path
                    } else {
                        rawPath = currentHref.removingPercentEncoding ?? currentHref
                    }
                    let isCol = currentIsCollection || currentHref.hasSuffix("/")
                    items.append(
                        WebDAVParsedItem(
                            decodedPath: rawPath,
                            isCollection: isCol,
                            size: currentSize,
                            modifiedAt: currentModifiedAt,
                            etag: currentETag
                        )
                    )
                }
                inResponse = false
            default:
                break
            }
        }
        currentText = ""
    }
}
