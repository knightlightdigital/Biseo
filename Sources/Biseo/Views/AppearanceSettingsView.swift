import AppKit
import BiseoCore
import SwiftUI

struct AppearanceSettingsView: View {
    private enum AppearanceFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case light = "Light"
        case dark = "Dark"

        var id: String { rawValue }
    }

    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState
    @State private var appearanceFilter: AppearanceFilter = .all
    @State private var searchQuery: String = ""

    private var filteredThemes: [BiseoTheme] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return appState.availableThemes.filter { theme in
            switch appearanceFilter {
            case .all:
                break
            case .light:
                guard theme.appearance == .light else { return false }
            case .dark:
                guard theme.appearance == .dark else { return false }
            }

            guard !query.isEmpty else { return true }
            return theme.name.lowercased().contains(query)
                || theme.author.lowercased().contains(query)
                || theme.description.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Color Schemes (CSS)")
                        .font(.headline)
                    Text("Themes are standard CSS files using `--biseo-*` custom properties.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    appState.importCSSTheme(vaultRootURL: store.vaultRootURL)
                } label: {
                    Label("Import CSS...", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter themes...", text: $searchQuery)
                        .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))

                Picker("Appearance", selection: $appearanceFilter) {
                    ForEach(AppearanceFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
            }

            List {
                ForEach(filteredThemes) { theme in
                    let isSelected = appState.activeTheme.id == theme.id
                    Button {
                        appState.selectTheme(theme)
                    } label: {
                        HStack(spacing: 12) {
                            // Palette swatch preview
                            HStack(spacing: 3) {
                                swatch(theme.background.color, border: theme.border.color)
                                swatch(theme.text.color, border: theme.border.color)
                                swatch(theme.accent.color, border: theme.border.color)
                                swatch(theme.accentSoft.color, border: theme.border.color)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(theme.name)
                                        .font(.headline)
                                    Text(theme.appearance == .dark ? "Dark" : "Light")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.15), in: Capsule())
                                    if !theme.isBuiltIn {
                                        Text("Custom")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(theme.tagBackground.color, in: Capsule())
                                            .foregroundStyle(theme.tagText.color)
                                    }
                                }
                                Text(theme.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                Text("By \(theme.author)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(appState.activeTheme.accent.color)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))

            HStack(spacing: 10) {
                Button {
                    let dir = ThemeLibrary.userThemesDirectory
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                } label: {
                    Label("Open Themes Folder", systemImage: "folder")
                }

                Button {
                    appState.reloadThemes(vaultRootURL: store.vaultRootURL)
                } label: {
                    Label("Reload Themes", systemImage: "arrow.clockwise")
                }

                Spacer()

                Text("Drop .css files in ~/Library/Application Support/Biseo/Themes")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
    }

    private func swatch(_ color: Color, border: Color) -> some View {
        Circle()
            .fill(color)
            .overlay(Circle().stroke(border, lineWidth: 1))
            .frame(width: 16, height: 16)
    }
}
