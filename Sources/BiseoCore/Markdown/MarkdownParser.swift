import Foundation

/// Parsed frontmatter + body split.
public struct ParsedMarkdown: Sendable {
    public let title: String?
    public let frontmatterTags: [String]
    public let body: String
    public let bodyStartLineIndex: Int
    public let inlineTags: [String]
    public let outgoingLinks: [WikiLink]
    public let tasks: [TaskItem]
}

/// Pure Swift Markdown metadata, tag, wiki-link, and task parser.
public enum MarkdownParser {
    private static let wikiLinkRegex = try! NSRegularExpression(pattern: #"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#)
    private static let inlineTagRegex = try! NSRegularExpression(pattern: #"(?:^|[\s(])#([A-Za-z][A-Za-z0-9_/-]*)"#)
    private static let taskLineRegex = try! NSRegularExpression(pattern: #"^\s*[-*+]\s+\[([ xX])\]\s+(.*)$"#)
    private static let dueDateRegex = try! NSRegularExpression(pattern: #"(?:@|due:)(\d{4}-\d{2}-\d{2})\b"#)

    public static func parse(
        rawContent: String,
        relativePath: String,
        fallbackTitle: String
    ) -> ParsedMarkdown {
        let (frontmatterTitle, frontmatterTags, body, bodyStartLine) = splitFrontmatter(rawContent)
        let leadingHeading = extractLeadingHeading(from: body)
        let effectiveTitle = (frontmatterTitle?.isEmpty == false) ? frontmatterTitle : leadingHeading
        let resolvedTitle = effectiveTitle ?? fallbackTitle

        let inlineTags = extractInlineTags(from: body)
        let combinedNoteTags = deduplicatedSorted(frontmatterTags + inlineTags)
        let links = extractWikiLinks(from: body)
        let tasks = extractTasks(
            from: rawContent,
            bodyStartLine: bodyStartLine,
            noteRelativePath: relativePath,
            noteTitle: resolvedTitle,
            noteTags: combinedNoteTags
        )

        return ParsedMarkdown(
            title: effectiveTitle,
            frontmatterTags: deduplicatedSorted(frontmatterTags),
            body: body,
            bodyStartLineIndex: bodyStartLine,
            inlineTags: inlineTags,
            outgoingLinks: links,
            tasks: tasks
        )
    }

    /// Extracts the leading H1 heading (`# Title`) if it is the first non-empty line of the body.
    public static func extractLeadingHeading(from body: String) -> String? {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("# ") {
                let heading = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                return heading.isEmpty ? nil : heading
            }
            return nil
        }
        return nil
    }

    /// Replaces the leading H1 heading (`# ...`) if it is the first non-empty line of the body.
    /// Returns the body unchanged if it does not begin with an H1 heading.
    public static func replacingLeadingHeading(in body: String, with newTitle: String) -> String {
        let cleanTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return body }
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("# ") || trimmed == "#" {
                lines[idx] = "# \(cleanTitle)"
                return lines.joined(separator: "\n")
            }
            break
        }
        return body
    }

    public static func splitFrontmatter(_ rawContent: String) -> (title: String?, tags: [String], body: String, bodyStartLine: Int) {
        let normalized = rawContent.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, [], normalized, 0)
        }

