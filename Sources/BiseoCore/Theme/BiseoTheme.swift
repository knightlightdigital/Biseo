import AppKit
import Foundation
import SwiftUI

public enum ThemeAppearance: String, Codable, Sendable {
    case light
    case dark
}

/// RGBA color value parsed from standard CSS (`#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(...)`, `rgba(...)`).
public struct ThemeColor: Hashable, Codable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public var hexString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public static func parseCSS(_ raw: String) -> ThemeColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Hex formats: #RGB, #RRGGBB, #RRGGBBAA
        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            var value: UInt64 = 0
            guard Scanner(string: hex).scanHexInt64(&value) else { return nil }

            switch hex.count {
            case 3:
                let r = Double((value >> 8) & 0xF) / 15.0
                let g = Double((value >> 4) & 0xF) / 15.0
                let b = Double(value & 0xF) / 15.0
                return ThemeColor(red: r, green: g, blue: b)
            case 6:
                let r = Double((value >> 16) & 0xFF) / 255.0
                let g = Double((value >> 8) & 0xFF) / 255.0
                let b = Double(value & 0xFF) / 255.0
                return ThemeColor(red: r, green: g, blue: b)
            case 8:
                let r = Double((value >> 24) & 0xFF) / 255.0
                let g = Double((value >> 16) & 0xFF) / 255.0
                let b = Double((value >> 8) & 0xFF) / 255.0
                let a = Double(value & 0xFF) / 255.0
                return ThemeColor(red: r, green: g, blue: b, alpha: a)
            default:
                return nil
            }
        }

        // rgb(r, g, b) or rgba(r, g, b, a)
        let lower = trimmed.lowercased()
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")") {
            guard let openIdx = lower.firstIndex(of: "("),
                  let closeIdx = lower.lastIndex(of: ")") else { return nil }
            let inner = String(lower[lower.index(after: openIdx)..<closeIdx])
            let parts = inner
                .components(separatedBy: CharacterSet(charactersIn: ",/ "))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard parts.count == 3 || parts.count == 4,
                  let r = Double(parts[0]),
                  let g = Double(parts[1]),
                  let b = Double(parts[2]) else {
                return nil
            }
            let a = parts.count == 4 ? (Double(parts[3]) ?? 1.0) : 1.0
            return ThemeColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
        }

        return nil
    }
}

/// A Biseo color scheme parsed from a standard CSS custom-properties stylesheet.
public struct BiseoTheme: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let author: String
    public let description: String
    public let appearance: ThemeAppearance
    public let sourceURL: URL?
    public let isBuiltIn: Bool

    public let background: ThemeColor
    public let backgroundSecondary: ThemeColor
    public let surface: ThemeColor
    public let border: ThemeColor

    public let text: ThemeColor
    public let textSecondary: ThemeColor
    public let textMuted: ThemeColor

    public let accent: ThemeColor
    public let accentSoft: ThemeColor
    public let accentContrast: ThemeColor

    public let tagBackground: ThemeColor
    public let tagText: ThemeColor

    public let link: ThemeColor
    public let codeBackground: ThemeColor
    public let codeText: ThemeColor
    public let taskAccent: ThemeColor
    public let success: ThemeColor
    public let warning: ThemeColor
    public let danger: ThemeColor

    public var colorScheme: ColorScheme {
        appearance == .dark ? .dark : .light
    }

    public static let defaultHanji = BiseoTheme(
        id: "biseo-hanji",
        name: "Biseo Hanji",
        author: "Biseo",
        description: "Default warm hanji paper palette with sumi charcoal (#4F4C47) and muted brass (#C9AC86) matching the Biseo icon.",
        appearance: .light,
        sourceURL: nil,
        isBuiltIn: true,
        background: ThemeColor.parseCSS("#FAF8F4")!,
        backgroundSecondary: ThemeColor.parseCSS("#F2EEE6")!,
        surface: ThemeColor.parseCSS("#FFFFFF")!,
        border: ThemeColor.parseCSS("#E2DBD0")!,
        text: ThemeColor.parseCSS("#36332F")!,
        textSecondary: ThemeColor.parseCSS("#4F4C47")!,
        textMuted: ThemeColor.parseCSS("#8C857A")!,
        accent: ThemeColor.parseCSS("#A6865B")!,
        accentSoft: ThemeColor.parseCSS("#C9AC86")!,
        accentContrast: ThemeColor.parseCSS("#FFFFFF")!,
        tagBackground: ThemeColor.parseCSS("#EFE7D9")!,
        tagText: ThemeColor.parseCSS("#7D623F")!,
        link: ThemeColor.parseCSS("#8C6D46")!,
        codeBackground: ThemeColor.parseCSS("#F1ECE3")!,
        codeText: ThemeColor.parseCSS("#4F4C47")!,
        taskAccent: ThemeColor.parseCSS("#A6865B")!,
        success: ThemeColor.parseCSS("#5B8260")!,
        warning: ThemeColor.parseCSS("#C48B3B")!,
        danger: ThemeColor.parseCSS("#B8524A")!
    )
}

