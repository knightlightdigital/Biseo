import BiseoCore
import Observation
import SwiftUI

/// Observable state for the inline Slash Commands (`/`) feature inside a note editor.
/// Completely separate from the Command Palette (`⇧⌘P`).
@MainActor
@Observable
final class SlashCommandSession {
    var isPresented: Bool = false
    var triggerMatch: SlashTriggerMatch?
    var matchingCommands: [SlashCommandDefinition] = []
    var selectedIndex: Int = 0
    var anchorPoint: CGPoint = CGPoint(x: 32, y: 48)

    // Inline argument prompt when a slash command needs user input and none was typed inline
    var pendingPromptCommand: SlashCommandDefinition?
    var pendingPromptRange: NSRange?
    var promptInput: String = ""

    // Async execution feedback (e.g. AI text/quote/image/video generation)
    var isExecuting: Bool = false
    var executingLabel: String = ""
    var errorMessage: String?

    func update(match: SlashTriggerMatch?, commands: [SlashCommandDefinition], anchor: CGPoint) {
        guard let match, !commands.isEmpty else {
            dismissMenu()
            return
        }
        self.triggerMatch = match
        self.matchingCommands = commands
        self.anchorPoint = anchor
        if selectedIndex >= commands.count {
            selectedIndex = 0
        }
        self.isPresented = true
    }

    func dismissMenu() {
        isPresented = false
        triggerMatch = nil
        matchingCommands = []
        selectedIndex = 0
    }

    func moveSelectionDown() {
        guard !matchingCommands.isEmpty else { return }
        selectedIndex = (selectedIndex + 1) % matchingCommands.count
    }

    func moveSelectionUp() {
        guard !matchingCommands.isEmpty else { return }
        selectedIndex = (selectedIndex - 1 + matchingCommands.count) % matchingCommands.count
    }

    var selectedCommand: SlashCommandDefinition? {
        guard matchingCommands.indices.contains(selectedIndex) else { return nil }
        return matchingCommands[selectedIndex]
    }
}

/// Floating inline Slash Command menu anchored near the editor's caret.
struct SlashCommandMenuOverlay: View {
    let session: SlashCommandSession
    let theme: BiseoTheme
    let containerSize: CGSize
    let onSelect: (SlashCommandDefinition) -> Void

    private let menuWidth: CGFloat = 330
    private let menuMaxHeight: CGFloat = 260

    private var clampedOrigin: CGPoint {
        let padding: CGFloat = 12
        let x = min(max(padding, session.anchorPoint.x), max(padding, containerSize.width - menuWidth - padding))
        let estimatedHeight = min(menuMaxHeight, CGFloat(session.matchingCommands.count) * 44 + 40)
        var y = session.anchorPoint.y + 6
        if y + estimatedHeight > containerSize.height - padding {
            y = max(padding, session.anchorPoint.y - estimatedHeight - 24)
        }
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "slash.circle")
                    .font(.caption)
                    .foregroundStyle(theme.accent.color)
                Text("Slash Commands")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let match = session.triggerMatch, !match.rawQuery.isEmpty {
                    Text("/\(match.rawQuery)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(theme.accent.color)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(session.matchingCommands.enumerated()), id: \.element.id) { index, cmd in
                            row(cmd, isSelected: index == session.selectedIndex)
                                .id(cmd.id)
                                .onTapGesture {
                                    onSelect(cmd)
                                }
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: menuMaxHeight - 36)
                .onChange(of: session.selectedIndex) { _, newIdx in
                    if session.matchingCommands.indices.contains(newIdx) {
                        proxy.scrollTo(session.matchingCommands[newIdx].id, anchor: .center)
                    }
                }
            }
        }
        .frame(width: menuWidth)
        .background(theme.background.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(theme.border.color, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .offset(x: clampedOrigin.x, y: clampedOrigin.y)
    }

    private func row(_ cmd: SlashCommandDefinition, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: cmd.systemImage)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? theme.accent.color : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(cmd.displayTrigger)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.accent.color)
                    Text(cmd.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                }
                Text(cmd.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(cmd.category)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(theme.backgroundSecondary.color, in: Capsule())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? theme.accent.color.opacity(0.15) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

/// Lightweight sheet shown when a slash command (e.g., `/ai`, `/image`, `/quote`, `/video`)
/// is triggered without inline arguments.
struct SlashCommandPromptSheet: View {
    let command: SlashCommandDefinition
    @Binding var input: String
    let onCancel: () -> Void
    let onSubmit: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: command.systemImage)
                    .foregroundStyle(Color.accentColor)
                Text("\(command.displayTrigger) · \(command.title)")
                    .font(.headline)
            }

            Text(command.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField(command.argumentPrompt ?? "Enter prompt...", text: $input)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit {
                    onSubmit()
                }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Run \(command.displayTrigger)") {
                    onSubmit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear {
            isFocused = true
        }
    }
}