        var closingIndex: Int?
        for idx in 1..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = idx
                break
            }
        }

        guard let endIdx = closingIndex else {
            return (nil, [], normalized, 0)
        }

        let frontmatterLines = Array(lines[1..<endIdx])
        var title: String?
        var tags: [String] = []
        var inTagsList = false

        for line in frontmatterLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if inTagsList {
                if trimmed.hasPrefix("- ") {
                    let value = String(trimmed.dropFirst(2))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    let normalizedTag = TagNormalizer.normalize(value)
                    if !normalizedTag.isEmpty {
                        tags.append(normalizedTag)
                    }
                    continue
                } else {
                    inTagsList = false
                }
            }

            if trimmed.lowercased().hasPrefix("title:") {
                let value = String(trimmed.dropFirst("title:".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !value.isEmpty {
                    title = value
                }
            } else if trimmed.lowercased().hasPrefix("tags:") {
                let remainder = String(trimmed.dropFirst("tags:".count)).trimmingCharacters(in: .whitespaces)
                if remainder.isEmpty {
                    inTagsList = true
                } else if remainder.hasPrefix("[") && remainder.hasSuffix("]") {
                    let inner = String(remainder.dropFirst().dropLast())
                    for part in inner.components(separatedBy: ",") {
                        let cleaned = part.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                        let normalizedTag = TagNormalizer.normalize(cleaned)
                        if !normalizedTag.isEmpty {
                            tags.append(normalizedTag)
                        }
                    }
                } else {
                    for part in remainder.components(separatedBy: CharacterSet(charactersIn: ", ")) {
                        let normalizedTag = TagNormalizer.normalize(part)
                        if !normalizedTag.isEmpty {
                            tags.append(normalizedTag)
                        }
                    }
                }
            }
        }

        let bodyLines = Array(lines.dropFirst(endIdx + 1))
        var body = bodyLines.joined(separator: "\n")
        var bodyStartLine = endIdx + 1
        if body.hasPrefix("\n") {
            body.removeFirst()
            bodyStartLine += 1
        }
        return (title, tags, body, bodyStartLine)
    }

    /// Reconstructs raw Markdown file content with updated YAML frontmatter tags while preserving the body.
    public static func serialize(title: String? = nil, frontmatterTags: [String], body: String) -> String {
        let cleanTags = deduplicatedSorted(frontmatterTags)
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanTags.isEmpty && (cleanTitle == nil || cleanTitle!.isEmpty) {
            return body
        }

        var lines: [String] = ["---"]
        if let cleanTitle, !cleanTitle.isEmpty {
            let escaped = cleanTitle.replacingOccurrences(of: "\"", with: "\\\"")
            lines.append("title: \"\(escaped)\"")
        }
        if !cleanTags.isEmpty {
            lines.append("tags: [\(cleanTags.joined(separator: ", "))]")
        }
        lines.append("---")
        lines.append("")
        lines.append(body)
        return lines.joined(separator: "\n")
    }

    public static func extractInlineTags(from markdown: String) -> [String] {
        var tags: [String] = []
        var inCodeFence = false
        let lines = markdown.components(separatedBy: "\n")

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }
            if inCodeFence { continue }

            // Strip inline code spans so `#not-a-tag` in backticks is ignored.
            let strippedLine = stripInlineCode(from: line)
            let nsLine = strippedLine as NSString
            let matches = inlineTagRegex.matches(in: strippedLine, range: NSRange(location: 0, length: nsLine.length))
            for match in matches {
                if match.numberOfRanges > 1 {
                    let raw = nsLine.substring(with: match.range(at: 1))
                    let normalized = TagNormalizer.normalize(raw)
                    if !normalized.isEmpty {
                        tags.append(normalized)
                    }
                }
            }
        }
        return deduplicatedSorted(tags)
    }

    /// Removes inline `#tag` occurrences matching `tag` (case-insensitively) from Markdown body text
    /// while leaving fenced code blocks, inline code spans, and unrelated text untouched.
    public static func removingInlineTag(_ tag: String, from markdown: String) -> String {
        let target = TagNormalizer.normalize(tag)
        guard !target.isEmpty else { return markdown }

        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var resultLines: [String] = []
        resultLines.reserveCapacity(lines.count)
        var inCodeFence = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                resultLines.append(line)
                continue
            }
            if inCodeFence {
                resultLines.append(line)
                continue
            }
            resultLines.append(removingInlineTagFromLine(target, line: line))
        }

        return resultLines.joined(separator: "\n")
    }

    private static func removingInlineTagFromLine(_ target: String, line: String) -> String {
        // Split line into alternating non-code and inline-code (`...`) segments so backticked tags are untouched.
        var output = ""
        var current = ""
        var inTicks = false

        for ch in line {
            if ch == "`" {
                if !inTicks {
                    output.append(removingInlineTagFromPlainSegment(target, segment: current, isStartOfLine: output.isEmpty))
                    current = "`"
                    inTicks = true
                } else {
                    current.append("`")
                    output.append(current)
                    current = ""
                    inTicks = false
                }
            } else {
                current.append(ch)
            }
        }

        if !current.isEmpty {
            if inTicks {
                output.append(current)
            } else {
                output.append(removingInlineTagFromPlainSegment(target, segment: current, isStartOfLine: output.isEmpty))
            }
        }

        return output
    }

    private static func removingInlineTagFromPlainSegment(_ target: String, segment: String, isStartOfLine: Bool) -> String {
        let nsSegment = segment as NSString
        let matches = inlineTagRegex.matches(in: segment, range: NSRange(location: 0, length: nsSegment.length))
        guard !matches.isEmpty else { return segment }

        var mutable = segment
        // Apply replacements from back to front so NSRanges remain valid.
        for match in matches.reversed() {
            guard match.numberOfRanges > 1 else { continue }
            let rawTag = nsSegment.substring(with: match.range(at: 1))
            guard TagNormalizer.normalize(rawTag) == target else { continue }

            let fullRange = match.range
            let fullMatchString = nsSegment.substring(with: fullRange)
            var removeLocation = fullRange.location
            var removeLength = fullRange.length

            if fullMatchString.hasPrefix("(") {
                // Keep the opening parenthesis; remove only `#tag`.
                removeLocation += 1
                removeLength -= 1
            } else if fullMatchString.hasPrefix("#") {
                // Tag at start of segment; also trim a single trailing space if present.
                let afterIndex = removeLocation + removeLength
                if afterIndex < (mutable as NSString).length {
                    let nextChar = (mutable as NSString).substring(with: NSRange(location: afterIndex, length: 1))
                    if nextChar == " " || nextChar == "\t" {
                        removeLength += 1
                    }
                }
            } else {
                // Preceded by whitespace: if this is the only leading whitespace at line start, keep indentation unless nothing precedes it.
                if isStartOfLine && removeLocation == 0 {
                    let afterIndex = removeLocation + removeLength
                    if afterIndex < (mutable as NSString).length {
                        let nextChar = (mutable as NSString).substring(with: NSRange(location: afterIndex, length: 1))
                        if nextChar == " " || nextChar == "\t" {
                            removeLocation += 1
                        }
                    }
                }
            }

            let removalRange = NSRange(location: removeLocation, length: removeLength)
            mutable = (mutable as NSString).replacingCharacters(in: removalRange, with: "")
        }

        return mutable
    }

    public static func extractWikiLinks(from markdown: String) -> [WikiLink] {
        var results: [WikiLink] = []
        var seen = Set<String>()
        let nsText = markdown as NSString
        let matches = wikiLinkRegex.matches(in: markdown, range: NSRange(location: 0, length: nsText.length))

        for match in matches {
            let raw = nsText.substring(with: match.range)
            let target = nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let alias: String?
            if match.range(at: 2).location != NSNotFound {
                alias = nsText.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                alias = nil
            }
            guard !target.isEmpty else { continue }
            let key = "\(target.lowercased())|\(alias ?? "")"
            if seen.insert(key).inserted {
                results.append(WikiLink(rawMatch: raw, target: target, alias: alias))
            }
        }
        return results
    }

    public static func extractTasks(
        from rawContent: String,
        bodyStartLine: Int,
        noteRelativePath: String,
        noteTitle: String,
        noteTags: [String]
    ) -> [TaskItem] {
        let normalized = rawContent.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var tasks: [TaskItem] = []
        var inCodeFence = false

        for idx in bodyStartLine..<lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }
            if inCodeFence { continue }

            let nsLine = line as NSString
            guard let match = taskLineRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) else {
                continue
            }

            let stateStr = nsLine.substring(with: match.range(at: 1))
            let isCompleted = stateStr.lowercased() == "x"
            let text = nsLine.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let inlineTags = extractInlineTags(from: text)
            let allTags = deduplicatedSorted(noteTags + inlineTags)

            var dueDate: String?
            let nsTask = text as NSString
            if let dueMatch = dueDateRegex.firstMatch(in: text, range: NSRange(location: 0, length: nsTask.length)) {
                dueDate = nsTask.substring(with: dueMatch.range(at: 1))
            }

            tasks.append(
                TaskItem(
                    id: "\(noteRelativePath)::\(idx)",
                    noteRelativePath: noteRelativePath,
                    noteTitle: noteTitle,
                    lineIndex: idx,
                    text: text,
                    isCompleted: isCompleted,
                    inlineTags: inlineTags,
                    allTags: allTags,
                    dueDate: dueDate
                )
            )
        }
        return tasks
    }

    /// Toggles the checkbox state on a specific line of a Markdown document in-place.
    public static func togglingTask(in rawContent: String, atLine lineIndex: Int) -> String {
        let normalized = rawContent.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        guard lineIndex >= 0 && lineIndex < lines.count else { return rawContent }

        let line = lines[lineIndex]
        if let range = line.range(of: "[ ]") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "[x]")
        } else if let range = line.range(of: "[x]") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "[ ]")
        } else if let range = line.range(of: "[X]") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "[ ]")
        }
        return lines.joined(separator: "\n")
    }

    private static func stripInlineCode(from line: String) -> String {
        var result = ""
        var inTicks = false
        for ch in line {
            if ch == "`" {
                inTicks.toggle()
            } else if !inTicks {
                result.append(ch)
            }
        }
        return result
    }

    private static func deduplicatedSorted(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let norm = TagNormalizer.normalize(item)
            if !norm.isEmpty && seen.insert(norm).inserted {
                result.append(norm)
            }
        }
        return result.sorted()
    }
}
