import BiseoCore
import Foundation
import Testing

@Suite("CSS Theme Tests")
struct ThemeTests {
    @Test("Parses hex, shorthand hex, rgb, and rgba CSS color values")
    func parsesCSSColorFormats() throws {
        let hex6 = try #require(ThemeColor.parseCSS("#C9AC86"))
        #expect(hex6.hexString == "#C9AC86")

        let hex3 = try #require(ThemeColor.parseCSS("#fff"))
        #expect(hex3.hexString == "#FFFFFF")

        let rgb = try #require(ThemeColor.parseCSS("rgb(79, 76, 71)"))
        #expect(rgb.hexString == "#4F4C47")

        let rgba = try #require(ThemeColor.parseCSS("rgba(166, 134, 91, 0.5)"))
        #expect(rgba.hexString == "#A6865B")
        #expect(abs(rgba.alpha - 0.5) < 0.01)
    }

    @Test("Parses standard CSS custom properties and theme metadata comments")
    func parsesCSSThemeFile() {
        let css = """
        /*
         * @theme-name: Matcha Tea
         * @theme-id: matcha-tea
         * @theme-author: Contributor
         * @theme-appearance: dark
         * @theme-description: Calm dark green theme
         */
        :root {
          --biseo-bg: #18201A;
          --biseo-text: #EDF2EC;
          --biseo-accent: #7BA87D;
        }
        """

        let theme = CSSThemeParser.parse(css: css, fallbackID: "fallback")
        #expect(theme.id == "matcha-tea")
        #expect(theme.name == "Matcha Tea")
        #expect(theme.author == "Contributor")
        #expect(theme.appearance == .dark)
        #expect(theme.background.hexString == "#18201A")
        #expect(theme.text.hexString == "#EDF2EC")
        #expect(theme.accent.hexString == "#7BA87D")
        // Omitted variables inherit cleanly from default Hanji fallback
        #expect(theme.link.hexString == "#7BA87D")
    }

    @Test("Loads bundled default Hanji & Sumi CSS themes plus vault-local custom CSS")
    func loadsBuiltInAndVaultThemes() throws {
        let vaultDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("biseo-theme-test-\(UUID().uuidString)", isDirectory: true)
        let themesDir = vaultDir.appendingPathComponent(".biseo/themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let customCSS = """
        /* @theme-name: Vault Sunset */
        :root {
          --biseo-accent: #D96B43;
        }
        """
        try customCSS.write(to: themesDir.appendingPathComponent("vault-sunset.css"), atomically: true, encoding: .utf8)

        let themes = ThemeLibrary.loadAllThemes(vaultRootURL: vaultDir)
        #expect(themes.first?.id == "biseo-hanji")
        #expect(themes.contains { $0.id == "biseo-sumi" })
        #expect(themes.contains { $0.name == "Vault Sunset" && $0.accent.hexString == "#D96B43" })
    }

    @Test("Bundles all popular VS Code color themes with distinct palettes and appearances")
    func loadsBundledVSCodeThemes() throws {
        let expected: [(id: String, appearance: ThemeAppearance)] = [
            ("catppuccin-latte", .light),
            ("catppuccin-frappe", .dark),
            ("catppuccin-macchiato", .dark),
            ("catppuccin-mocha", .dark),
            ("tokyo-night", .dark),
            ("dracula", .dark),
            ("ayu-dark", .dark),
            ("ayu-mirage", .dark),
            ("ayu-light", .light),
            ("dainty-dark", .dark),
            ("dainty-light", .light),
            ("github-dark", .dark),
            ("github-light", .light),
            ("atom-one-dark", .dark),
            ("houston", .dark),
            ("night-owl", .dark),
            ("matcha", .dark),
        ]

        let themes = ThemeLibrary.loadAllThemes()
        let byID = Dictionary(uniqueKeysWithValues: themes.map { ($0.id, $0) })

        for item in expected {
            let theme = try #require(byID[item.id], "Missing bundled theme: \(item.id)")
            #expect(theme.isBuiltIn)
            #expect(theme.appearance == item.appearance)
            #expect(theme.background != BiseoTheme.defaultHanji.background)
            #expect(theme.accent != BiseoTheme.defaultHanji.accent)
        }
    }
}
