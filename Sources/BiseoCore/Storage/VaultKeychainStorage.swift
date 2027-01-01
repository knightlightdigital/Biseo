import Foundation
import LocalAuthentication
import Security

/// Abstraction for persisting wrapped/unlocked vault master keys in macOS Keychain (or an in-memory store for tests).
public protocol VaultKeyStorage: Sendable {
    func saveMasterKey(_ masterKey: VaultMasterKey, forVaultID vaultID: String) throws
    func loadMasterKey(forVaultID vaultID: String) throws -> VaultMasterKey?
    func deleteMasterKey(forVaultID vaultID: String) throws
    func hasMasterKey(forVaultID vaultID: String) -> Bool
    func authenticateUser(reason: String) async throws
}

/// Default macOS Keychain + LocalAuthentication (Touch ID / system password) storage for vault master keys.
public final class KeychainVaultKeyStorage: VaultKeyStorage, Sendable {
    public static let serviceName = "com.knightlightdigital.biseo.vault-encryption"

    public init() {}

    public func saveMasterKey(_ masterKey: VaultMasterKey, forVaultID vaultID: String) throws {
        try? deleteMasterKey(forVaultID: vaultID)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.serviceName,
            kSecAttrAccount as String: vaultID,
            kSecValueData as String: masterKey.rawBytes,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw VaultEncryptionError.keychainError("Unable to store vault key (OSStatus \(status)).")
        }
    }

    public func loadMasterKey(forVaultID vaultID: String) throws -> VaultMasterKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.serviceName,
            kSecAttrAccount as String: vaultID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw VaultEncryptionError.keychainError("Unable to read vault key (OSStatus \(status)).")
        }
        return try VaultMasterKey(rawBytes: data)
    }

    public func deleteMasterKey(forVaultID vaultID: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.serviceName,
            kSecAttrAccount as String: vaultID
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VaultEncryptionError.keychainError("Unable to delete vault key (OSStatus \(status)).")
        }
    }

    public func hasMasterKey(forVaultID vaultID: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.serviceName,
            kSecAttrAccount as String: vaultID,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return status == errSecSuccess
    }

    public func authenticateUser(reason: String) async throws {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            // If neither biometrics nor passcode is available on this host, allow Keychain read directly.
            return
        }

        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if !success {
                throw VaultEncryptionError.biometricAuthFailed("Authentication was cancelled.")
            }
        } catch let error as VaultEncryptionError {
            throw error
        } catch {
            throw VaultEncryptionError.biometricAuthFailed(error.localizedDescription)
        }
    }
}

/// Thread-safe in-memory key storage for unit tests.
public final class InMemoryVaultKeyStorage: VaultKeyStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: VaultMasterKey] = [:]
    public var shouldFailBiometricAuth: Bool = false

    public init() {}

    public func saveMasterKey(_ masterKey: VaultMasterKey, forVaultID vaultID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[vaultID] = masterKey
    }

    public func loadMasterKey(forVaultID vaultID: String) throws -> VaultMasterKey? {
        lock.lock()
        defer { lock.unlock() }
        return storage[vaultID]
    }

    public func deleteMasterKey(forVaultID vaultID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: vaultID)
    }

    public func hasMasterKey(forVaultID vaultID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[vaultID] != nil
    }

    public func authenticateUser(reason: String) async throws {
        if shouldFailBiometricAuth {
            throw VaultEncryptionError.biometricAuthFailed("Mock authentication failed.")
        }
    }
}
