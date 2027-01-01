import AppKit
import AVFoundation
import Foundation

/// Custom NSAttributedString keys used by Easy Mode to preserve Markdown semantics losslessly.
public extension NSAttributedString.Key {
    static let biseoWikiLinkTarget = NSAttributedString.Key("biseo.wikiLinkTarget")
    static let biseoExternalLinkURL = NSAttributedString.Key("biseo.externalLinkURL")
    static let biseoImageRelativePath = NSAttributedString.Key("biseo.imageRelativePath")
    static let biseoImageAltText = NSAttributedString.Key("biseo.imageAltText")
    static let biseoVideoRelativePath = NSAttributedString.Key("biseo.videoRelativePath")
    static let biseoVideoTitle = NSAttributedString.Key("biseo.videoTitle")
    static let biseoBlockType = NSAttributedString.Key("biseo.blockType")
    static let biseoCodeInline = NSAttributedString.Key("biseo.codeInline")
}

public enum BiseoBlockType: String, Sendable {
    case paragraph
    case heading1
    case heading2
    case heading3
    case blockquote
    case bulletList
    case numberedList
    case taskOpen
    case taskCompleted
    case codeBlock
}

/// Bidirectional converter between plain Markdown and styled `NSAttributedString` for Easy Mode,
/// plus a lightweight syntax highlighter for Pro Mode.
@MainActor
public enum MarkdownRichTextConverter {
    /// Posted on the main queue when a remote hotlinked image finishes loading into memory.
    /// `notification.object` is the `String` URL that loaded.
    public nonisolated static let remoteImageDidLoadNotification = Notification.Name("biseo.remoteImageDidLoad")

