import Foundation

/// Three-way file synchronization engine between a local Biseo vault directory and any `CloudSyncProvider`.
///
/// Operates on raw bytes on disk so both plain Markdown vaults and AES-256-GCM encrypted vaults sync
/// seamlessly (encrypted vaults sync ciphertext end-to-end without ever exposing plaintext to the provider).
public final class CloudSyncEngine: Sendable {
    public let vaultRootURL: URL
    public let provider: any CloudSyncProvider

    public init(vaultRootURL: URL, provider: any CloudSyncProvider) {
        self.vaultRootURL = vaultRootURL.standardizedFileURL
        self.provider = provider
    }

    private struct LocalSnapshot {
        let relativePath: String
        let data: Data
        let sha256: String
        let modifiedAt: Date
        let size: Int64
    }

    /// Executes a two-way synchronization pass using the configured conflict resolution policy.
    public func sync(
        conflictPolicy: CloudSyncConflictPolicy = .keepBoth,
        now: Date = Date()
    ) async throws -> CloudSyncReport {
        try FileManager.default.createDirectory(at: vaultRootURL, withIntermediateDirectories: true)

        var state = loadState()
        let localSnapshots = try scanLocalVault()
        let remoteEntries = try await provider.listFiles()

        var localMap: [String: LocalSnapshot] = [:]
        for snap in localSnapshots {
            localMap[snap.relativePath] = snap
        }

        var remoteMap: [String: CloudSyncRemoteEntry] = [:]
        for entry in remoteEntries {
            guard !CloudSyncPathValidator.isExcludedFromSync(entry.relativePath) else { continue }
            guard let validated = try? CloudSyncPathValidator.normalizeAndValidate(entry.relativePath) else { continue }
            remoteMap[validated] = entry
        }

        let allPaths = Set(localMap.keys)
            .union(remoteMap.keys)
            .union(state.entries.keys)
            .sorted()

        var nextEntries = state.entries
        var uploaded: [String] = []
        var downloaded: [String] = []
        var deletedLocal: [String] = []
        var deletedRemote: [String] = []
        var conflicts: [String] = []
        var unchangedCount = 0

        for path in allPaths {
            if CloudSyncPathValidator.isExcludedFromSync(path) {
                nextEntries.removeValue(forKey: path)
                continue
            }

            let local = localMap[path]
            let remote = remoteMap[path]
            let baseline = state.entries[path]

            switch (local, remote) {
            case (.some(let localSnap), .none):
                if let baseline {
                    if localSnap.sha256 == baseline.localSHA256 {
                        // Deleted remotely and unchanged locally -> delete local copy.
                        try deleteLocalFile(relativePath: path)
                        nextEntries.removeValue(forKey: path)
                        deletedLocal.append(path)
                    } else {
                        // Modified locally while deleted remotely -> keep local edits and re-upload.
                        let uploadedMeta = try await provider.uploadFile(localSnap.data, relativePath: path)
                        nextEntries[path] = makeRecord(path: path, local: localSnap, remote: uploadedMeta, fallbackDate: now)
                        uploaded.append(path)
                    }
                } else {
                    // Brand-new local file -> upload.
                    let uploadedMeta = try await provider.uploadFile(localSnap.data, relativePath: path)
                    nextEntries[path] = makeRecord(path: path, local: localSnap, remote: uploadedMeta, fallbackDate: now)
                    uploaded.append(path)
                }

            case (.none, .some(let remoteEntry)):
                if let baseline {
                    if !isRemoteChanged(remoteEntry, comparedTo: baseline) {
                        // Deleted locally and unchanged remotely -> delete remote copy.
                        try await provider.deleteFile(relativePath: path)
                        nextEntries.removeValue(forKey: path)
                        deletedRemote.append(path)
                    } else {
                        // Modified remotely while deleted locally -> preserve remote edits.
                        let data = try await provider.downloadFile(relativePath: path)
                        let writtenModDate = try writeLocalFile(data, relativePath: path)
                        let sha = CloudSyncPathValidator.sha256Hex(data)
                        nextEntries[path] = CloudSyncFileRecord(
                            relativePath: path,
                            localSHA256: sha,
                            remoteETag: remoteEntry.etag,
                            localModifiedAt: writtenModDate,
                            remoteModifiedAt: remoteEntry.modifiedAt,
                            size: Int64(data.count)
                        )
                        downloaded.append(path)
                    }
                } else {
                    // Brand-new remote file -> download.
                    let data = try await provider.downloadFile(relativePath: path)
                    let writtenModDate = try writeLocalFile(data, relativePath: path)
                    let sha = CloudSyncPathValidator.sha256Hex(data)
                    nextEntries[path] = CloudSyncFileRecord(
                        relativePath: path,
                        localSHA256: sha,
                        remoteETag: remoteEntry.etag,
                        localModifiedAt: writtenModDate,
                        remoteModifiedAt: remoteEntry.modifiedAt,
                        size: Int64(data.count)
                    )
                    downloaded.append(path)
                }

            case (.none, .none):
                nextEntries.removeValue(forKey: path)

            case (.some(let localSnap), .some(let remoteEntry)):
                let localChanged = baseline == nil || localSnap.sha256 != baseline?.localSHA256
                let remoteChanged = baseline == nil || isRemoteChanged(remoteEntry, comparedTo: baseline!)

                if !localChanged && !remoteChanged {
                    unchangedCount += 1
                    continue
                }

                if localChanged && !remoteChanged {
                    let uploadedMeta = try await provider.uploadFile(localSnap.data, relativePath: path)
                    nextEntries[path] = makeRecord(path: path, local: localSnap, remote: uploadedMeta, fallbackDate: now)
                    uploaded.append(path)
                    continue
                }

                if !localChanged && remoteChanged {
                    let remoteData = try await provider.downloadFile(relativePath: path)
                    let remoteSHA = CloudSyncPathValidator.sha256Hex(remoteData)
                    if remoteSHA == localSnap.sha256 {
                        // Content is already identical; refresh baseline.
                        nextEntries[path] = CloudSyncFileRecord(
                            relativePath: path,
                            localSHA256: localSnap.sha256,
                            remoteETag: remoteEntry.etag,
                            localModifiedAt: localSnap.modifiedAt,
                            remoteModifiedAt: remoteEntry.modifiedAt,
                            size: localSnap.size
                        )
                        unchangedCount += 1
                    } else {
                        let writtenModDate = try writeLocalFile(remoteData, relativePath: path)
                        nextEntries[path] = CloudSyncFileRecord(
                            relativePath: path,
                            localSHA256: remoteSHA,
                            remoteETag: remoteEntry.etag,
                            localModifiedAt: writtenModDate,
                            remoteModifiedAt: remoteEntry.modifiedAt,
                            size: Int64(remoteData.count)
                        )
                        downloaded.append(path)
                    }
                    continue
                }

                // Both local and remote changed (or initial sync with file on both sides).
                let remoteData = try await provider.downloadFile(relativePath: path)
                let remoteSHA = CloudSyncPathValidator.sha256Hex(remoteData)

                if remoteSHA == localSnap.sha256 {
                    nextEntries[path] = CloudSyncFileRecord(
                        relativePath: path,
                        localSHA256: localSnap.sha256,
                        remoteETag: remoteEntry.etag,
                        localModifiedAt: localSnap.modifiedAt,
                        remoteModifiedAt: remoteEntry.modifiedAt,
                        size: localSnap.size
                    )
                    unchangedCount += 1
                    continue
                }

                // Genuine content conflict — resolve according to policy.
                let isMetadataSystemFile = path.hasPrefix(VaultPaths.metadataDirectory + "/")
                let effectivePolicy: CloudSyncConflictPolicy =
                    (conflictPolicy == .keepBoth && isMetadataSystemFile) ? .preferNewest : conflictPolicy

                switch effectivePolicy {
                case .keepBoth:
                    // Preserve remote version as a sibling conflict copy, keep local at original path,
                    // and push both to remote so every device sees the conflict copy.
                    let conflictPath = makeUniqueConflictPath(for: path, timestamp: now, existingPaths: Set(nextEntries.keys).union(localMap.keys).union(remoteMap.keys))
                    let conflictModDate = try writeLocalFile(remoteData, relativePath: conflictPath)
                    let conflictRemoteMeta = try await provider.uploadFile(remoteData, relativePath: conflictPath)
                    nextEntries[conflictPath] = CloudSyncFileRecord(
                        relativePath: conflictPath,
                        localSHA256: remoteSHA,
                        remoteETag: conflictRemoteMeta?.etag,
                        localModifiedAt: conflictModDate,
                        remoteModifiedAt: conflictRemoteMeta?.modifiedAt ?? now,
                        size: Int64(remoteData.count)
                    )

                    let uploadedMeta = try await provider.uploadFile(localSnap.data, relativePath: path)
                    nextEntries[path] = makeRecord(path: path, local: localSnap, remote: uploadedMeta, fallbackDate: now)
                    uploaded.append(path)
                    conflicts.append(path)

                case .preferNewest:
                    if localSnap.modifiedAt >= remoteEntry.modifiedAt {
                        let uploadedMeta = try await provider.uploadFile(localSnap.data, relativePath: path)
                        nextEntries[path] = makeRecord(path: path, local: localSnap, remote: uploadedMeta, fallbackDate: now)
                        uploaded.append(path)
                    } else {
                        let writtenModDate = try writeLocalFile(remoteData, relativePath: path)
                        nextEntries[path] = CloudSyncFileRecord(
                            relativePath: path,
                            localSHA256: remoteSHA,
                            remoteETag: remoteEntry.etag,
                            localModifiedAt: writtenModDate,
                            remoteModifiedAt: remoteEntry.modifiedAt,
                            size: Int64(remoteData.count)
                        )
                        downloaded.append(path)
                    }
                    conflicts.append(path)

                case .preferLocal:
                    let uploadedMeta = try await provider.uploadFile(localSnap.data, relativePath: path)
                    nextEntries[path] = makeRecord(path: path, local: localSnap, remote: uploadedMeta, fallbackDate: now)
                    uploaded.append(path)
                    conflicts.append(path)

                case .preferRemote:
                    let writtenModDate = try writeLocalFile(remoteData, relativePath: path)
                    nextEntries[path] = CloudSyncFileRecord(
                        relativePath: path,
                        localSHA256: remoteSHA,
                        remoteETag: remoteEntry.etag,
                        localModifiedAt: writtenModDate,
                        remoteModifiedAt: remoteEntry.modifiedAt,
                        size: Int64(remoteData.count)
                    )
                    downloaded.append(path)
                    conflicts.append(path)
                }
            }
        }

        state.entries = nextEntries
        state.lastSyncAt = now
        saveState(state)

        return CloudSyncReport(
            uploaded: uploaded,
            downloaded: downloaded,
            deletedLocal: deletedLocal,
            deletedRemote: deletedRemote,
            conflicts: conflicts,
            unchangedCount: unchangedCount,
            syncedAt: now
        )
    }

