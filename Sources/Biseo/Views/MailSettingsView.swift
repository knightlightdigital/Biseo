import AppKit
import BiseoCore
import SwiftUI

struct MailSettingsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState

    @State private var targetFolderDraft: String = ""
    @State private var defaultTagsDraft: String = ""
    @State private var watchedMailboxDraft: String = ""

    private static let intervalOptions = [1, 5, 15, 30, 60]

    var body: some View {
        Form {
            Section("Apple Mail Connection") {
                HStack(spacing: 8) {
                    Image(systemName: appState.isMailPluginEnabled ? "envelope.badge.fill" : "envelope")
                        .foregroundStyle(appState.isMailPluginEnabled ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.isMailPluginEnabled ? "Ready for Email Capture" : "Plugin Disabled")
                            .font(.callout.weight(.medium))
                        Text("Capture selected emails manually or watch a Mail.app folder for automatic capture.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        appState.testMailConnection()
                    } label: {
                        if appState.isTestingMailConnection {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Test Connection")
                        }
                    }
                    .disabled(appState.isTestingMailConnection || appState.isCapturingMail)

                    Button {
                        appState.captureSelectedEmails(using: store)
                    } label: {
                        if appState.isCapturingMail {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Capturing...")
                            }
                        } else {
                            Label("Capture Selected", systemImage: "envelope.arrow.triangle.branch")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.isCapturingMail || store.isLocked)
                }

                if let message = appState.mailStatusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(appState.mailStatusIsError ? .red : .green)
                        .textSelection(.enabled)
                }

                if appState.mailStatusIsError,
                   let message = appState.mailStatusMessage,
                   message.localizedCaseInsensitiveContains("Automation") {
                    Button("Open Automation Privacy Settings") {
                        openAutomationPrivacySettings()
                    }
                    .controlSize(.small)
                }

                if let report = appState.lastMailCaptureReport {
                    LabeledContent("Last Manual Capture") {
                        Text(report.capturedAt, style: .relative)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Watched Mail Folder (Auto-Capture)") {
                HStack(spacing: 8) {
                    Picker("Apple Mail Folder", selection: Binding<String>(
                        get: {
                            appState.mailConfiguration.hasWatchedMailbox
                                ? appState.mailConfiguration.watchedMailboxID
                                : "__none__"
                        },
                        set: { selectedID in
                            if selectedID == "__none__" {
                                appState.mailConfiguration.watchedMailboxName = ""
                                appState.mailConfiguration.watchedAccountName = nil
                                watchedMailboxDraft = ""
                            } else if let match = appState.mailMailboxes.first(where: { $0.id == selectedID }) {
                                appState.mailConfiguration.watchedMailboxName = match.name
                                appState.mailConfiguration.watchedAccountName = match.accountName
                                watchedMailboxDraft = match.name
                            }
                            appState.saveMailConfiguration(vaultStore: store)
                        }
                    )) {
                        Text("None (Manual Only)").tag("__none__")
                        if appState.mailConfiguration.hasWatchedMailbox,
                           !appState.mailMailboxes.contains(where: { $0.id == appState.mailConfiguration.watchedMailboxID }) {
                            let label = (appState.mailConfiguration.watchedAccountName?.isEmpty == false)
                                ? "\(appState.mailConfiguration.watchedAccountName!) / \(appState.mailConfiguration.resolvedWatchedMailboxName)"
                                : appState.mailConfiguration.resolvedWatchedMailboxName
                            Text(label).tag(appState.mailConfiguration.watchedMailboxID)
                        }
                        ForEach(appState.mailMailboxes) { mailbox in
                            Text(mailbox.displayName).tag(mailbox.id)
                        }
                    }

                    Button {
                        appState.refreshMailboxes()
                    } label: {
                        if appState.isLoadingMailboxes {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .help("Load folders from Apple Mail")
                    .disabled(appState.isLoadingMailboxes)
                }

                LabeledContent("Or Folder Name") {
                    TextField("e.g. Biseo", text: $watchedMailboxDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                        .onSubmit { commitTextFields() }
                }

                Text("Create a mailbox like \"Biseo\" in Apple Mail (or set up a Mail Rule to move/copy messages there). New messages are captured automatically without duplicates.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Automatically check watched folder while Biseo is open", isOn: Binding(
                    get: { appState.mailConfiguration.watchedMailboxAutoSyncEnabled },
                    set: { newValue in
                        appState.mailConfiguration.watchedMailboxAutoSyncEnabled = newValue
                        appState.saveMailConfiguration(vaultStore: store)
                    }
                ))
                .disabled(!appState.mailConfiguration.hasWatchedMailbox)

                if appState.mailConfiguration.watchedMailboxAutoSyncEnabled {
                    Picker("Check Interval", selection: Binding(
                        get: { appState.mailConfiguration.clampedWatchedSyncIntervalMinutes },
                        set: { newValue in
                            appState.mailConfiguration.watchedMailboxSyncIntervalMinutes = newValue
                            appState.saveMailConfiguration(vaultStore: store)
                        }
                    )) {
                        ForEach(Self.intervalOptions, id: \.self) { minutes in
                            Text(minutes == 1 ? "Every 1 minute" : "Every \(minutes) minutes")
                                .tag(minutes)
                        }
                    }
                }

                Stepper(
                    "Inspect up to \(appState.mailConfiguration.clampedWatchedMaxMessages) newest messages per sync",
                    value: Binding(
                        get: { appState.mailConfiguration.clampedWatchedMaxMessages },
                        set: { newValue in
                            appState.mailConfiguration.watchedMailboxMaxMessages = newValue
                            appState.saveMailConfiguration(vaultStore: store)
                        }
                    ),
                    in: 5...200,
                    step: 5
                )

                HStack {
                    if let report = appState.lastWatchedMailboxSyncReport {
                        Text("Last checked \(report.capturedAt, style: .relative) ago")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        commitTextFields()
                        appState.syncWatchedMailbox(using: store)
                    } label: {
                        if appState.isSyncingWatchedMailbox {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Syncing...")
                            }
                        } else {
                            Label("Sync Watched Folder Now", systemImage: "tray.and.arrow.down")
                        }
                    }
                    .disabled(!appState.mailConfiguration.hasWatchedMailbox || appState.isSyncingWatchedMailbox || store.isLocked)
                }
            }

            Section("Capture Behavior") {
                LabeledContent("Target Folder") {
                    TextField("Email", text: $targetFolderDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                        .onSubmit { commitTextFields() }
                }

                Text("Vault folder where captured email notes are created. Leave blank to save at the vault root.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("Default Tags") {
                    TextField("email", text: $defaultTagsDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                        .onSubmit { commitTextFields() }
                }

                Text("Comma-separated tags applied to captured email notes (e.g. email, inbox).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Save email attachments", isOn: Binding(
                    get: { appState.mailConfiguration.includeAttachments },
                    set: { newValue in
                        appState.mailConfiguration.includeAttachments = newValue
                        appState.saveMailConfiguration(vaultStore: store)
                    }
                ))

                Text("Images are embedded in attachments/ and other files are saved to files/Email/.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Include clickable Apple Mail link (message://)", isOn: Binding(
                    get: { appState.mailConfiguration.includeMailDeepLink },
                    set: { newValue in
                        appState.mailConfiguration.includeMailDeepLink = newValue
                        appState.saveMailConfiguration(vaultStore: store)
                    }
                ))

                Toggle("Skip duplicate emails by Message-ID", isOn: Binding(
                    get: { appState.mailConfiguration.deduplicateByMessageID },
                    set: { newValue in
                        appState.mailConfiguration.deduplicateByMessageID = newValue
                        appState.saveMailConfiguration(vaultStore: store)
                    }
                ))

                Toggle("Open captured note automatically", isOn: Binding(
                    get: { appState.mailConfiguration.openCapturedNote },
                    set: { newValue in
                        appState.mailConfiguration.openCapturedNote = newValue
                        appState.saveMailConfiguration(vaultStore: store)
                    }
                ))
            }

            Section("How to Capture") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("• **Menu / Shortcut:** Choose **File → Capture Selected Email from Mail** (`⇧⌘E`) or **File → Sync Watched Mail Folder**.")
                    Text("• **Command Palette (`⇧⌘P`):** Run **Mail: Capture Selected Email(s) as Note**, **Mail: Sync Watched Folder**, or **Mail: Insert Selected Email into Current Note**.")
                    Text("• **Slash Command:** Type `/mail` inside any note to insert a link and excerpt of the email selected in Mail.app.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            targetFolderDraft = appState.mailConfiguration.targetFolder
            defaultTagsDraft = appState.mailConfiguration.defaultTags.joined(separator: ", ")
            watchedMailboxDraft = appState.mailConfiguration.watchedMailboxName
            if appState.isMailPluginEnabled && appState.mailMailboxes.isEmpty {
                appState.refreshMailboxes()
            }
        }
        .onDisappear {
            commitTextFields()
        }
    }

    private func commitTextFields() {
        let parsedTags = defaultTagsDraft
            .split(separator: ",")
            .map { TagNormalizer.normalize(String($0)) }
            .filter { !$0.isEmpty }
        let trimmedMailbox = watchedMailboxDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        let mailboxChanged = appState.mailConfiguration.watchedMailboxName != trimmedMailbox
        if appState.mailConfiguration.targetFolder != targetFolderDraft
            || appState.mailConfiguration.defaultTags != parsedTags
            || mailboxChanged {
            appState.mailConfiguration.targetFolder = targetFolderDraft
            appState.mailConfiguration.defaultTags = parsedTags
            if mailboxChanged {
                appState.mailConfiguration.watchedMailboxName = trimmedMailbox
                // If typed name doesn't match the currently selected account's mailbox, clear account filter
                if let existing = appState.mailMailboxes.first(where: { $0.name == trimmedMailbox }) {
                    appState.mailConfiguration.watchedAccountName = existing.accountName
                } else {
                    appState.mailConfiguration.watchedAccountName = nil
                }
            }
            appState.saveMailConfiguration(vaultStore: store)
        }
    }

    private func openAutomationPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
