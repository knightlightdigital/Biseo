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

    @Test("Groups bundled themes into light/dark families and resolves variants for system appearance")
    func groupsBundledThemesIntoFamilies() throws {
        let themes = ThemeLibrary.loadAllThemes()
        let families = ThemeLibrary.groupThemes(themes)
        let byID = Dictionary(uniqueKeysWithValues: families.map { ($0.id, $0) })

        // Biseo family is first and pairs Hanji (Light) + Sumi (Dark)
        let biseo = try #require(families.first)
        #expect(biseo.id == "biseo")
        #expect(biseo.name == "Biseo")
        #expect(biseo.supportsLightAndDark)
        #expect(biseo.resolvedTheme(for: .light).id == "biseo-hanji")
        #expect(biseo.resolvedTheme(for: .dark).id == "biseo-sumi")
        #expect(biseo.variantLabel(for: biseo.resolvedTheme(for: .light)) == "Hanji (Light)")
        #expect(biseo.variantLabel(for: biseo.resolvedTheme(for: .dark)) == "Sumi (Dark)")

        // Catppuccin groups Latte + Frappé + Macchiato + Mocha
        let catppuccin = try #require(byID["catppuccin"])
        #expect(catppuccin.supportsLightAndDark)
        #expect(catppuccin.themes.count == 4)
        #expect(catppuccin.resolvedTheme(for: .light).id == "catppuccin-latte")
        #expect(catppuccin.resolvedTheme(for: .dark).id == "catppuccin-mocha")
        #expect(catppuccin.resolvedTheme(for: .dark, preferredDarkID: "catppuccin-frappe").id == "catppuccin-frappe")

        // GitHub, Dainty, and Ayu pair light and dark modes
        let github = try #require(byID["github"])
        #expect(github.supportsLightAndDark)
        #expect(github.variantLabel(for: github.resolvedTheme(for: .light)) == "Light")
        #expect(github.variantLabel(for: github.resolvedTheme(for: .dark)) == "Dark")

        let dainty = try #require(byID["dainty"])
        #expect(dainty.supportsLightAndDark)

        let ayu = try #require(byID["ayu"])
        #expect(ayu.supportsLightAndDark)
        #expect(ayu.themes.count == 3)
        #expect(ayu.resolvedTheme(for: .dark).id == "ayu-dark")
        #expect(ayu.resolvedTheme(for: .dark, preferredDarkID: "ayu-mirage").id == "ayu-mirage")

        // Standalone dark-only theme keeps its full name
        let atomOneDark = try #require(byID["atom-one-dark"])
        #expect(atomOneDark.name == "Atom One Dark")
        #expect(!atomOneDark.supportsLightAndDark)
        #expect(!atomOneDark.hasMultipleVariants)
    }

    @Test("Auto-groups custom Light/Dark CSS themes without explicit @theme-family metadata")
    func autoGroupsCustomLightAndDarkThemes() throws {
        let light = CSSThemeParser.parse(
            css: """
            /*
             * @theme-name: Solarized Light
             * @theme-id: solarized-light
             * @theme-appearance: light
             */
            :root { --biseo-bg: #FDF6E3; }
            """,
            fallbackID: "solarized-light"
        )
        let dark = CSSThemeParser.parse(
            css: """
            /*
             * @theme-name: Solarized Dark
             * @theme-id: solarized-dark
             * @theme-appearance: dark
             */
            :root { --biseo-bg: #002B36; }
            """,
            fallbackID: "solarized-dark"
        )

        let families = ThemeLibrary.groupThemes([light, dark])
        #expect(families.count == 1)
        let solarized = try #require(families.first)
        #expect(solarized.name == "Solarized")
        #expect(solarized.supportsLightAndDark)
        #expect(solarized.resolvedTheme(for: .light).id == "solarized-light")
        #expect(solarized.resolvedTheme(for: .dark).id == "solarized-dark")
    }
}
