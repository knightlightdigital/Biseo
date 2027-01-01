import AppKit
import BiseoCore
import Foundation
import Testing

@Suite("Vault Encryption Tests")
struct VaultEncryptionTests {
    private let fastIterations = 5_000

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-enc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("VaultCrypto encrypts, decrypts, and rejects wrong keys, wrong vaultID, or tampered ciphertext")
    func vaultCryptoRoundTripAndTamperDetection() throws {
        let key1 = VaultMasterKey.generate()
        let key2 = VaultMasterKey.generate()
        let vaultID = UUID().uuidString
        let plaintext = Data("Top secret Markdown note content 🔐".utf8)

        let ciphertext = try VaultCrypto.encryptFileData(plaintext, using: key1, vaultID: vaultID)
        #expect(VaultCrypto.isEncryptedFileData(ciphertext))
        #expect(ciphertext.prefix(8) == Data("BISEOENC".utf8))
        #expect(String(data: ciphertext, encoding: .utf8) == nil)

        let decrypted = try VaultCrypto.decryptFileData(ciphertext, using: key1, vaultID: vaultID)
        #expect(decrypted == plaintext)

        // Wrong key must fail
        #expect(throws: VaultEncryptionError.self) {
            _ = try VaultCrypto.decryptFileData(ciphertext, using: key2, vaultID: vaultID)
        }

