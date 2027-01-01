import AppKit
import BiseoCore
import SwiftUI

/// Settings section and sheets for enabling, configuring, and managing per-file AES-256-GCM vault encryption.
struct VaultEncryptionSettingsSection: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var showEnableSheet = false
    @State private var showChangePassphraseSheet = false
    @State private var showRegenerateRecoverySheet = false
    @State private var showDisableSheet = false
    @State private var generatedRecoveryKey: String?
    @State private var statusMessage: String?
    @State private var statusIsError = false

    var body: some View {
        Section("Vault Encryption") {
            LabeledContent("Status") {
                if store.isEncrypted {
                    HStack(spacing: 6) {
                        Image(systemName: store.isLocked ? "lock.fill" : "lock.shield.fill")
                            .foregroundStyle(store.isLocked ? .orange : .green)
                        Text(store.isLocked ? "Encrypted (Locked)" : "Encrypted · AES-256-GCM")
                            .fontWeight(.medium)
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.open")
                            .foregroundStyle(.secondary)
                        Text("Unencrypted (Plain Markdown)")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !store.isEncrypted {
                Text("Encrypts every note, attachment, stored file, and vault metadata file on disk with AES-256-GCM while keeping folder structure cloud-sync friendly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    statusMessage = nil
                    showEnableSheet = true
                } label: {
                    Label("Enable Vault Encryption...", systemImage: "lock.shield")
                }
            } else if store.isLocked {
                Text("Unlock your vault in the main window to change encryption settings, update your passphrase, or disable encryption.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Toggle(
                    "Unlock with Touch ID / macOS Keychain",
                    isOn: Binding(
                        get: { store.encryptionManifest?.keychainUnlockEnabled ?? false },
                        set: { enabled in
                            do {
                                try store.setKeychainUnlockEnabled(enabled)
                                statusMessage = enabled
                                    ? "Vault key saved to macOS Keychain."
                                    : "Removed vault key from macOS Keychain."
                                statusIsError = false
                            } catch {
                                statusMessage = error.localizedDescription
                                statusIsError = true
                            }
                        }
                    )
                )

                HStack(spacing: 10) {
                    Button {
                        appState.selectedNotePath = nil
                        appState.selectedStoredFilePath = nil
                        store.lockVault()
                    } label: {
                        Label("Lock Vault", systemImage: "lock")
                    }

                    Button("Change Passphrase...") {
                        statusMessage = nil
                        showChangePassphraseSheet = true
                    }

                    Button("New Recovery Key...") {
                        statusMessage = nil
                        showRegenerateRecoverySheet = true
                    }

                    Spacer()

                    Button("Disable Encryption...", role: .destructive) {
                        statusMessage = nil
                        showDisableSheet = true
                    }
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? .red : .secondary)
            }
        }
        .sheet(isPresented: $showEnableSheet) {
            EnableVaultEncryptionSheet { recoveryKey in
                showEnableSheet = false
                generatedRecoveryKey = recoveryKey
                statusMessage = "Vault encryption enabled."
                statusIsError = false
            }
            .environment(store)
        }
        .sheet(isPresented: $showChangePassphraseSheet) {
            ChangePassphraseSheet {
                showChangePassphraseSheet = false
                statusMessage = "Vault passphrase updated."
                statusIsError = false
            }
            .environment(store)
        }
        .sheet(isPresented: $showRegenerateRecoverySheet) {
            RegenerateRecoveryKeySheet { newKey in
                showRegenerateRecoverySheet = false
                generatedRecoveryKey = newKey
                statusMessage = "Generated a new recovery key."
                statusIsError = false
            }
            .environment(store)
        }
        .sheet(isPresented: $showDisableSheet) {
            DisableVaultEncryptionSheet {
                showDisableSheet = false
                statusMessage = "Vault encryption disabled and files restored to plaintext."
                statusIsError = false
            }
            .environment(store)
        }
        .sheet(
            isPresented: Binding(
                get: { generatedRecoveryKey != nil },
                set: { if !$0 { generatedRecoveryKey = nil } }
            )
        ) {
            if let key = generatedRecoveryKey {
                RecoveryKeyDisplaySheet(recoveryKey: key) {
                    generatedRecoveryKey = nil
                }
            }
        }
    }
}

private struct EnableVaultEncryptionSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let onSuccess: (String) -> Void

    @State private var passphrase = ""
    @State private var confirmPassphrase = ""
    @State private var saveToKeychain = true
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable Vault Encryption")
                        .font(.headline)
                    Text("All notes, attachments, and stored files in this vault will be encrypted with AES-256-GCM.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SecureField("Passphrase (minimum 8 characters)", text: $passphrase)
                    .textFieldStyle(.roundedBorder)
                SecureField("Confirm passphrase", text: $confirmPassphrase)
                    .textFieldStyle(.roundedBorder)
                Toggle("Save key in macOS Keychain for Touch ID unlock", isOn: $saveToKeychain)
                    .font(.callout)
            }

            Text("Important: A recovery key will be generated next. Store it safely — without your passphrase or recovery key, encrypted files cannot be recovered.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isWorking ? "Encrypting..." : "Encrypt Vault") {
                    enableEncryption()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || passphrase.isEmpty || confirmPassphrase.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func enableEncryption() {
        errorMessage = nil
        guard passphrase == confirmPassphrase else {
            errorMessage = "Passphrases do not match."
            return
        }
        guard passphrase.count >= VaultEncryptionManifest.minimumPassphraseLength else {
            errorMessage = VaultEncryptionError.passphraseTooShort(
                minimumLength: VaultEncryptionManifest.minimumPassphraseLength
            ).localizedDescription
            return
        }

        isWorking = true
        do {
            let recoveryKey = try store.enableEncryption(
                passphrase: passphrase,
                saveToKeychain: saveToKeychain
            )
            onSuccess(recoveryKey)
        } catch {
            errorMessage = error.localizedDescription
        }
        isWorking = false
    }
}

private struct RecoveryKeyDisplaySheet: View {
    let recoveryKey: String
    let onDone: () -> Void

    @State private var copied = false
    @State private var confirmedSaved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save Your Recovery Key")
                        .font(.headline)
                    Text("This key can unlock your vault if you forget your passphrase. It is shown only once.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                Text(recoveryKey)
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(recoveryKey, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied to Clipboard" : "Copy Recovery Key", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
            }

            Toggle("I have saved this recovery key in a safe place", isOn: $confirmedSaved)
                .font(.callout)

            HStack {
                Spacer()
                Button("Done") { onDone() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!confirmedSaved)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 470)
    }
}

private struct ChangePassphraseSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let onSuccess: () -> Void

    @State private var currentPassphrase = ""
    @State private var newPassphrase = ""
    @State private var confirmPassphrase = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Change Vault Passphrase")
                .font(.headline)

            SecureField("Current passphrase", text: $currentPassphrase)
                .textFieldStyle(.roundedBorder)
            SecureField("New passphrase (minimum 8 characters)", text: $newPassphrase)
                .textFieldStyle(.roundedBorder)
            SecureField("Confirm new passphrase", text: $confirmPassphrase)
                .textFieldStyle(.roundedBorder)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Update Passphrase") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .disabled(currentPassphrase.isEmpty || newPassphrase.isEmpty || confirmPassphrase.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
    }

    private func submit() {
        errorMessage = nil
        guard newPassphrase == confirmPassphrase else {
            errorMessage = "New passphrases do not match."
            return
        }
        do {
            try store.changePassphrase(currentPassphrase: currentPassphrase, newPassphrase: newPassphrase)
            onSuccess()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RegenerateRecoveryKeySheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let onSuccess: (String) -> Void

    @State private var passphrase = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Generate New Recovery Key")
                .font(.headline)
            Text("Enter your current passphrase to generate a new recovery key. Your previous recovery key will stop working.")
                .font(.caption)
                .foregroundStyle(.secondary)

            SecureField("Current passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Generate Key") {
                    do {
                        let newKey = try store.regenerateRecoveryKey(passphrase: passphrase)
                        onSuccess(newKey)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(passphrase.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
    }
}

private struct DisableVaultEncryptionSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let onSuccess: () -> Void

    @State private var passphrase = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Disable Vault Encryption")
                .font(.headline)
            Text("All notes, attachments, and stored files will be decrypted back to plain files on disk.")
                .font(.caption)
                .foregroundStyle(.secondary)

            SecureField("Current passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isWorking ? "Decrypting..." : "Disable Encryption", role: .destructive) {
                    isWorking = true
                    do {
                        try store.disableEncryption(passphrase: passphrase)
                        onSuccess()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    isWorking = false
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isWorking || passphrase.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 410)
    }
}