/// Parses standard CSS files containing `--biseo-*` custom properties and `@theme-*` metadata comments.
public enum CSSThemeParser {
    private static let metadataRegex = try! NSRegularExpression(pattern: #"@theme-([a-z-]+)\s*:\s*([^\r\n*]+)"#)
    private static let variableRegex = try! NSRegularExpression(pattern: #"(--biseo-[a-z0-9-]+)\s*:\s*([^;}\r\n]+)"#)

    public static func parse(
        css: String,
        fallbackID: String,
        sourceURL: URL? = nil,
        isBuiltIn: Bool = false
    ) -> BiseoTheme {
        let nsCSS = css as NSString
        let fullRange = NSRange(location: 0, length: nsCSS.length)

        var meta: [String: String] = [:]
        for match in metadataRegex.matches(in: css, range: fullRange) {
            let key = nsCSS.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased()
            let val = nsCSS.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            meta[key] = val
        }

        // Strip comments before parsing CSS variable declarations
        let withoutComments = stripCSSComments(css)
        let nsClean = withoutComments as NSString
        let cleanRange = NSRange(location: 0, length: nsClean.length)

        var vars: [String: ThemeColor] = [:]
        for match in variableRegex.matches(in: withoutComments, range: cleanRange) {
            let name = nsClean.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased()
            let rawVal = nsClean.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let color = ThemeColor.parseCSS(rawVal) {
                vars[name] = color
            }
        }

        let fallback = BiseoTheme.defaultHanji
        let appearance: ThemeAppearance = (meta["appearance"]?.lowercased() == "dark") ? .dark : .light
        let id = meta["id"]?.isEmpty == false ? meta["id"]! : fallbackID
        let name = meta["name"]?.isEmpty == false ? meta["name"]! : fallbackID

        return BiseoTheme(
            id: id,
            name: name,
            author: meta["author"] ?? "Community",
            description: meta["description"] ?? "Custom CSS color scheme",
            appearance: appearance,
            sourceURL: sourceURL,
            isBuiltIn: isBuiltIn,
            background: vars["--biseo-bg"] ?? fallback.background,
            backgroundSecondary: vars["--biseo-bg-secondary"] ?? fallback.backgroundSecondary,
            surface: vars["--biseo-surface"] ?? fallback.surface,
            border: vars["--biseo-border"] ?? fallback.border,
            text: vars["--biseo-text"] ?? fallback.text,
            textSecondary: vars["--biseo-text-secondary"] ?? fallback.textSecondary,
            textMuted: vars["--biseo-text-muted"] ?? fallback.textMuted,
            accent: vars["--biseo-accent"] ?? fallback.accent,
            accentSoft: vars["--biseo-accent-soft"] ?? vars["--biseo-accent"] ?? fallback.accentSoft,
            accentContrast: vars["--biseo-accent-contrast"] ?? fallback.accentContrast,
            tagBackground: vars["--biseo-tag-bg"] ?? fallback.tagBackground,
            tagText: vars["--biseo-tag-text"] ?? fallback.tagText,
            link: vars["--biseo-link"] ?? vars["--biseo-accent"] ?? fallback.link,
            codeBackground: vars["--biseo-code-bg"] ?? fallback.codeBackground,
            codeText: vars["--biseo-code-text"] ?? fallback.codeText,
            taskAccent: vars["--biseo-task-accent"] ?? vars["--biseo-accent"] ?? fallback.taskAccent,
            success: vars["--biseo-success"] ?? fallback.success,
            warning: vars["--biseo-warning"] ?? fallback.warning,
            danger: vars["--biseo-danger"] ?? fallback.danger
        )
    }

    private static func stripCSSComments(_ css: String) -> String {
        css.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
    }
}

/// Discovers and manages built-in and community-contributed CSS themes.
public enum ThemeLibrary {
    public static let activeThemeDefaultsKey = "biseo.theme.activeID"

    /// Global directory for user-installed or community `.css` themes (`~/Library/Application Support/Biseo/Themes`).
    public static var userThemesDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Biseo/Themes", isDirectory: true)
    }

    public static func loadAllThemes(vaultRootURL: URL? = nil) -> [BiseoTheme] {
        var themesByID: [String: BiseoTheme] = [:]

        // 1. Built-in bundled CSS themes
        if let themesURL = Bundle.module.url(forResource: "Themes", withExtension: nil) {
            for theme in loadThemes(inDirectory: themesURL, isBuiltIn: true) {
                themesByID[theme.id] = theme
            }
        }
        if themesByID[BiseoTheme.defaultHanji.id] == nil {
            themesByID[BiseoTheme.defaultHanji.id] = .defaultHanji
        }

        // 2. Global user themes (`~/Library/Application Support/Biseo/Themes/*.css`)
        for theme in loadThemes(inDirectory: userThemesDirectory, isBuiltIn: false) {
            themesByID[theme.id] = theme
        }

        // 3. Vault-local themes (`<vault>/.biseo/themes/*.css`)
        if let vaultRootURL {
            let vaultThemes = vaultRootURL.appendingPathComponent(".biseo/themes", isDirectory: true)
            for theme in loadThemes(inDirectory: vaultThemes, isBuiltIn: false) {
                themesByID[theme.id] = theme
            }
        }

        return themesByID.values.sorted { lhs, rhs in
            if lhs.id == BiseoTheme.defaultHanji.id { return true }
            if rhs.id == BiseoTheme.defaultHanji.id { return false }
            if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public static func importThemeCSS(from sourceURL: URL) throws -> BiseoTheme {
        let dir = userThemesDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let destURL = dir.appendingPathComponent(sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        let css = try String(contentsOf: destURL, encoding: .utf8)
        let fallbackID = destURL.deletingPathExtension().lastPathComponent
        return CSSThemeParser.parse(css: css, fallbackID: fallbackID, sourceURL: destURL, isBuiltIn: false)
    }

    public static func loadThemes(inDirectory dir: URL, isBuiltIn: Bool) -> [BiseoTheme] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var loaded: [BiseoTheme] = []
        for url in urls where url.pathExtension.lowercased() == "css" {
            guard let css = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let fallbackID = url.deletingPathExtension().lastPathComponent
            loaded.append(CSSThemeParser.parse(css: css, fallbackID: fallbackID, sourceURL: url, isBuiltIn: isBuiltIn))
        }
        return loaded
    }
}
