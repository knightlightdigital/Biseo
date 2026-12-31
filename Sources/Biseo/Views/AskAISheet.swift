import BiseoCore
import SwiftUI

enum AIInsertionPlacement: String, CaseIterable, Identifiable {
    case atCursor = "Insert at Cursor"
    case appendToEnd = "Append to Note"
    case replaceNote = "Replace Note"

    var id: String { rawValue }
}

struct AskAISheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    let noteTitle: String
    let noteBody: String
    let onInsert: (String, AIInsertionPlacement) -> Void

    @State private var prompt: String = ""
    @State private var includeNoteContext: Bool = true
    @State private var placement: AIInsertionPlacement = .atCursor
    @State private var generatedMarkdown: String = ""
    @State private var isGenerating: Bool = false
    @State private var errorMessage: String?

    private let client = AIAgentClient()

    private var hasAPIKey: Bool {
        appState.hasAPIKey(for: appState.aiConfiguration.preset)
    }

    private let quickPrompts: [(label: String, prompt: String)] = [
        ("Continue writing", "Continue writing naturally from where this note leaves off, matching the tone and structure."),
        ("Summarize", "Write a concise summary of this note as clear bullet points."),
        ("Extract tasks", "Extract actionable next steps from this note as a Markdown task checklist (`- [ ] ...`)."),
        ("Expand outline", "Turn the ideas in this note into a structured Markdown outline with headings and bullet points.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                Label("Ask AI to Write", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Text("\(appState.aiConfiguration.preset.displayName) · \(appState.aiConfiguration.model)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("Configure AI Provider & API Key")
            }

            if appState.aiConfiguration.preset.requiresAPIKey && !hasAPIKey {
                HStack(spacing: 10) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.orange)
                    Text("Add an API key for \(appState.aiConfiguration.preset.displayName) in Settings to generate content.")
                        .font(.caption)
                    Spacer()
                    Button("Open Settings") {
                        openSettings()
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            // Quick Prompt Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(quickPrompts, id: \.label) { item in
                        Button(item.label) {
                            prompt = item.prompt
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // Prompt Editor
            VStack(alignment: .leading, spacing: 4) {
                Text("What should the agent write?")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextEditor(text: $prompt)
                    .font(.body)
                    .frame(height: 82)
                    .padding(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
                    )
            }

            // Context & Insertion Controls
            HStack {
                Toggle("Include current note as context", isOn: $includeNoteContext)
                    .font(.callout)

                Spacer()

                Picker("Placement", selection: $placement) {
                    ForEach(AIInsertionPlacement.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .frame(width: 210)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            // Generated Preview
            if !generatedMarkdown.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Generated Markdown Preview")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Regenerate") {
                            generate()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .disabled(isGenerating)
                    }

                    TextEditor(text: $generatedMarkdown)
                        .font(.system(.callout, design: .monospaced))
                        .frame(minHeight: 130, maxHeight: 220)
                        .padding(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.accentColor.opacity(0.4), lineWidth: 1)
                        )
                }
            }

            // Footer Actions
            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if generatedMarkdown.isEmpty {
                    Button {
                        generate()
                    } label: {
                        if isGenerating {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Generating...")
                            }
                        } else {
                            Label("Generate", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(isGenerating || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button {
                        onInsert(generatedMarkdown, placement)
                        dismiss()
                    } label: {
                        Label(placement.rawValue, systemImage: "text.insert")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 560)
    }

    private func generate() {
        isGenerating = true
        errorMessage = nil
        let config = appState.aiConfiguration
        let resolvedKey = appState.loadAPIKey(for: config.preset)
        let ctx: AINoteContext? = includeNoteContext
            ? AINoteContext(noteTitle: noteTitle, noteBody: noteBody)
            : nil
        let requestPrompt = prompt

        Task {
            do {
                let output = try await client.generateContent(
                    prompt: requestPrompt,
                    noteContext: ctx,
                    configuration: config,
                    apiKeyOverride: resolvedKey
                )
                await MainActor.run {
                    generatedMarkdown = output
                    isGenerating = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isGenerating = false
                }
            }
        }
    }
}