    // MARK: - Baseline State Persistence

    public func loadState() -> CloudSyncState {
        let stateURL = vaultRootURL.appendingPathComponent(CloudSyncState.relativePath)
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(CloudSyncState.self, from: data) else {
            return CloudSyncState()
        }
        return decoded
    }

    public func saveState(_ state: CloudSyncState) {
        let stateURL = vaultRootURL.appendingPathComponent(CloudSyncState.relativePath)
        let parent = stateURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    public func clearState() {
        let stateURL = vaultRootURL.appendingPathComponent(CloudSyncState.relativePath)
        try? FileManager.default.removeItem(at: stateURL)
    }

    // MARK: - Local Filesystem Helpers

    private func validatedLocalURL(forRelativePath relativePath: String) throws -> URL {
        let normalized = try CloudSyncPathValidator.normalizeAndValidate(relativePath)
        let candidate = vaultRootURL.appendingPathComponent(normalized).standardizedFileURL
        let rootPrefix = vaultRootURL.path.hasSuffix("/") ? vaultRootURL.path : vaultRootURL.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else {
            throw CloudSyncError.invalidRelativePath(relativePath)
        }
        return candidate
    }

    private func scanLocalVault() throws -> [LocalSnapshot] {
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: vaultRootURL,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }

        let rootPrefix = vaultRootURL.path.hasSuffix("/") ? vaultRootURL.path : vaultRootURL.path + "/"
        var snapshots: [LocalSnapshot] = []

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

            let data = try Data(contentsOf: std)
            snapshots.append(
                LocalSnapshot(
                    relativePath: validated,
                    data: data,
                    sha256: CloudSyncPathValidator.sha256Hex(data),
                    modifiedAt: values?.contentModificationDate ?? Date(),
                    size: Int64(data.count)
                )
            )
        }

