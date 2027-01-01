import CommonCrypto
import CryptoKit
import Foundation

/// Errors thrown during vault encryption, decryption, key derivation, or lifecycle transitions.
public enum VaultEncryptionError: LocalizedError, Sendable, Equatable {
    case passphraseTooShort(minimumLength: Int)
    case invalidPassphrase
    case invalidRecoveryKey
    case vaultLocked
    case vaultAlreadyEncrypted
    case vaultNotEncrypted
    case invalidCiphertext(String)
    case keyDerivationFailed
    case manifestCorrupted(String)
    case keychainError(String)
    case biometricAuthFailed(String)

    public var errorDescription: String? {
        switch self {
        case .passphraseTooShort(let min):
            return "Passphrase must be at least \(min) characters long."
        case .invalidPassphrase:
            return "Incorrect vault passphrase."
        case .invalidRecoveryKey:
            return "Invalid recovery key. Please check the key and try again."
        case .vaultLocked:
            return "This vault is locked. Unlock it before accessing notes or files."
        case .vaultAlreadyEncrypted:
            return "Vault encryption is already enabled."
        case .vaultNotEncrypted:
            return "Vault encryption is not enabled."
        case .invalidCiphertext(let detail):
            return "Unable to decrypt vault file: \(detail)"
        case .keyDerivationFailed:
            return "Failed to derive encryption key."
        case .manifestCorrupted(let detail):
            return "Vault encryption manifest is corrupted: \(detail)"
        case .keychainError(let detail):
            return "Keychain error: \(detail)"
        case .biometricAuthFailed(let detail):
            return "Authentication failed: \(detail)"
        }
    }
}

/// Persisted in plaintext at `.biseo/encryption.json` so Biseo can detect and unlock an encrypted vault.
/// Contains only salts and AES-256-GCM wrapped copies of the random 256-bit vault master key — never plaintext keys.
public struct VaultEncryptionManifest: Codable, Sendable, Equatable {
    public static let currentFormatVersion = 1
    public static let defaultKDFIterations = 600_000
    public static let minimumPassphraseLength = 8

    public var formatVersion: Int
    public var vaultID: String
    public var cipher: String
    public var kdf: String
    public var kdfIterations: Int
    public var passphraseSaltBase64: String
    public var wrappedMasterKeyByPassphraseBase64: String
    public var recoverySaltBase64: String
    public var wrappedMasterKeyByRecoveryBase64: String
    public var keychainUnlockEnabled: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        formatVersion: Int = VaultEncryptionManifest.currentFormatVersion,
        vaultID: String = UUID().uuidString,
        cipher: String = "AES-256-GCM",
        kdf: String = "PBKDF2-HMAC-SHA256",
        kdfIterations: Int = VaultEncryptionManifest.defaultKDFIterations,
        passphraseSaltBase64: String,
        wrappedMasterKeyByPassphraseBase64: String,
        recoverySaltBase64: String,
        wrappedMasterKeyByRecoveryBase64: String,
        keychainUnlockEnabled: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.formatVersion = formatVersion
        self.vaultID = vaultID
        self.cipher = cipher
        self.kdf = kdf
        self.kdfIterations = kdfIterations
        self.passphraseSaltBase64 = passphraseSaltBase64
        self.wrappedMasterKeyByPassphraseBase64 = wrappedMasterKeyByPassphraseBase64
        self.recoverySaltBase64 = recoverySaltBase64
        self.wrappedMasterKeyByRecoveryBase64 = wrappedMasterKeyByRecoveryBase64
        self.keychainUnlockEnabled = keychainUnlockEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Wrapper for an in-memory 256-bit vault master key.
public struct VaultMasterKey: Sendable, Equatable {
    public let rawBytes: Data

    public init(rawBytes: Data) throws {
        guard rawBytes.count == 32 else {
            throw VaultEncryptionError.invalidCiphertext("Master key must be 32 bytes.")
        }
        self.rawBytes = rawBytes
    }

    public static func generate() -> VaultMasterKey {
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        return try! VaultMasterKey(rawBytes: bytes)
    }