        // Wrong vault ID (AAD mismatch) must fail
        #expect(throws: VaultEncryptionError.self) {
            _ = try VaultCrypto.decryptFileData(ciphertext, using: key1, vaultID: UUID().uuidString)
        }

        // Tampered byte must fail GCM authentication
        var tampered = ciphertext
        tampered[tampered.count - 1] ^= 0xFF
        #expect(throws: VaultEncryptionError.self) {
            _ = try VaultCrypto.decryptFileData(tampered, using: key1, vaultID: vaultID)
        }
    }

    @Test("Recovery key generation formats 8 groups of 4 Crockford Base32 chars and normalizes input")
    func recoveryKeyFormattingAndNormalization() {
        let key = VaultCrypto.generateRecoveryKey()
        let groups = key.split(separator: "-")
        #expect(groups.count == 8)
        for group in groups {
            #expect(group.count == 4)
        }

        let lowerWithSpaces = key.lowercased().replacingOccurrences(of: "-", with: " ")
        #expect(VaultCrypto.normalizeRecoveryKey(lowerWithSpaces) == VaultCrypto.normalizeRecoveryKey(key))
        #expect(VaultCrypto.normalizeRecoveryKey("o-i-l") == "011")
    }

    @Test("EncryptedVaultFileSystem transparently encrypts on disk and materializes/purges readable temp files")
    func encryptedFileSystemRoundTripAndTempPurge() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let localFS = LocalVaultFileSystem(rootURL: dir)
        let key = VaultMasterKey.generate()
        let vaultID = UUID().uuidString
        let encFS = EncryptedVaultFileSystem(underlying: localFS, masterKey: key, vaultID: vaultID)

        let secretText = "# Private Journal\n\nSensitive entry."
        try encFS.writeString(secretText, relativePath: "Journal/Day 1.md")

        // Verify disk contents are encrypted and do not contain plaintext
        let rawOnDisk = try localFS.readData(relativePath: "Journal/Day 1.md")
        #expect(VaultCrypto.isEncryptedFileData(rawOnDisk))
        #expect(rawOnDisk.range(of: Data("Sensitive entry".utf8)) == nil)

        // Verify transparent read through EncryptedVaultFileSystem
        let readBack = try encFS.readString(relativePath: "Journal/Day 1.md")
        #expect(readBack == secretText)

        // Verify external file copy encrypts contents
        let extFile = dir.appendingPathComponent("external.txt")
        try Data("External attachment secret".utf8).write(to: extFile)
        try encFS.copyExternalFile(from: extFile, toRelativePath: "files/doc.txt")
        let rawStored = try localFS.readData(relativePath: "files/doc.txt")
        #expect(VaultCrypto.isEncryptedFileData(rawStored))
        #expect(try encFS.readString(relativePath: "files/doc.txt") == "External attachment secret")

        // Verify readableFileURL materializes decrypted temp file and purgeTemporaryFiles deletes it
        let readableURL = encFS.readableFileURL(forRelativePath: "files/doc.txt")
        #expect(readableURL != encFS.resolvedURL(forRelativePath: "files/doc.txt"))
        #expect(try String(contentsOf: readableURL, encoding: .utf8) == "External attachment secret")

        encFS.purgeTemporaryFiles()
        #expect(!FileManager.default.fileExists(atPath: readableURL.path))
    }

    @Test("VaultStore full encryption lifecycle: enable, lock, unlock (passphrase, recovery, Keychain), rotate, disable")
    @MainActor
    func vaultStoreFullEncryptionLifecycle() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let keyStorage = InMemoryVaultKeyStorage()
        let store = VaultStore(
            vaultURL: dir,
            seedSampleContentIfEmpty: false,
            keyStorage: keyStorage,
            kdfIterations: fastIterations
        )

        // Create note, task, stored file, and image attachment before enabling encryption
        let created = store.createNote(title: "Secret Plan", inFolder: "Work", tags: ["confidential"], initialBody: "# Secret Plan\n\n- [ ] Launch encrypted vault #security\n")
        #expect(created != nil)
        store.setNotePinned(true, at: "Work/Secret Plan.md")

        let externalFile = dir.appendingPathComponent("receipt.txt")
        try Data("Receipt #42".utf8).write(to: externalFile)
        store.importStoredFiles(from: [externalFile], tags: ["finance"])
        try FileManager.default.removeItem(at: externalFile)

        // Short passphrase rejected
        #expect(throws: VaultEncryptionError.passphraseTooShort(minimumLength: 8)) {
            _ = try store.enableEncryption(passphrase: "short", saveToKeychain: false)
        }

        // Enable encryption with Keychain enabled
        let recoveryKey = try store.enableEncryption(passphrase: "correct-horse-battery", saveToKeychain: true)
        #expect(store.isEncrypted == true)
        #expect(store.isLocked == false)
        #expect(store.canUnlockWithKeychain == true)
        #expect(store.notes.count == 1)
        #expect(store.storedFiles.count == 1)

        // Verify note, stored file, and metadata are encrypted on disk, while encryption.json is plaintext
        let localFS = LocalVaultFileSystem(rootURL: dir)
        #expect(VaultCrypto.isEncryptedFileData(try localFS.readData(relativePath: "Work/Secret Plan.md")))
        #expect(VaultCrypto.isEncryptedFileData(try localFS.readData(relativePath: "files/receipt.txt")))
        #expect(VaultCrypto.isEncryptedFileData(try localFS.readData(relativePath: VaultPaths.metadataFile)))
        #expect(localFS.fileExists(relativePath: VaultPaths.encryptionManifestFile))

        // Lock vault and confirm in-memory data is cleared
        store.lockVault()
        #expect(store.isLocked == true)
        #expect(store.notes.isEmpty)
        #expect(store.storedFiles.isEmpty)

        // Reopen a brand new VaultStore pointing at the same directory — must start locked
        let reopened = VaultStore(
            vaultURL: dir,
            seedSampleContentIfEmpty: true,
            keyStorage: keyStorage,
            kdfIterations: fastIterations
        )
        #expect(reopened.isEncrypted == true)
        #expect(reopened.isLocked == true)
        #expect(reopened.notes.isEmpty)
        #expect(reopened.canUnlockWithKeychain == true)

        // Wrong passphrase fails
        #expect(throws: VaultEncryptionError.invalidPassphrase) {
            try reopened.unlock(passphrase: "wrong-passphrase")
        }

        // Unlock with passphrase succeeds and restores notes, pins, tasks, and stored files
        try reopened.unlock(passphrase: "correct-horse-battery")
        #expect(reopened.isLocked == false)
        #expect(reopened.notes.count == 1)
        #expect(reopened.notes.first?.title == "Secret Plan")
        #expect(reopened.isNotePinned("Work/Secret Plan.md") == true)
        #expect(reopened.allTasks.count == 1)
        #expect(reopened.storedFiles.first?.tags == ["finance"])

        // Lock and unlock with recovery key
        reopened.lockVault()
        try reopened.unlock(recoveryKey: recoveryKey.lowercased())
        #expect(reopened.isLocked == false)
        #expect(reopened.notes.count == 1)

        // Lock and unlock with Keychain
        reopened.lockVault()
        try await reopened.unlockWithKeychain(authenticateBiometrics: true)
        #expect(reopened.isLocked == false)
        #expect(reopened.notes.count == 1)

        // Change passphrase: old passphrase stops working, new passphrase works
        try reopened.changePassphrase(currentPassphrase: "correct-horse-battery", newPassphrase: "new-strong-passphrase")
        reopened.lockVault()
        #expect(throws: VaultEncryptionError.invalidPassphrase) {
            try reopened.unlock(passphrase: "correct-horse-battery")
        }
        try reopened.unlock(passphrase: "new-strong-passphrase")
        #expect(reopened.notes.count == 1)

        // Regenerate recovery key: old recovery key stops working, new one works
        let newRecoveryKey = try reopened.regenerateRecoveryKey(passphrase: "new-strong-passphrase")
        #expect(newRecoveryKey != recoveryKey)
        reopened.lockVault()
        #expect(throws: VaultEncryptionError.invalidRecoveryKey) {
            try reopened.unlock(recoveryKey: recoveryKey)
        }
        try reopened.unlock(recoveryKey: newRecoveryKey)
        #expect(reopened.notes.count == 1)

        // Disable encryption: files are decrypted back to plaintext on disk and manifest is removed
        try reopened.disableEncryption(passphrase: "new-strong-passphrase")
        #expect(reopened.isEncrypted == false)
        #expect(reopened.isLocked == false)
        #expect(!localFS.fileExists(relativePath: VaultPaths.encryptionManifestFile))
        #expect(!keyStorage.hasMasterKey(forVaultID: reopened.encryptionManifest?.vaultID ?? ""))

        let plainNote = try localFS.readString(relativePath: "Work/Secret Plan.md")
        #expect(plainNote.contains("# Secret Plan"))
        let plainStored = try localFS.readString(relativePath: "files/receipt.txt")
        #expect(plainStored == "Receipt #42")
    }
}
