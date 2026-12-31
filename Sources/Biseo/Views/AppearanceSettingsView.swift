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

    private enum FamilyModeSelection: Hashable {
        case followSystem
        case theme(String)
    }

    @Environment(VaultStore.self) private var store
    @Environment(AppState.self) private var appState
    @State private var appearanceFilter: AppearanceFilter = .all
    @State private var searchQuery: String = ""

    private var filteredFamilies: [BiseoThemeFamily] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return appState.themeFamilies.filter { family in
            switch appearanceFilter {
            case .all:
                break
            case .light:
                guard !family.lightThemes.isEmpty else { return false }
            case .dark:
                guard !family.darkThemes.isEmpty else { return false }
            }

            guard !query.isEmpty else { return true }
            if family.name.lowercased().contains(query) || family.author.lowercased().contains(query) {
                return true
            }
            return family.themes.contains { theme in
                theme.name.lowercased().contains(query)
                    || theme.description.lowercased().contains(query)
                    || (theme.variantName?.lowercased().contains(query) ?? false)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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

            systemScheduleCard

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
                ForEach(filteredFamilies) { family in
                    themeFamilyRow(family)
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

    private var systemScheduleCard: some View {
        let activeFamily = appState.activeThemeFamily
        let canFollowSystem = activeFamily.supportsLightAndDark
        let currentOSLabel = appState.systemAppearance == .dark ? "Dark" : "Light"

        return HStack(spacing: 10) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.title3)
                .foregroundStyle(canFollowSystem ? appState.activeTheme.accent.color : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Follow System Appearance")
                    .font(.subheadline.weight(.medium))
                if !canFollowSystem {
                    Text("\(activeFamily.name) only has a \(activeFamily.darkThemes.isEmpty ? "light" : "dark") mode. Choose a Light & Dark theme to follow macOS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if appState.followSystemAppearance {
                    Text("Automatically matching macOS schedule for \(activeFamily.name) (currently \(currentOSLabel)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Automatically switch \(activeFamily.name) between light and dark modes with macOS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Toggle(
                "Follow System Appearance",
                isOn: Binding(
                    get: { canFollowSystem && appState.followSystemAppearance },
                    set: { newValue in
                        appState.setFollowSystemAppearance(newValue, for: activeFamily)
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!canFollowSystem)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func themeFamilyRow(_ family: BiseoThemeFamily) -> some View {
        let isSelected = appState.activeThemeFamily.id == family.id
        let preview = appState.previewTheme(for: family)

        HStack(spacing: 12) {
            Button {
                appState.selectThemeFamily(family)
            } label: {
                HStack(spacing: 12) {
                    // Palette swatch preview
                    HStack(spacing: 3) {
                        swatch(preview.background.color, border: preview.border.color)
                        swatch(preview.text.color, border: preview.border.color)
                        swatch(preview.accent.color, border: preview.border.color)
                        swatch(preview.accentSoft.color, border: preview.border.color)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(family.name)
                                .font(.headline)

                            modeBadge(for: family)

                            if !family.isBuiltIn {
                                Text("Custom")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(preview.tagBackground.color, in: Capsule())
                                    .foregroundStyle(preview.tagText.color)
                            }
                        }

                        Text(preview.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        Text("By \(family.author)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if family.hasMultipleVariants {
                variantPicker(for: family, preview: preview, isSelected: isSelected)
            }

            Group {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(appState.activeTheme.accent.color)
                } else {
                    Color.clear
                }
            }
            .frame(width: 18, height: 18)
        }
        .padding(.vertical, 4)
    }

    private func modeBadge(for family: BiseoThemeFamily) -> some View {
        let label: String
        if family.supportsLightAndDark {
            label = "Light & Dark"
        } else if family.darkThemes.isEmpty {
            label = "Light"
        } else {
            label = "Dark"
        }

        return Text(label)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Color.secondary.opacity(0.15), in: Capsule())
    }

    private func variantPicker(
        for family: BiseoThemeFamily,
        preview: BiseoTheme,
        isSelected: Bool
    ) -> some View {
        let selectionBinding = Binding<FamilyModeSelection>(
            get: {
                if isSelected && appState.followSystemAppearance && family.supportsLightAndDark {
                    return .followSystem
                }
                return .theme(preview.id)
            },
            set: { newSelection in
                switch newSelection {
                case .followSystem:
                    appState.setFollowSystemAppearance(true, for: family)
                case .theme(let themeID):
                    if let chosen = family.themes.first(where: { $0.id == themeID }) {
                        appState.selectTheme(chosen)
                    }
                }
            }
        )

        return Picker("Mode", selection: selectionBinding) {
            if family.supportsLightAndDark {
                Text("Auto (System)")
                    .tag(FamilyModeSelection.followSystem)
                Divider()
            }
            ForEach(family.themes) { variant in
                Text(family.variantLabel(for: variant))
                    .tag(FamilyModeSelection.theme(variant.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
    }

    private func swatch(_ color: Color, border: Color) -> some View {
        Circle()
            .fill(color)
            .overlay(Circle().stroke(border, lineWidth: 1))
            .frame(width: 16, height: 16)
    }
}