    public var symmetricKey: SymmetricKey {
        SymmetricKey(data: rawBytes)
    }
}

/// Pure cryptographic primitives for Biseo's per-file AES-256-GCM vault encryption.
public enum VaultCrypto {
    /// 8-byte file magic prefix + 1-byte version (`0x01`) = 9-byte header.
    public static let fileMagic = Data("BISEOENC".utf8)
    public static let fileFormatVersion: UInt8 = 0x01
    /// 9-byte header + 12-byte GCM nonce + 16-byte GCM tag = 37 bytes per encrypted file.
    public static let fileEnvelopeOverhead = 9 + 12 + 16

    private static let crockfordAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    // MARK: - Random & KDF

    public static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status == errSecSuccess {
            return Data(bytes)
        }
        // Fallback to SystemRandomNumberGenerator if SecRandomCopyBytes is ever unavailable
        var rng = SystemRandomNumberGenerator()
        for i in 0..<count {
            bytes[i] = UInt8.random(in: 0...255, using: &rng)
        }
        return Data(bytes)
    }

    /// Derives a 256-bit key using PBKDF2-HMAC-SHA256 via CommonCrypto.
    public static func deriveKey(
        secret: String,
        salt: Data,
        iterations: Int
    ) throws -> SymmetricKey {
        guard iterations > 0, !salt.isEmpty else {
            throw VaultEncryptionError.keyDerivationFailed
        }
        let secretData = Data(secret.utf8)
        var derived = [UInt8](repeating: 0, count: 32)

        let status: CCCryptorStatus = secretData.withUnsafeBytes { secretPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    secretPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                    secretData.count,
                    saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived,
                    derived.count
                )
            }
        }

        guard status == kCCSuccess else {
            throw VaultEncryptionError.keyDerivationFailed
        }
        return SymmetricKey(data: Data(derived))
    }

    // MARK: - Recovery Key Generation & Normalization

    /// Generates a 160-bit recovery key formatted as 8 groups of 4 Crockford Base32 characters
    /// (e.g. `ABCD-EFGH-JKLM-NPQR-STVW-XYZ2-3456-789A`).
    public static func generateRecoveryKey() -> String {
        let bytes = randomBytes(count: 20) // 160 bits -> 32 base32 chars
        var encoded = ""
        encoded.reserveCapacity(32)

        var buffer: UInt32 = 0
        var bitsInBuffer = 0

        for byte in bytes {
            buffer = (buffer << 8) | UInt32(byte)
            bitsInBuffer += 8
            while bitsInBuffer >= 5 {
                bitsInBuffer -= 5
                let index = Int((buffer >> bitsInBuffer) & 0x1F)
                encoded.append(crockfordAlphabet[index])
            }
        }

        var groups: [String] = []
        var idx = encoded.startIndex
        while idx < encoded.endIndex {
            let next = encoded.index(idx, offsetBy: 4, limitedBy: encoded.endIndex) ?? encoded.endIndex
            groups.append(String(encoded[idx..<next]))
            idx = next
        }
        return groups.joined(separator: "-")
    }

    /// Normalizes a user-entered recovery key (case-insensitive, strips dashes/spaces, maps Crockford lookalikes).
    public static func normalizeRecoveryKey(_ input: String) -> String {
        let upper = input.uppercased()
        var cleaned = ""
        for scalar in upper.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "-" {
                continue
            }
            switch scalar {
            case "O": cleaned.append("0")
            case "I", "L": cleaned.append("1")
            default: cleaned.append(Character(scalar))
            }
        }
        return cleaned
    }

    // MARK: - Manifest Creation & Key Wrapping

    public static func createManifest(
        passphrase: String,
        masterKey: VaultMasterKey = .generate(),
        vaultID: String = UUID().uuidString,
        kdfIterations: Int = VaultEncryptionManifest.defaultKDFIterations,
        keychainUnlockEnabled: Bool = false
    ) throws -> (manifest: VaultEncryptionManifest, masterKey: VaultMasterKey, recoveryKey: String) {
        guard passphrase.count >= VaultEncryptionManifest.minimumPassphraseLength else {
            throw VaultEncryptionError.passphraseTooShort(minimumLength: VaultEncryptionManifest.minimumPassphraseLength)
        }

        let recoveryKey = generateRecoveryKey()
        let passphraseSalt = randomBytes(count: 32)
        let recoverySalt = randomBytes(count: 32)

        let passphraseKEK = try deriveKey(secret: passphrase, salt: passphraseSalt, iterations: kdfIterations)
        let recoveryKEK = try deriveKey(
            secret: normalizeRecoveryKey(recoveryKey),
            salt: recoverySalt,
            iterations: kdfIterations
        )

        let wrappedPassphrase = try wrapMasterKey(
            masterKey,
            using: passphraseKEK,
            aad: Data("biseo:mk:passphrase:\(vaultID)".utf8)
        )
        let wrappedRecovery = try wrapMasterKey(
            masterKey,
            using: recoveryKEK,
            aad: Data("biseo:mk:recovery:\(vaultID)".utf8)
        )

        let now = Date()
        let manifest = VaultEncryptionManifest(
            vaultID: vaultID,
            kdfIterations: kdfIterations,
            passphraseSaltBase64: passphraseSalt.base64EncodedString(),
            wrappedMasterKeyByPassphraseBase64: wrappedPassphrase.base64EncodedString(),
            recoverySaltBase64: recoverySalt.base64EncodedString(),
            wrappedMasterKeyByRecoveryBase64: wrappedRecovery.base64EncodedString(),
            keychainUnlockEnabled: keychainUnlockEnabled,
            createdAt: now,
            updatedAt: now
        )
        return (manifest, masterKey, recoveryKey)
    }

    public static func unwrapMasterKey(
        from manifest: VaultEncryptionManifest,
        passphrase: String
    ) throws -> VaultMasterKey {
        guard let salt = Data(base64Encoded: manifest.passphraseSaltBase64),
              let wrapped = Data(base64Encoded: manifest.wrappedMasterKeyByPassphraseBase64) else {
            throw VaultEncryptionError.manifestCorrupted("Missing or invalid passphrase wrapping fields.")
        }
        let kek = try deriveKey(secret: passphrase, salt: salt, iterations: manifest.kdfIterations)
        do {
            return try unwrapMasterKey(
                wrapped,
                using: kek,
                aad: Data("biseo:mk:passphrase:\(manifest.vaultID)".utf8)
            )
        } catch {
            throw VaultEncryptionError.invalidPassphrase
        }
    }

    public static func unwrapMasterKey(
        from manifest: VaultEncryptionManifest,
        recoveryKey: String
    ) throws -> VaultMasterKey {
        guard let salt = Data(base64Encoded: manifest.recoverySaltBase64),
              let wrapped = Data(base64Encoded: manifest.wrappedMasterKeyByRecoveryBase64) else {
            throw VaultEncryptionError.manifestCorrupted("Missing or invalid recovery wrapping fields.")
        }
        let normalized = normalizeRecoveryKey(recoveryKey)
        guard !normalized.isEmpty else {
            throw VaultEncryptionError.invalidRecoveryKey
        }
        let kek = try deriveKey(secret: normalized, salt: salt, iterations: manifest.kdfIterations)
        do {
            return try unwrapMasterKey(
                wrapped,
                using: kek,
                aad: Data("biseo:mk:recovery:\(manifest.vaultID)".utf8)
            )
        } catch {
            throw VaultEncryptionError.invalidRecoveryKey
        }
    }

    public static func rewrapPassphrase(
        in manifest: VaultEncryptionManifest,
        masterKey: VaultMasterKey,
        newPassphrase: String
    ) throws -> VaultEncryptionManifest {
        guard newPassphrase.count >= VaultEncryptionManifest.minimumPassphraseLength else {
            throw VaultEncryptionError.passphraseTooShort(minimumLength: VaultEncryptionManifest.minimumPassphraseLength)
        }
        let newSalt = randomBytes(count: 32)
        let newKEK = try deriveKey(secret: newPassphrase, salt: newSalt, iterations: manifest.kdfIterations)
        let wrapped = try wrapMasterKey(
            masterKey,
            using: newKEK,
            aad: Data("biseo:mk:passphrase:\(manifest.vaultID)".utf8)
        )
        var updated = manifest
        updated.passphraseSaltBase64 = newSalt.base64EncodedString()
        updated.wrappedMasterKeyByPassphraseBase64 = wrapped.base64EncodedString()
        updated.updatedAt = Date()
        return updated
    }

    public static func rewrapRecoveryKey(
        in manifest: VaultEncryptionManifest,
        masterKey: VaultMasterKey
    ) throws -> (manifest: VaultEncryptionManifest, recoveryKey: String) {
        let newRecoveryKey = generateRecoveryKey()
        let newSalt = randomBytes(count: 32)
        let newKEK = try deriveKey(
            secret: normalizeRecoveryKey(newRecoveryKey),
            salt: newSalt,
            iterations: manifest.kdfIterations
        )
        let wrapped = try wrapMasterKey(
            masterKey,
            using: newKEK,
            aad: Data("biseo:mk:recovery:\(manifest.vaultID)".utf8)
        )
        var updated = manifest
        updated.recoverySaltBase64 = newSalt.base64EncodedString()
        updated.wrappedMasterKeyByRecoveryBase64 = wrapped.base64EncodedString()
        updated.updatedAt = Date()
        return (updated, newRecoveryKey)
    }

    private static func wrapMasterKey(
        _ masterKey: VaultMasterKey,
        using kek: SymmetricKey,
        aad: Data
    ) throws -> Data {
        let sealed = try AES.GCM.seal(masterKey.rawBytes, using: kek, authenticating: aad)
        guard let combined = sealed.combined else {
            throw VaultEncryptionError.invalidCiphertext("Failed to combine AES-GCM sealed box.")
        }
        return combined
    }

    private static func unwrapMasterKey(
        _ combined: Data,
        using kek: SymmetricKey,
        aad: Data
    ) throws -> VaultMasterKey {
        let box = try AES.GCM.SealedBox(combined: combined)
        let raw = try AES.GCM.open(box, using: kek, authenticating: aad)
        return try VaultMasterKey(rawBytes: raw)
    }

    // MARK: - Per-File Encryption & Decryption

    public static func isEncryptedFileData(_ data: Data) -> Bool {
        guard data.count >= fileEnvelopeOverhead else { return false }
        return data.prefix(fileMagic.count) == fileMagic && data[fileMagic.count] == fileFormatVersion
    }

    public static func encryptFileData(
        _ plaintext: Data,
        using masterKey: VaultMasterKey,
        vaultID: String
    ) throws -> Data {
        let aad = Data("biseo:file:v1:\(vaultID)".utf8)
        let sealed = try AES.GCM.seal(plaintext, using: masterKey.symmetricKey, authenticating: aad)
        guard let combined = sealed.combined else {
            throw VaultEncryptionError.invalidCiphertext("Unable to produce combined AES-GCM payload.")
        }
        var output = Data(capacity: fileMagic.count + 1 + combined.count)
        output.append(fileMagic)
        output.append(fileFormatVersion)
        output.append(combined)
        return output
    }

    public static func decryptFileData(
        _ ciphertext: Data,
        using masterKey: VaultMasterKey,
        vaultID: String
    ) throws -> Data {
        guard ciphertext.count >= fileEnvelopeOverhead else {
            throw VaultEncryptionError.invalidCiphertext("Encrypted payload is truncated.")
        }
        guard ciphertext.prefix(fileMagic.count) == fileMagic else {
            throw VaultEncryptionError.invalidCiphertext("Missing BISEOENC header.")
        }
        let version = ciphertext[fileMagic.count]
        guard version == fileFormatVersion else {
            throw VaultEncryptionError.invalidCiphertext("Unsupported encryption format version \(version).")
        }

        let combined = ciphertext.dropFirst(fileMagic.count + 1)
        let aad = Data("biseo:file:v1:\(vaultID)".utf8)
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: masterKey.symmetricKey, authenticating: aad)
        } catch {
            throw VaultEncryptionError.invalidCiphertext("Authentication failed or key mismatch.")
        }
    }
}
