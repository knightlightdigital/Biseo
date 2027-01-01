import AppKit
import BiseoCore
import SwiftUI

/// Full-window unlock screen shown whenever an encrypted vault is locked.
struct VaultLockView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var passphrase: String = ""
    @State private var recoveryKey: String = ""
    @State private var useRecoveryKey: Bool = false
    @State private var isUnlocking: Bool = false
    @State private var errorMessage: String?

    private var theme: BiseoTheme {
        appState.activeTheme
    }

    var body: some View {
        ZStack {
            theme.background.color
                .ignoresSafeArea()

            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(theme.accent.color.opacity(0.14))
                            .frame(width: 68, height: 68)
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(theme.accent.color)
                    }

                    Text("Vault Locked")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(theme.text.color)

                    Text(store.vaultRootURL.lastPathComponent)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.textSecondary.color)

                    Text(store.vaultRootURL.path)
                        .font(.caption)
                        .foregroundStyle(theme.textMuted.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 380)
                }

                VStack(spacing: 14) {
                    if useRecoveryKey {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Recovery Key")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(theme.textSecondary.color)
                            TextField("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", text: $recoveryKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                                .onSubmit { submitUnlock() }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Vault Passphrase")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(theme.textSecondary.color)
                            SecureField("Enter passphrase", text: $passphrase)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { submitUnlock() }
                        }
                    }

                    if let errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                            Text(errorMessage)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button {
                        submitUnlock()
                    } label: {
                        HStack(spacing: 8) {
                            if isUnlocking {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "lock.open.fill")
                            }
                            Text(useRecoveryKey ? "Unlock with Recovery Key" : "Unlock Vault")
                                .fontWeight(.medium)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isUnlocking || (useRecoveryKey ? recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : passphrase.isEmpty))

                    if store.canUnlockWithKeychain && !useRecoveryKey {
                        Button {
                            unlockWithKeychain()
                        } label: {
                            Label("Unlock with Touch ID / Keychain", systemImage: "touchid")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(isUnlocking)
                    }
                }
                .padding(22)
                .frame(width: 390)
                .background(theme.surface.color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(theme.border.color, lineWidth: 1)
                )

                HStack(spacing: 16) {
                    Button(useRecoveryKey ? "Use Passphrase Instead" : "Use Recovery Key") {
                        errorMessage = nil
                        useRecoveryKey.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.callout)

                    Text("·")
                        .foregroundStyle(theme.textMuted.color)

                    Button("Switch Vault Folder...") {
                        appState.chooseVaultFolder(using: store)
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }
            .padding(32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func submitUnlock() {
        guard !isUnlocking else { return }
        errorMessage = nil
        isUnlocking = true

        do {
            if useRecoveryKey {
                try store.unlock(recoveryKey: recoveryKey)
            } else {
                try store.unlock(passphrase: passphrase)
            }
            passphrase = ""
            recoveryKey = ""
            onUnlocked()
        } catch {
            errorMessage = error.localizedDescription
        }
        isUnlocking = false
    }

    private func unlockWithKeychain() {
        guard !isUnlocking else { return }
        errorMessage = nil
        isUnlocking = true

        Task { @MainActor in
            do {
                try await store.unlockWithKeychain(authenticateBiometrics: true)
                passphrase = ""
                recoveryKey = ""
                onUnlocked()
            } catch {
                errorMessage = error.localizedDescription
            }
            isUnlocking = false
        }
    }

    private func onUnlocked() {
        appState.editorMode = store.metadata.preferredEditorMode
        appState.reloadThemes(vaultRootURL: store.vaultRootURL)
        appState.selectedNotePath = store.notes.first?.relativePath
        appState.selectedStoredFilePath = nil
        appState.configureRemindersAutoSync(using: store)
    }
}
