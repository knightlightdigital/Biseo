import AppKit
import BiseoCore
import SwiftUI
import UniformTypeIdentifiers

struct PluginsSettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var selectedPluginID: String?
    @State private var showAddPluginSheet: Bool = false
    @State private var importErrorMessage: String?
    @State private var pendingPluginRemoval: BiseoPluginManifest?

    private var plugins: [BiseoPluginManifest] {
        appState.optionalPluginManifests
    }

    private var selectedManifest: BiseoPluginManifest? {
        if let selectedPluginID,
           let match = plugins.first(where: { $0.id == selectedPluginID }) {
            return match
        }
        return plugins.first
    }

    var body: some View {
        HStack(spacing: 0) {
            pluginSidebar
                .frame(width: 225)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            pluginDetailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selectedPluginID == nil {
                selectedPluginID = plugins.first?.id
            }
        }
        .sheet(isPresented: $showAddPluginSheet) {
            AddCustomPluginSheet { newDefinition in
                do {
                    try appState.addCustomPlugin(newDefinition)
                    selectedPluginID = newDefinition.id
                    importErrorMessage = nil
                } catch {
                    importErrorMessage = error.localizedDescription
                }
            }
        }
        .alert(
            "Remove Custom Plugin",
            isPresented: Binding(
                get: { pendingPluginRemoval != nil },
                set: { if !$0 { pendingPluginRemoval = nil } }
            ),
            presenting: pendingPluginRemoval
        ) { manifest in
            Button("Cancel", role: .cancel) {
                pendingPluginRemoval = nil
            }
            Button("Remove Plugin", role: .destructive) {
                do {
                    try appState.removeCustomPlugin(id: manifest.id)
                    selectedPluginID = appState.optionalPluginManifests.first?.id
                } catch {
                    importErrorMessage = error.localizedDescription
                }
                pendingPluginRemoval = nil
            }
        } message: { manifest in
            Text("Remove custom plugin '\(manifest.name)'? Its settings and stored API key will also be deleted.")
        }
    }

    // MARK: - Left Sidebar

    private var pluginSidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Plugins")
                    .font(.headline)
                Text("Plugins extend the core functionality of Biseo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            List(plugins, selection: $selectedPluginID) { manifest in
                pluginRow(manifest)
                    .tag(manifest.id)
            }
            .listStyle(.sidebar)

            if let importErrorMessage {
                Text(importErrorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }

            Divider()

            HStack(spacing: 6) {
                Menu {
                    Button {
                        showAddPluginSheet = true
                    } label: {
                        Label("Create Custom Plugin...", systemImage: "plus.square")
                    }

                    Button {
                        importPluginManifest()
                    } label: {
                        Label("Import Plugin (.json)...", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Label("Add Plugin", systemImage: "plus")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)

                Spacer()

                Text("\(enabledCount)/\(plugins.count) on")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    private var enabledCount: Int {
        plugins.filter { appState.isPluginEnabled($0.id) }.count
    }

    private func pluginRow(_ manifest: BiseoPluginManifest) -> some View {
        let isEnabled = appState.isPluginEnabled(manifest.id)
        let status = pluginStatus(for: manifest)

        return HStack(spacing: 8) {
            Image(systemName: manifest.systemImage)
                .font(.system(size: 14))
                .foregroundStyle(isEnabled ? appState.activeTheme.accent.color : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(manifest.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 6, height: 6)
                    Text(status.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { appState.isPluginEnabled(manifest.id) },
                set: { appState.setPluginEnabled($0, for: manifest.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .padding(.vertical, 3)
    }

    private func pluginStatus(for manifest: BiseoPluginManifest) -> (label: String, color: Color) {
        let enabled = appState.isPluginEnabled(manifest.id)
        guard enabled else {
            return ("Disabled", .secondary.opacity(0.5))
        }
        if manifest.id == AIBiseoPlugin.pluginID {
            return appState.isAIConfigured ? ("Active", .green) : ("Needs API Key", .orange)
        }
        if manifest.id == BraveSearchBiseoPlugin.pluginID {
            return appState.isBraveSearchConfigured ? ("Active", .green) : ("Needs API Key", .orange)
        }
        if manifest.id == UnsplashBiseoPlugin.pluginID {
            return appState.isUnsplashConfigured ? ("Active", .green) : ("Needs Access Key", .orange)
        }
        if manifest.id == RemindersBiseoPlugin.pluginID {
            switch appState.remindersAuthState {
            case .fullAccess:
                return ("Active", .green)
            case .denied, .restricted:
                return ("Access Denied", .red)
            case .notDetermined, .writeOnly:
                return ("Needs Access", .orange)
            }
        }
        return ("Active", .green)
    }

    // MARK: - Right Detail Screen

    @ViewBuilder
    private var pluginDetailPane: some View {
        if let manifest = selectedManifest {
            VStack(spacing: 0) {
                pluginDetailHeader(manifest)
                Divider()
                pluginSettingsBody(for: manifest)
            }
        } else {
            ContentUnavailableView(
                "Select a Plugin",
                systemImage: "puzzlepiece.extension",
                description: Text("Choose a plugin on the left to configure its settings, or click Add Plugin to install a custom plugin.")
            )
        }
    }

    private func pluginDetailHeader(_ manifest: BiseoPluginManifest) -> some View {
        let isEnabled = appState.isPluginEnabled(manifest.id)

        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: manifest.systemImage)
                .font(.system(size: 24))
                .foregroundStyle(isEnabled ? appState.activeTheme.accent.color : .secondary)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(manifest.name)
                        .font(.headline)
                    Text("v\(manifest.version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !manifest.isBuiltIn {
                        Text("Custom")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }
                Text(manifest.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if !manifest.isBuiltIn {
                Button(role: .destructive) {
                    pendingPluginRemoval = manifest
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove custom plugin")
            }

            Toggle(isEnabled ? "Enabled" : "Disabled", isOn: Binding(
                get: { appState.isPluginEnabled(manifest.id) },
                set: { appState.setPluginEnabled($0, for: manifest.id) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func pluginSettingsBody(for manifest: BiseoPluginManifest) -> some View {
        if manifest.id == AIBiseoPlugin.pluginID {
            AISettingsView()
        } else if manifest.id == BraveSearchBiseoPlugin.pluginID {
            BraveSearchSettingsView()
        } else if manifest.id == UnsplashBiseoPlugin.pluginID {
            UnsplashSettingsView()
        } else if manifest.id == RemindersBiseoPlugin.pluginID {
            RemindersSettingsView()
        } else if manifest.id == MailBiseoPlugin.pluginID {
            MailSettingsView()
        } else if let custom = appState.customPlugins.first(where: { $0.id == manifest.id }) {
            CustomPluginSettingsView(definition: custom)
                .id(custom.id)
        } else {
            ContentUnavailableView(
                "No Settings Available",
                systemImage: "slider.horizontal.3",
                description: Text("This plugin does not expose configurable settings.")
            )
        }
    }

    private func importPluginManifest() {
        let panel = NSOpenPanel()
        panel.title = "Import Biseo Plugin Manifest"
        panel.message = "Select a Biseo plugin .json manifest file."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try appState.importCustomPlugin(from: url)
            selectedPluginID = imported.id
            importErrorMessage = nil
        } catch {
            importErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Custom Plugin Settings Screen

private struct CustomPluginSettingsView: View {
    @Environment(AppState.self) private var appState
    let definition: CustomPluginDefinition

    @State private var apiKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var showKeyPlaintext: Bool = false
    @State private var statusMessage: String?
    @State private var showClearKeyConfirmation: Bool = false

    var body: some View {
        Form {
            Section("Plugin Info") {
                LabeledContent("Identifier") {
                    Text(definition.id)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("Author") {
                    Text(definition.author)
                        .foregroundStyle(.secondary)
                }
                if let notes = definition.settingsNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let apiKeyLabel = definition.apiKeyLabel, !apiKeyLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section(apiKeyLabel) {
                    HStack(spacing: 8) {
                        if showKeyPlaintext {
                            TextField("Enter API key...", text: $apiKeyDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { saveKey() }
                        } else {
                            SecureField("Enter API key...", text: $apiKeyDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { saveKey() }
                        }

                        Button {
                            showKeyPlaintext.toggle()
                        } label: {
                            Image(systemName: showKeyPlaintext ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                    }

                    HStack(spacing: 10) {
                        Button("Save Key") {
                            saveKey()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if hasStoredKey {
                            Button("Clear Key", role: .destructive) {
                                showClearKeyConfirmation = true
                            }
                            .alert("Clear API Key", isPresented: $showClearKeyConfirmation) {
                                Button("Cancel", role: .cancel) {}
                                Button("Clear Key", role: .destructive) {
                                    clearKey()
                                }
                            } message: {
                                Text("Remove the saved API key for '\(definition.name)'?")
                            }
                        }
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            }

            if !definition.slashCommands.isEmpty {
                Section("Slash Commands") {
                    ForEach(definition.slashCommands) { cmd in
                        LabeledContent("/\(cmd.trigger)") {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(cmd.title)
                                    .font(.callout)
                                if !cmd.subtitle.isEmpty {
                                    Text(cmd.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            if !definition.paletteCommands.isEmpty {
                Section("Command Palette Actions") {
                    ForEach(definition.paletteCommands) { cmd in
                        LabeledContent(cmd.title) {
                            Text(cmd.subtitle.isEmpty ? "Inserts custom template" : cmd.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if let key = appState.loadCustomPluginAPIKey(for: definition.id), !key.isEmpty {
                apiKeyDraft = key
                hasStoredKey = true
            } else {
                apiKeyDraft = ""
                hasStoredKey = false
            }
        }
    }

    private func saveKey() {
        do {
            try appState.saveCustomPluginAPIKey(apiKeyDraft, for: definition.id)
            hasStoredKey = !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            statusMessage = "API key saved."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func clearKey() {
        do {
            try appState.deleteCustomPluginAPIKey(for: definition.id)
            apiKeyDraft = ""
            hasStoredKey = false
            statusMessage = "API key cleared."
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

// MARK: - Add Custom Plugin Sheet

private struct AddCustomPluginSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var summary: String = ""
    @State private var author: String = "User"
    @State private var slashTrigger: String = ""
    @State private var slashTitle: String = ""
    @State private var slashTemplate: String = "> **Note ({{date}}):** {{args}}"
    @State private var includePaletteCommand: Bool = true
    @State private var apiKeyLabel: String = ""

    let onCreate: (CustomPluginDefinition) -> Void

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Add Custom Plugin")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            Form {
                Section("Plugin Details") {
                    TextField("Plugin Name (e.g. Meeting Notes)", text: $name)
                        .textFieldStyle(.roundedBorder)
                    TextField("Summary", text: $summary)
                        .textFieldStyle(.roundedBorder)
                    TextField("Author", text: $author)
                        .textFieldStyle(.roundedBorder)
                    TextField("API Key Label (Optional)", text: $apiKeyLabel)
                        .textFieldStyle(.roundedBorder)
                }

                Section("Initial Slash Command (Optional)") {
                    TextField("Trigger (without /, e.g. standup)", text: $slashTrigger)
                        .textFieldStyle(.roundedBorder)
                    TextField("Command Title (e.g. Daily Standup)", text: $slashTitle)
                        .textFieldStyle(.roundedBorder)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Markdown Template (supports {{args}}, {{title}}, {{date}}, {{time}})")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $slashTemplate)
                            .font(.callout.monospaced())
                            .frame(height: 72)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                            )
                    }
                    Toggle("Also register in Command Palette (⇧⌘P)", isOn: $includePaletteCommand)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Add Plugin") {
                    createPlugin()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canCreate)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 480, height: 470)
    }

    private func createPlugin() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTrigger = slashTrigger
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines))
            .lowercased()
        let trimmedTitle = slashTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAPIKeyLabel = apiKeyLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        var slashCommands: [CustomSlashCommandSpec] = []
        var paletteCommands: [CustomPaletteCommandSpec] = []

        if !trimmedTrigger.isEmpty {
            let cmdTitle = trimmedTitle.isEmpty ? trimmedName : trimmedTitle
            let needsArgs = slashTemplate.contains("{{args}}")
            slashCommands.append(CustomSlashCommandSpec(
                trigger: trimmedTrigger,
                title: cmdTitle,
                subtitle: trimmedSummary.isEmpty ? "Custom command from \(trimmedName)" : trimmedSummary,
                category: trimmedName,
                argumentPrompt: needsArgs ? "Enter text for /\(trimmedTrigger)" : nil,
                template: slashTemplate
            ))

            if includePaletteCommand {
                paletteCommands.append(CustomPaletteCommandSpec(
                    title: "\(trimmedName): \(cmdTitle)",
                    subtitle: trimmedSummary.isEmpty ? "Insert template from \(trimmedName)" : trimmedSummary,
                    category: trimmedName,
                    keywords: [trimmedTrigger, trimmedName.lowercased()],
                    inputPrompt: needsArgs ? "Enter text for \(cmdTitle)..." : nil,
                    template: slashTemplate
                ))
            }
        }

        let definition = CustomPluginDefinition(
            id: CustomPluginDefinition.makeSlugID(from: trimmedName),
            name: trimmedName,
            version: "1.0.0",
            summary: trimmedSummary.isEmpty ? "User-added custom plugin." : trimmedSummary,
            author: trimmedAuthor.isEmpty ? "User" : trimmedAuthor,
            slashCommands: slashCommands,
            paletteCommands: paletteCommands,
            apiKeyLabel: trimmedAPIKeyLabel.isEmpty ? nil : trimmedAPIKeyLabel
        )

        onCreate(definition)
        dismiss()
    }
}