    public static let bodyFont = NSFont.systemFont(ofSize: 15, weight: .regular)
    public static let boldFont = NSFont.systemFont(ofSize: 15, weight: .bold)
    public static let italicFont = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
    public static let h1Font = NSFont.systemFont(ofSize: 26, weight: .bold)
    public static let h2Font = NSFont.systemFont(ofSize: 21, weight: .bold)
    public static let h3Font = NSFont.systemFont(ofSize: 17, weight: .semibold)
    public static let monoFont = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)

    private static let imageLineRegex = try! NSRegularExpression(pattern: #"^!\[([^\]]*)\]\(([^)]+)\)\s*$"#)
    private static let videoLineRegex = try! NSRegularExpression(pattern: #"^!?\[([^\]]*)\]\(([^)]+\.(?:mp4|mov|m4v|webm)(?:\?[^)]*)?)\)\s*$"#, options: [.caseInsensitive])
    public static let videoAttachmentSize = NSSize(width: 520, height: 296)

    /// Normalizes a user-entered external URL string by prepending `https://` or `mailto:` when no scheme is present.
    public static func normalizedExternalURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.contains("://") || lower.hasPrefix("mailto:") || lower.hasPrefix("tel:") {
            return trimmed
        }
        if trimmed.contains("@") && !trimmed.contains("/") && !trimmed.contains(" ") {
            return "mailto:\(trimmed)"
        }
        return "https://\(trimmed)"
    }

    /// Returns a validated external `URL` restricted to safe schemes (`http`, `https`, `mailto`, and `message`).
    /// Blocks potentially unsafe schemes such as `file://`, `javascript:`, or arbitrary custom app handlers.
    public static func safeExternalURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Reject explicit non-allowlisted schemes like `javascript:...` or `data:...` before normalization.
        if let colonIndex = trimmed.firstIndex(of: ":"), !trimmed[..<colonIndex].contains("/"), !trimmed[..<colonIndex].contains(".") {
            let explicitScheme = trimmed[..<colonIndex].lowercased()
            guard explicitScheme == "http" || explicitScheme == "https" || explicitScheme == "mailto" || explicitScheme == "message" else {
                return nil
            }
        }
        let normalized = normalizedExternalURLString(trimmed)
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased() else {
            return nil
        }
        switch scheme {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return nil }
            return url
        case "mailto":
            return url
        case "message":
            guard normalized.lowercased().hasPrefix("message://"),
                  normalized.count > "message://".count else {
                return nil
            }
            return url
        default:
            return nil
        }
    }

    // MARK: - Markdown -> NSAttributedString (Easy Mode)

    public static func attributedString(
        from markdown: String,
        vaultRootURL: URL?,
        fileSystem: VaultFileSystem? = nil,
        theme: BiseoTheme = .defaultHanji
    ) -> NSAttributedString {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let result = NSMutableAttributedString()
        var inCodeFence = false

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }

            if index > 0 && result.length > 0 {
                result.append(NSAttributedString(string: "\n", attributes: defaultParagraphAttributes(theme: theme)))
            }

            if inCodeFence {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: monoFont,
                    .foregroundColor: theme.codeText.nsColor,
                    .backgroundColor: theme.codeBackground.nsColor,
                    .biseoBlockType: BiseoBlockType.codeBlock.rawValue
                ]
                result.append(NSAttributedString(string: line, attributes: attrs))
                continue
            }

            // Embedded video line: [🎬 Title](attachments/foo.mp4) or ![Title](attachments/foo.mp4)
            let nsLine = line as NSString
            if let vidMatch = videoLineRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
                let title = nsLine.substring(with: vidMatch.range(at: 1))
                let path = nsLine.substring(with: vidMatch.range(at: 2))
                result.append(makeVideoAttachmentString(title: title, relativePath: path, vaultRootURL: vaultRootURL, fileSystem: fileSystem))
                continue
            }

            // Embedded image line: ![alt](attachments/foo.png)
            if let imgMatch = imageLineRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
                let alt = nsLine.substring(with: imgMatch.range(at: 1))
                let path = nsLine.substring(with: imgMatch.range(at: 2))
                result.append(makeImageAttachmentString(alt: alt, relativePath: path, vaultRootURL: vaultRootURL, fileSystem: fileSystem))
                continue
            }

            // Headings
            if line.hasPrefix("### ") {
                let content = String(line.dropFirst(4))
                result.append(renderInline(content, baseFont: h3Font, blockType: .heading3, theme: theme))
            } else if line.hasPrefix("## ") {
                let content = String(line.dropFirst(3))
                result.append(renderInline(content, baseFont: h2Font, blockType: .heading2, theme: theme))
            } else if line.hasPrefix("# ") {
                let content = String(line.dropFirst(2))
                result.append(renderInline(content, baseFont: h1Font, blockType: .heading1, theme: theme))
            } else if line.hasPrefix("> ") {
                let content = String(line.dropFirst(2))
                let quote = renderInline(content, baseFont: italicFont, blockType: .blockquote, color: theme.textSecondary.nsColor, theme: theme)
                result.append(quote)
            } else if let range = line.range(of: #"^\s*[-*+]\s+\[ \]\s+"#, options: .regularExpression) {
                let content = String(line[range.upperBound...])
                let rendered = renderInline("☐ " + content, baseFont: bodyFont, blockType: .taskOpen, theme: theme)
                result.append(rendered)
            } else if let range = line.range(of: #"^\s*[-*+]\s+\[[xX]\]\s+"#, options: .regularExpression) {
                let content = String(line[range.upperBound...])
                let rendered = renderInline("☑ " + content, baseFont: bodyFont, blockType: .taskCompleted, color: theme.textMuted.nsColor, theme: theme)
                result.append(rendered)
            } else if let range = line.range(of: #"^\s*[-*+]\s+"#, options: .regularExpression) {
                let content = String(line[range.upperBound...])
                let rendered = renderInline("• " + content, baseFont: bodyFont, blockType: .bulletList, theme: theme)
                result.append(rendered)
            } else if let range = line.range(of: #"^\s*\d+\.\s+"#, options: .regularExpression) {
                let prefix = String(line[range])
                let content = String(line[range.upperBound...])
                let rendered = renderInline(prefix + content, baseFont: bodyFont, blockType: .numberedList, theme: theme)
                result.append(rendered)
            } else {
                result.append(renderInline(line, baseFont: bodyFont, blockType: .paragraph, theme: theme))
            }
        }

        return result
    }

    public static func makeImageAttachmentString(
        alt: String,
        relativePath: String,
        vaultRootURL: URL?,
        fileSystem: VaultFileSystem? = nil
    ) -> NSAttributedString {
        let attachment = NSTextAttachment()
        var loadedImage: NSImage?

        let lower = relativePath.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            if let cached = RemoteImageLoader.shared.cachedImage(for: relativePath) {
                loadedImage = cached
            } else {
                RemoteImageLoader.shared.loadIfNeeded(urlString: relativePath)
            }
        } else if let fileSystem, let data = try? fileSystem.readData(relativePath: relativePath) {
            loadedImage = NSImage(data: data)
        } else if let vaultRootURL {
            let fileURL = vaultRootURL.appendingPathComponent(relativePath)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                loadedImage = NSImage(contentsOf: fileURL)
            }
        }

        if let image = loadedImage {
            applyScaledImage(image, to: attachment)
        } else {
            let placeholder = NSImage(systemSymbolName: "photo", accessibilityDescription: alt) ?? NSImage(size: NSSize(width: 48, height: 48))
            attachment.image = placeholder
        }

        let attrString = NSMutableAttributedString(attachment: attachment)
        attrString.addAttributes([
            .biseoImageRelativePath: relativePath,
            .biseoImageAltText: alt,
            .biseoBlockType: BiseoBlockType.paragraph.rawValue
        ], range: NSRange(location: 0, length: attrString.length))
        return attrString
    }

    /// Updates any in-place `NSTextAttachment` matching `loadedURL` after an async hotlinked image finishes loading.
    @MainActor
    public static func refreshRemoteImageAttachments(in textView: NSTextView, loadedURL: String) {
        guard let storage = textView.textStorage,
              let image = RemoteImageLoader.shared.cachedImage(for: loadedURL) else {
            return
        }

        var updatedRanges: [NSRange] = []
        storage.enumerateAttribute(.biseoImageRelativePath, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let path = value as? String, path == loadedURL else { return }
            if let attachment = storage.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment {
                applyScaledImage(image, to: attachment)
                updatedRanges.append(range)
            }
        }

        guard !updatedRanges.isEmpty else { return }
        if let layoutManager = textView.layoutManager {
            for range in updatedRanges {
                layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                layoutManager.invalidateDisplay(forCharacterRange: range)
            }
        }
        textView.needsDisplay = true
    }

    private static func applyScaledImage(_ image: NSImage, to attachment: NSTextAttachment) {
        let maxWidth: CGFloat = 560
        let copy = (image.copy() as? NSImage) ?? image
        let size = copy.size
        if size.width > maxWidth && size.width > 0 {
            let scale = maxWidth / size.width
            let scaledSize = NSSize(width: maxWidth, height: size.height * scale)
            copy.size = scaledSize
            attachment.bounds = NSRect(origin: .zero, size: scaledSize)
        } else if size.width > 0 && size.height > 0 {
            attachment.bounds = NSRect(origin: .zero, size: size)
        }
        attachment.image = copy
    }

    public static func makeVideoAttachmentString(
        title: String,
        relativePath: String,
        vaultRootURL: URL?,
        fileSystem: VaultFileSystem? = nil
    ) -> NSAttributedString {
        let attachment = NSTextAttachment()
        let size = videoAttachmentSize

        var poster: NSImage?
        if !relativePath.lowercased().hasPrefix("http://"), !relativePath.lowercased().hasPrefix("https://") {
            let resolvedFileURL: URL?
            if let fileSystem {
                resolvedFileURL = fileSystem.readableFileURL(forRelativePath: relativePath)
            } else if let vaultRootURL {
                resolvedFileURL = vaultRootURL.appendingPathComponent(relativePath)
            } else {
                resolvedFileURL = nil
            }
            if let fileURL = resolvedFileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                let asset = AVURLAsset(url: fileURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: size.width * 2, height: size.height * 2)
                if let cgImage = try? generator.copyCGImage(at: .zero, actualTime: nil) {
                    poster = NSImage(cgImage: cgImage, size: size)
                }
            }
        }

        let placeholder = NSImage(size: size)
        placeholder.lockFocus()
        if let poster {
            poster.draw(in: NSRect(origin: .zero, size: size))
        } else {
            NSColor.black.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 8, yRadius: 8).fill()
        }
        placeholder.unlockFocus()

        attachment.image = placeholder
        attachment.bounds = NSRect(origin: .zero, size: size)

        let attrString = NSMutableAttributedString(attachment: attachment)
        attrString.addAttributes([
            .biseoVideoRelativePath: relativePath,
            .biseoVideoTitle: title,
            .biseoBlockType: BiseoBlockType.paragraph.rawValue
        ], range: NSRange(location: 0, length: attrString.length))
        return attrString
    }

    private static func defaultParagraphAttributes(theme: BiseoTheme = .defaultHanji) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 4
        return [
            .font: bodyFont,
            .foregroundColor: theme.text.nsColor,
            .paragraphStyle: style,
            .biseoBlockType: BiseoBlockType.paragraph.rawValue
        ]
    }

    private static func renderInline(
        _ text: String,
        baseFont: NSFont,
        blockType: BiseoBlockType,
        color: NSColor? = nil,
        theme: BiseoTheme = .defaultHanji
    ) -> NSAttributedString {
        let resolvedColor = color ?? theme.text.nsColor
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = blockType == .heading1 || blockType == .heading2 ? 8 : 4
        if blockType == .blockquote {
            style.headIndent = 16
            style.firstLineHeadIndent = 16
        } else if blockType == .bulletList || blockType == .numberedList || blockType == .taskOpen || blockType == .taskCompleted {
            style.headIndent = 18
            style.firstLineHeadIndent = 4
        }

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: resolvedColor,
            .paragraphStyle: style,
            .biseoBlockType: blockType.rawValue
        ]

        let output = NSMutableAttributedString()
        var idx = text.startIndex

        while idx < text.endIndex {
            // WikiLink [[Target]] or [[Target|Alias]]
            if text[idx...].hasPrefix("[[") {
                if let closeRange = text.range(of: "]]", range: text.index(idx, offsetBy: 2)..<text.endIndex) {
                    let inner = String(text[text.index(idx, offsetBy: 2)..<closeRange.lowerBound])
                    let parts = inner.components(separatedBy: "|")
                    let target = parts[0].trimmingCharacters(in: .whitespaces)
                    let label = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : target
                    var attrs = baseAttrs
                    attrs[.foregroundColor] = theme.link.nsColor
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attrs[.biseoWikiLinkTarget] = target
                    if let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                       let url = URL(string: "biseo-note://\(encoded)") {
                        attrs[.link] = url
                    }
                    output.append(NSAttributedString(string: label, attributes: attrs))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // External Markdown Link [label](url)
            if text[idx] == "[" && !text[idx...].hasPrefix("[[") {
                let labelStart = text.index(after: idx)
                if let closeBracket = text.range(of: "](", range: labelStart..<text.endIndex) {
                    let urlStart = closeBracket.upperBound
                    if let closeParen = text.range(of: ")", range: urlStart..<text.endIndex) {
                        let label = String(text[labelStart..<closeBracket.lowerBound])
                        let rawURL = String(text[urlStart..<closeParen.lowerBound]).trimmingCharacters(in: .whitespaces)
                        if !label.isEmpty && !rawURL.isEmpty {
                            var attrs = baseAttrs
                            attrs[.foregroundColor] = theme.link.nsColor
                            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                            attrs[.biseoExternalLinkURL] = rawURL
                            if let url = URL(string: normalizedExternalURLString(rawURL)) {
                                attrs[.link] = url
                            }
                            output.append(NSAttributedString(string: label, attributes: attrs))
                            idx = closeParen.upperBound
                            continue
                        }
                    }
                }
            }

            // Bold **text**
            if text[idx...].hasPrefix("**") {
                let searchStart = text.index(idx, offsetBy: 2)
                if let closeRange = text.range(of: "**", range: searchStart..<text.endIndex) {
                    let inner = String(text[searchStart..<closeRange.lowerBound])
                    var attrs = baseAttrs
                    attrs[.font] = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
                    output.append(NSAttributedString(string: inner, attributes: attrs))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // Strikethrough ~~text~~
            if text[idx...].hasPrefix("~~") {
                let searchStart = text.index(idx, offsetBy: 2)
                if let closeRange = text.range(of: "~~", range: searchStart..<text.endIndex) {
                    let inner = String(text[searchStart..<closeRange.lowerBound])
                    var attrs = baseAttrs
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                    output.append(NSAttributedString(string: inner, attributes: attrs))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // Inline code `text`
            if text[idx] == "`" {
                let searchStart = text.index(after: idx)
                if let closeRange = text.range(of: "`", range: searchStart..<text.endIndex) {
                    let inner = String(text[searchStart..<closeRange.lowerBound])
                    var attrs = baseAttrs
                    attrs[.font] = monoFont
                    attrs[.foregroundColor] = theme.codeText.nsColor
                    attrs[.backgroundColor] = theme.codeBackground.nsColor
                    attrs[.biseoCodeInline] = true
                    output.append(NSAttributedString(string: inner, attributes: attrs))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // Italic *text*
            if text[idx] == "*" {
                let searchStart = text.index(after: idx)
                if searchStart < text.endIndex, text[searchStart] != " ",
                   let closeRange = text.range(of: "*", range: searchStart..<text.endIndex) {
                    let inner = String(text[searchStart..<closeRange.lowerBound])
                    var attrs = baseAttrs
                    attrs[.font] = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
                    output.append(NSAttributedString(string: inner, attributes: attrs))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // Plain character
            let next = text.index(after: idx)
            output.append(NSAttributedString(string: String(text[idx]), attributes: baseAttrs))
            idx = next
        }

        return output
    }

    // MARK: - NSAttributedString -> Markdown (Easy Mode Save)

    public static func markdown(from attributed: NSAttributedString) -> String {
        let fullText = attributed.string as NSString
        if fullText.length == 0 { return "" }

        var lines: [String] = []
        var location = 0
        var inCodeBlock = false

        while location <= fullText.length {
            let lineRange = fullText.lineRange(for: NSRange(location: location, length: 0))
            var contentRange = lineRange
            if contentRange.length > 0 {
                let lastChar = fullText.character(at: contentRange.location + contentRange.length - 1)
                if lastChar == 10 || lastChar == 13 {
                    contentRange.length -= 1
                }
            }

            let lineAttributed = attributed.attributedSubstring(from: contentRange)
            let (mdLine, isCode) = serializeLine(lineAttributed)

            if isCode && !inCodeBlock {
                lines.append("```")
                inCodeBlock = true
            } else if !isCode && inCodeBlock {
                lines.append("```")
                inCodeBlock = false
            }

            lines.append(mdLine)

            let nextLocation = lineRange.location + lineRange.length
            if nextLocation == location || nextLocation >= fullText.length {
                if nextLocation == fullText.length && lineRange.length > 0 {
                    let trailing = fullText.character(at: fullText.length - 1)
                    if trailing == 10 {
                        lines.append("")
                    }
                }
                break
            }
            location = nextLocation
        }

        if inCodeBlock {
            lines.append("```")
        }

        return lines.joined(separator: "\n")
    }

    private static func serializeLine(_ line: NSAttributedString) -> (String, Bool) {
        if line.length == 0 {
            return ("", false)
        }

        // Check if this line is an embedded video attachment
        if let videoPath = line.attribute(.biseoVideoRelativePath, at: 0, effectiveRange: nil) as? String {
            let title = (line.attribute(.biseoVideoTitle, at: 0, effectiveRange: nil) as? String) ?? "🎬 Video"
            return ("[\(title)](\(videoPath))", false)
        }

        // Check if this line is an embedded image attachment
        if let imagePath = line.attribute(.biseoImageRelativePath, at: 0, effectiveRange: nil) as? String {
            let alt = (line.attribute(.biseoImageAltText, at: 0, effectiveRange: nil) as? String) ?? "image"
            return ("![\(alt)](\(imagePath))", false)
        }

        // Determine block type from explicit attribute or font size
        let blockRaw = line.attribute(.biseoBlockType, at: 0, effectiveRange: nil) as? String
        var blockType = blockRaw.flatMap(BiseoBlockType.init(rawValue:)) ?? .paragraph

        if blockType == .paragraph, let font = line.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
            if font.pointSize >= 24 {
                blockType = .heading1
            } else if font.pointSize >= 19 {
                blockType = .heading2
            } else if font.pointSize >= 16.5 {
                blockType = .heading3
            }
        }

        if blockType == .codeBlock {
            return (line.string, true)
        }

        var inlineResult = serializeInlineRuns(line, isHeading: blockType == .heading1 || blockType == .heading2 || blockType == .heading3)

        switch blockType {
        case .heading1:
            return ("# " + inlineResult, false)
        case .heading2:
            return ("## " + inlineResult, false)
        case .heading3:
            return ("### " + inlineResult, false)
        case .blockquote:
            return ("> " + inlineResult, false)
        case .taskOpen:
            if inlineResult.hasPrefix("☐ ") {
                inlineResult = String(inlineResult.dropFirst(2))
            }
            return ("- [ ] " + inlineResult, false)
        case .taskCompleted:
            if inlineResult.hasPrefix("☑ ") {
                inlineResult = String(inlineResult.dropFirst(2))
            }
            return ("- [x] " + inlineResult, false)
        case .bulletList:
            if inlineResult.hasPrefix("• ") {
                inlineResult = String(inlineResult.dropFirst(2))
            }
            return ("- " + inlineResult, false)
        case .numberedList:
            return (inlineResult, false)
        case .paragraph, .codeBlock:
            // Also convert user-typed visual checkboxes back to Markdown tasks
            if inlineResult.hasPrefix("☐ ") {
                return ("- [ ] " + String(inlineResult.dropFirst(2)), false)
            }
            if inlineResult.hasPrefix("☑ ") {
                return ("- [x] " + String(inlineResult.dropFirst(2)), false)
            }
            if inlineResult.hasPrefix("• ") {
                return ("- " + String(inlineResult.dropFirst(2)), false)
            }
            return (inlineResult, false)
        }
    }

    private static func serializeInlineRuns(_ line: NSAttributedString, isHeading: Bool) -> String {
        var output = ""
        let fullRange = NSRange(location: 0, length: line.length)

        line.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            let text = (line.string as NSString).substring(with: range)
            if text.isEmpty { return }

            if let videoPath = attrs[.biseoVideoRelativePath] as? String {
                let title = (attrs[.biseoVideoTitle] as? String) ?? "🎬 Video"
                output += "[\(title)](\(videoPath))"
                return
            }

            if let imagePath = attrs[.biseoImageRelativePath] as? String {
                let alt = (attrs[.biseoImageAltText] as? String) ?? "image"
                output += "![\(alt)](\(imagePath))"
                return
            }

            if let target = attrs[.biseoWikiLinkTarget] as? String {
                if text == target {
                    output += "[[\(target)]]"
                } else {
                    output += "[[\(target)|\(text)]]"
                }
                return
            }

            if let externalURL = attrs[.biseoExternalLinkURL] as? String {
                output += "[\(text)](\(externalURL))"
                return
            }

            if let linkURL = attrs[.link] as? URL, linkURL.scheme != "biseo-note" {
                output += "[\(text)](\(linkURL.absoluteString))"
                return
            }

            if (attrs[.biseoCodeInline] as? Bool) == true {
                output += "`\(text)`"
                return
            }

            var formatted = text
            let font = attrs[.font] as? NSFont
            let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
            let isBold = !isHeading && traits.contains(.boldFontMask)
            let isItalic = traits.contains(.italicFontMask)
            let isStrike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0

            if isBold { formatted = "**\(formatted)**" }
            if isItalic { formatted = "*\(formatted)*" }
            if isStrike { formatted = "~~\(formatted)~~" }
            output += formatted
        }
        return output
    }

    // MARK: - Pro Mode Syntax Highlighting

    private static let proHeadingRegex = try! NSRegularExpression(pattern: #"^(#{1,6})\s+(.*)$"#, options: [.anchorsMatchLines])
    private static let proBoldRegex = try! NSRegularExpression(pattern: #"\*\*([^*]+)\*\*"#)
    private static let proCodeRegex = try! NSRegularExpression(pattern: #"`([^`]+)`"#)
    private static let proWikiLinkRegex = try! NSRegularExpression(pattern: #"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#)
    private static let proExternalLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[([^\]]+)\]\(([^)\s]+)\)"#)
    private static let proTagRegex = try! NSRegularExpression(pattern: #"(?:^|[\s(])(#[A-Za-z][A-Za-z0-9_/-]*)"#, options: [.anchorsMatchLines])
    private static let proTaskRegex = try! NSRegularExpression(pattern: #"^(\s*[-*+]\s+\[[ xX]\])"#, options: [.anchorsMatchLines])
    private static let proImageRegex = try! NSRegularExpression(pattern: #"!\[[^\]]*\]\([^)]+\)"#)

    public static func applyProSyntaxHighlighting(to storage: NSTextStorage, theme: BiseoTheme = .defaultHanji) {
        let fullText = storage.string
        let fullRange = NSRange(location: 0, length: (fullText as NSString).length)
        guard fullRange.length > 0 else { return }

        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4

        storage.beginEditing()
        storage.setAttributes([
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: theme.text.nsColor,
            .paragraphStyle: style
        ], range: fullRange)

        // Headings
        for match in proHeadingRegex.matches(in: fullText, range: fullRange) {
            let hashCount = match.range(at: 1).length
            let size: CGFloat = hashCount == 1 ? 22 : (hashCount == 2 ? 18 : 16)
            storage.addAttributes([
                .font: NSFont.monospacedSystemFont(ofSize: size, weight: .bold),
                .foregroundColor: theme.text.nsColor
            ], range: match.range)
            storage.addAttribute(.foregroundColor, value: theme.textMuted.nsColor, range: match.range(at: 1))
        }

        // Bold
        for match in proBoldRegex.matches(in: fullText, range: fullRange) {
            storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 14, weight: .bold), range: match.range)
        }

        // Inline code
        for match in proCodeRegex.matches(in: fullText, range: fullRange) {
            storage.addAttributes([
                .backgroundColor: theme.codeBackground.nsColor,
                .foregroundColor: theme.codeText.nsColor
            ], range: match.range)
        }

        // Wiki-links (clickable!)
        for match in proWikiLinkRegex.matches(in: fullText, range: fullRange) {
            let target = (fullText as NSString).substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: theme.link.nsColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .biseoWikiLinkTarget: target
            ]
            if let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let url = URL(string: "biseo-note://\(encoded)") {
                attrs[.link] = url
            }
            storage.addAttributes(attrs, range: match.range)
        }

        // External Markdown links [label](url) (clickable!)
        for match in proExternalLinkRegex.matches(in: fullText, range: fullRange) {
            let rawURL = (fullText as NSString).substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: theme.link.nsColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .biseoExternalLinkURL: rawURL
            ]
            if let url = URL(string: normalizedExternalURLString(rawURL)) {
                attrs[.link] = url
            }
            storage.addAttributes(attrs, range: match.range)
        }

        // Tags
        for match in proTagRegex.matches(in: fullText, range: fullRange) {
            storage.addAttributes([
                .foregroundColor: theme.tagText.nsColor,
                .backgroundColor: theme.tagBackground.nsColor,
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .medium)
            ], range: match.range(at: 1))
        }

        // Tasks
        for match in proTaskRegex.matches(in: fullText, range: fullRange) {
            storage.addAttributes([
                .foregroundColor: theme.taskAccent.nsColor,
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .semibold)
            ], range: match.range(at: 1))
        }

        // Images
        for match in proImageRegex.matches(in: fullText, range: fullRange) {
            storage.addAttribute(.foregroundColor, value: theme.accentSoft.nsColor, range: match.range)
        }

        storage.endEditing()
    }
}

/// In-memory cache and async loader for hotlinked remote images (never persists remote images to disk).
private final class RemoteImageLoader: @unchecked Sendable {
    static let shared = RemoteImageLoader()

    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var inFlight: Set<String> = []

    private init() {
        cache.countLimit = 64
    }

    func cachedImage(for urlString: String) -> NSImage? {
        cache.object(forKey: urlString as NSString)
    }

    func loadIfNeeded(urlString: String) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return
        }

        let shouldStart: Bool = lock.withLock {
            if cache.object(forKey: urlString as NSString) != nil || inFlight.contains(urlString) {
                return false
            }
            inFlight.insert(urlString)
            return true
        }
        guard shouldStart else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            defer {
                _ = self.lock.withLock {
                    self.inFlight.remove(urlString)
                }
            }

            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data,
                  let image = NSImage(data: data) else {
                return
            }

            self.cache.setObject(image, forKey: urlString as NSString)
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: MarkdownRichTextConverter.remoteImageDidLoadNotification,
                    object: urlString
                )
            }
        }.resume()
    }
}