        return snapshots.sorted { $0.relativePath < $1.relativePath }
    }

    private func writeLocalFile(_ data: Data, relativePath: String) throws -> Date {
        let url = try validatedLocalURL(forRelativePath: relativePath)
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate ?? Date()
    }

    private func deleteLocalFile(relativePath: String) throws {
        let url = try validatedLocalURL(forRelativePath: relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Comparison & Conflict Naming Helpers

    private func isRemoteChanged(_ remote: CloudSyncRemoteEntry, comparedTo baseline: CloudSyncFileRecord) -> Bool {
        if let remoteETag = remote.etag, !remoteETag.isEmpty,
           let baseETag = baseline.remoteETag, !baseETag.isEmpty {
            return remoteETag != baseETag
        }
        if remote.size != baseline.size {
            return true
        }
        // Allow 2-second timestamp granularity tolerance across filesystems/HTTP date headers.
        return abs(remote.modifiedAt.timeIntervalSince(baseline.remoteModifiedAt)) > 2.0
    }

    private func makeRecord(
        path: String,
        local: LocalSnapshot,
        remote: CloudSyncRemoteEntry?,
        fallbackDate: Date
    ) -> CloudSyncFileRecord {
        CloudSyncFileRecord(
            relativePath: path,
            localSHA256: local.sha256,
            remoteETag: remote?.etag,
            localModifiedAt: local.modifiedAt,
            remoteModifiedAt: remote?.modifiedAt ?? fallbackDate,
            size: local.size
        )
    }

    private func makeUniqueConflictPath(
        for relativePath: String,
        timestamp: Date,
        existingPaths: Set<String>
    ) -> String {
        let nsPath = relativePath as NSString
        let dir = nsPath.deletingLastPathComponent
        let fileName = nsPath.lastPathComponent
        let ext = (fileName as NSString).pathExtension
        let stem = (fileName as NSString).deletingPathExtension

        let stamp = Self.conflictDateFormatter.string(from: timestamp)
        var attempt = 0
        while true {
            let suffix = attempt == 0 ? " (Conflict \(stamp))" : " (Conflict \(stamp) \(attempt + 1))"
            let candidateName = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidatePath = dir.isEmpty ? candidateName : "\(dir)/\(candidateName)"
            if !existingPaths.contains(candidatePath) {
                return candidatePath
            }
            attempt += 1
        }
    }

    private static let conflictDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f
    }()
}
