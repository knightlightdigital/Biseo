import Foundation

/// Abstract backend for reading emails from Apple Mail (enables unit testing with mocks).
public protocol MailBackend: Sendable {
    /// Checks whether Apple Mail is running and Automation permission is granted.
    /// Returns a human-readable connection status string.
    func checkConnection() async throws -> String

    /// Lists available mailboxes (folders) in Apple Mail.
    func fetchMailboxes() async throws -> [MailMailbox]

    /// Fetches the currently selected message(s) in Apple Mail.
    /// When `includeAttachments` is `true`, exports attachments to temporary files on disk.
    func fetchSelectedEmails(includeAttachments: Bool) async throws -> [CapturedEmail]

    /// Fetches up to `limit` newest messages from a specific Apple Mail mailbox (watched folder).
    func fetchEmails(
        inMailbox mailboxName: String,
        accountName: String?,
        limit: Int,
        includeAttachments: Bool
    ) async throws -> [CapturedEmail]
}

/// Production Apple Mail backend powered by macOS Apple Events via `/usr/bin/osascript`.
public struct AppleMailBackend: MailBackend, Sendable {
    private static let messageDelimiter = "<<<BISEO_MAIL_MSG_7F3A>>>"
    private static let fieldDelimiter = "<<<BISEO_MAIL_FLD_7F3A>>>"
    private static let listDelimiter = "<<<BISEO_MAIL_LST_7F3A>>>"
    private static let attachmentDelimiter = "<<<BISEO_MAIL_ATT_7F3A>>>"
    private static let attachmentMetaDelimiter = "<<<BISEO_MAIL_AMETA_7F3A>>>"

    public init() {}

    public func checkConnection() async throws -> String {
        let script = """
        if application "Mail" is not running then
            return "NOT_RUNNING"
        end if
        tell application "Mail"
            set sel to selection
            set selCount to count of sel
            return "CONNECTED:" & (selCount as string)
        end tell
        """

        let output = try await runAppleScript(script, arguments: [])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if output == "NOT_RUNNING" {
            throw MailPluginError.mailNotRunning
        }
        if output.hasPrefix("CONNECTED:") {
            let countStr = String(output.dropFirst("CONNECTED:".count))
            let count = Int(countStr) ?? 0
            if count == 0 {
                return "Connected to Apple Mail (no message selected)."
            } else if count == 1 {
                return "Connected to Apple Mail (1 message selected)."
            } else {
                return "Connected to Apple Mail (\(count) messages selected)."
            }
        }
        return "Connected to Apple Mail."
    }

    public func fetchMailboxes() async throws -> [MailMailbox] {
        let script = """
        on joinList(itemsList, sep)
            set prevTIDs to AppleScript's text item delimiters
            set AppleScript's text item delimiters to sep
            set joined to itemsList as string
            set AppleScript's text item delimiters to prevTIDs
            return joined
        end joinList

        if application "Mail" is not running then
            return "NOT_RUNNING"
        end if

        set msgSep to "\(Self.messageDelimiter)"
        set fldSep to "\(Self.fieldDelimiter)"

        tell application "Mail"
            set mailboxRecords to {}
            try
                repeat with mb in mailboxes
                    try
                        set mbName to (name of mb) as string
                        if mbName is not "" then
                            set end of mailboxRecords to ("" & fldSep & mbName)
                        end if
                    end try
                end repeat
            end try

            try
                repeat with acct in accounts
                    set acctName to ""
                    try
                        set acctName to (name of acct) as string
                    end try
                    try
                        repeat with mb in mailboxes of acct
                            try
                                set mbName to (name of mb) as string
                                if mbName is not "" then
                                    set end of mailboxRecords to (acctName & fldSep & mbName)
                                end if
                            end try
                        end repeat
                    end try
                end repeat
            end try

            return my joinList(mailboxRecords, msgSep)
        end tell
        """

        let output = try await runAppleScript(script, arguments: [])
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "NOT_RUNNING" {
            throw MailPluginError.mailNotRunning
        }
        return Self.parseMailboxesOutput(output)
    }

    public func fetchSelectedEmails(includeAttachments: Bool) async throws -> [CapturedEmail] {
        var tempExportDir: URL?
        if includeAttachments {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("biseo-mail-attachments-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            tempExportDir = dir
        }

        let exportDirPath = tempExportDir?.path ?? ""
        let script = Self.fetchSelectedMessagesScript()

        let output: String
        do {
            output = try await runAppleScript(script, arguments: [exportDirPath])
        } catch {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            throw error
        }

        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "NOT_RUNNING" {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            throw MailPluginError.mailNotRunning
        }
        if trimmed == "NO_SELECTION" || trimmed.isEmpty {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            throw MailPluginError.noSelectedMessages
        }

        let emails = Self.parseMessagesOutput(output)
        if emails.isEmpty {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            throw MailPluginError.noSelectedMessages
        }
        return emails
    }

    public func fetchEmails(
        inMailbox mailboxName: String,
        accountName: String?,
        limit: Int,
        includeAttachments: Bool
    ) async throws -> [CapturedEmail] {
        let cleanMailbox = mailboxName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMailbox.isEmpty else {
            throw MailPluginError.watchedMailboxNotConfigured
        }

        var tempExportDir: URL?
        if includeAttachments {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("biseo-mail-attachments-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            tempExportDir = dir
        }

        let exportDirPath = tempExportDir?.path ?? ""
        let clampedLimit = min(max(limit, 1), 200)
        let script = Self.fetchMailboxMessagesScript()

        let output: String
        do {
            output = try await runAppleScript(
                script,
                arguments: [
                    cleanMailbox,
                    accountName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    String(clampedLimit),
                    exportDirPath
                ]
            )
        } catch {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            throw error
        }

        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "NOT_RUNNING" {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            throw MailPluginError.mailNotRunning
        }
        if trimmed == "MAILBOX_NOT_FOUND" {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            let display = (accountName?.isEmpty == false) ? "\(accountName!) / \(cleanMailbox)" : cleanMailbox
            throw MailPluginError.mailboxNotFound(display)
        }
        if trimmed == "EMPTY_MAILBOX" || trimmed.isEmpty {
            if let tempExportDir {
                try? FileManager.default.removeItem(at: tempExportDir)
            }
            return []
        }

        let emails = Self.parseMessagesOutput(output)
        if emails.isEmpty, let tempExportDir {
            try? FileManager.default.removeItem(at: tempExportDir)
        }
        return emails
    }

    // MARK: - AppleScript Construction & Parsing

    private static var sharedAppleScriptHelpers: String {
        """
        on pad2(n)
            set s to (n as integer) as string
            if (length of s) < 2 then return "0" & s
            return s
        end pad2

        on formatLocalDate(d)
            if d is missing value then return ""
            try
                set y to (year of d) as string
                set mo to my pad2(month of d as integer)
                set da to my pad2(day of d)
                set hr to my pad2(hours of d)
                set mn to my pad2(minutes of d)
                set sc to my pad2(seconds of d)
                return y & "-" & mo & "-" & da & "T" & hr & ":" & mn & ":" & sc
            on error
                return ""
            end try
        end formatLocalDate

        on sanitizeFilename(rawName)
            set cleaned to rawName as string
            set AppleScript's text item delimiters to "/"
            set parts to text items of cleaned
            set AppleScript's text item delimiters to "-"
            set cleaned to parts as string
            set AppleScript's text item delimiters to ":"
            set parts to text items of cleaned
            set AppleScript's text item delimiters to "-"
            set cleaned to parts as string
            set AppleScript's text item delimiters to ""
            if cleaned is "" then return "attachment"
            return cleaned
        end sanitizeFilename

        on joinList(itemsList, sep)
            set prevTIDs to AppleScript's text item delimiters
            set AppleScript's text item delimiters to sep
            set joined to itemsList as string
            set AppleScript's text item delimiters to prevTIDs
            return joined
        end joinList

        on serializeMessage(msg, msgIndex, exportDir, fldSep, lstSep, attSep, attMetaSep)
            tell application "Mail"
                set msgID to ""
                try
                    set msgID to (message id of msg) as string
                end try

                set subj to ""
                try
                    set subj to (subject of msg) as string
                end try

                set sndr to ""
                try
                    set sndr to (sender of msg) as string
                end try

                set toList to {}
                try
                    repeat with r in to recipients of msg
                        set rAddr to ""
                        set rName to ""
                        try
                            set rAddr to (address of r) as string
                        end try
                        try
                            set rName to (name of r) as string
                        end try
                        if rName is not "" and rAddr is not "" and rName is not rAddr then
                            set end of toList to (rName & " <" & rAddr & ">")
                        else if rAddr is not "" then
                            set end of toList to rAddr
                        else if rName is not "" then
                            set end of toList to rName
                        end if
                    end repeat
                end try

                set ccList to {}
                try
                    repeat with r in cc recipients of msg
                        set rAddr to ""
                        set rName to ""
                        try
                            set rAddr to (address of r) as string
                        end try
                        try
                            set rName to (name of r) as string
                        end try
                        if rName is not "" and rAddr is not "" and rName is not rAddr then
                            set end of ccList to (rName & " <" & rAddr & ">")
                        else if rAddr is not "" then
                            set end of ccList to rAddr
                        else if rName is not "" then
                            set end of ccList to rName
                        end if
                    end repeat
                end try

                set recvStr to ""
                try
                    set recvStr to my formatLocalDate(date received of msg)
                end try

                set sentStr to ""
                try
                    set sentStr to my formatLocalDate(date sent of msg)
                end try

                set mboxName to ""
                set acctName to ""
                try
                    set mb to mailbox of msg
                    set mboxName to (name of mb) as string
                    try
                        set acctName to (name of account of mb) as string
                    end try
                end try

                set bodyStr to ""
                try
                    set bodyStr to (content of msg) as string
                end try

                set attRecords to {}
                if exportDir is not "" then
                    try
                        set atts to mail attachments of msg
                        set attIdx to 0
                        repeat with att in atts
                            set attIdx to attIdx + 1
                            set attName to "attachment"
                            set attMime to ""
                            try
                                set attName to (name of att) as string
                            end try
                            try
                                set attMime to (MIME type of att) as string
                            end try
                            set safeName to my sanitizeFilename(attName)
                            set destPosix to exportDir & "/" & (msgIndex as string) & "_" & (attIdx as string) & "_" & safeName
                            set savedPath to ""
                            try
                                save att in (POSIX file destPosix)
                                set savedPath to destPosix
                            end try
                            set end of attRecords to (attName & attMetaSep & attMime & attMetaSep & savedPath)
                        end repeat
                    end try
                end if

                set fieldsList to {msgID, subj, sndr, my joinList(toList, lstSep), my joinList(ccList, lstSep), recvStr, sentStr, mboxName, acctName, bodyStr, my joinList(attRecords, attSep)}
                return my joinList(fieldsList, fldSep)
            end tell
        end serializeMessage
        """
    }

    private static func fetchSelectedMessagesScript() -> String {
        """
        \(sharedAppleScriptHelpers)

        on run argv
            set exportDir to ""
            if (count of argv) > 0 then
                set exportDir to item 1 of argv
            end if

            if application "Mail" is not running then
                return "NOT_RUNNING"
            end if

            set msgSep to "\(Self.messageDelimiter)"
            set fldSep to "\(Self.fieldDelimiter)"
            set lstSep to "\(Self.listDelimiter)"
            set attSep to "\(Self.attachmentDelimiter)"
            set attMetaSep to "\(Self.attachmentMetaDelimiter)"

            tell application "Mail"
                set sel to selection
                if (count of sel) is 0 then
                    return "NO_SELECTION"
                end if

                set outputRecords to {}
                set msgIndex to 0
                repeat with msg in sel
                    set msgIndex to msgIndex + 1
                    set end of outputRecords to my serializeMessage(msg, msgIndex, exportDir, fldSep, lstSep, attSep, attMetaSep)
                end repeat

                return my joinList(outputRecords, msgSep)
            end tell
        end run
        """
    }

    private static func fetchMailboxMessagesScript() -> String {
        """
        \(sharedAppleScriptHelpers)

        on run argv
            set targetMailboxName to item 1 of argv
            set targetAccountName to item 2 of argv
            set maxCount to (item 3 of argv) as integer
            set exportDir to item 4 of argv

            if application "Mail" is not running then
                return "NOT_RUNNING"
            end if

            set msgSep to "\(Self.messageDelimiter)"
            set fldSep to "\(Self.fieldDelimiter)"
            set lstSep to "\(Self.listDelimiter)"
            set attSep to "\(Self.attachmentDelimiter)"
            set attMetaSep to "\(Self.attachmentMetaDelimiter)"

            tell application "Mail"
                set targetMB to missing value

                if targetAccountName is not "" then
                    try
                        set targetMB to mailbox targetMailboxName of account targetAccountName
                    end try
                else
                    try
                        set targetMB to mailbox targetMailboxName
                    end try
                    if targetMB is missing value then
                        repeat with acct in accounts
                            try
                                set candidateMB to mailbox targetMailboxName of acct
                                set targetMB to candidateMB
                                exit repeat
                            end try
                        end repeat
                    end if
                end if

                if targetMB is missing value then
                    return "MAILBOX_NOT_FOUND"
                end if

                set totalCount to count of messages of targetMB
                if totalCount is 0 then
                    return "EMPTY_MAILBOX"
                end if

                set fetchCount to totalCount
                if fetchCount > maxCount then
                    set fetchCount to maxCount
                end if

                set outputRecords to {}
                repeat with i from 1 to fetchCount
                    set msg to message i of targetMB
                    set end of outputRecords to my serializeMessage(msg, i, exportDir, fldSep, lstSep, attSep, attMetaSep)
                end repeat

                return my joinList(outputRecords, msgSep)
            end tell
        end run
        """
    }

    internal static func parseMailboxesOutput(_ output: String) -> [MailMailbox] {
        var seen = Set<String>()
        var results: [MailMailbox] = []

        for raw in output.components(separatedBy: messageDelimiter) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let fields = raw.components(separatedBy: fieldDelimiter)
            guard fields.count >= 2 else { continue }

            let account = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let name = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let mailbox = MailMailbox(name: name, accountName: account.isEmpty ? nil : account)
            if seen.insert(mailbox.id).inserted {
                results.append(mailbox)
            }
        }

        return results.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    internal static func parseMessagesOutput(_ output: String) -> [CapturedEmail] {
        let localDateFormatter = DateFormatter()
        localDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        localDateFormatter.timeZone = .current
        localDateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"

        let rawMessages = output.components(separatedBy: messageDelimiter)
        var results: [CapturedEmail] = []

        for rawMsg in rawMessages {
            let trimmedMsg = rawMsg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedMsg.isEmpty else { continue }
            let fields = rawMsg.components(separatedBy: fieldDelimiter)
            guard fields.count >= 10 else { continue }

            let messageID = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let subject = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let sender = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let recipients = fields[3]
                .components(separatedBy: listDelimiter)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let ccRecipients = fields[4]
                .components(separatedBy: listDelimiter)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let dateReceived = localDateFormatter.date(from: fields[5].trimmingCharacters(in: .whitespacesAndNewlines))
            let dateSent = localDateFormatter.date(from: fields[6].trimmingCharacters(in: .whitespacesAndNewlines))
            let mailboxName = fields[7].trimmingCharacters(in: .whitespacesAndNewlines)
            let accountName = fields[8].trimmingCharacters(in: .whitespacesAndNewlines)
            let bodyText = fields[9]
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")

            var attachments: [CapturedEmailAttachment] = []
            if fields.count >= 11 {
                let rawAtts = fields[10].components(separatedBy: attachmentDelimiter)
                for rawAtt in rawAtts {
                    let trimmedAtt = rawAtt.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedAtt.isEmpty else { continue }
                    let meta = rawAtt.components(separatedBy: attachmentMetaDelimiter)
                    let fileName = meta.indices.contains(0) ? meta[0].trimmingCharacters(in: .whitespacesAndNewlines) : "attachment"
                    let mimeType = meta.indices.contains(1) ? meta[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    let savedPath = meta.indices.contains(2) ? meta[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    let url = savedPath.isEmpty ? nil : URL(fileURLWithPath: savedPath)
                    attachments.append(CapturedEmailAttachment(
                        fileName: fileName.isEmpty ? "attachment" : fileName,
                        mimeType: mimeType.isEmpty ? nil : mimeType,
                        tempFileURL: url
                    ))
                }
            }

            results.append(CapturedEmail(
                messageID: messageID,
                subject: subject.isEmpty ? "Untitled Email" : subject,
                sender: sender,
                recipients: recipients,
                ccRecipients: ccRecipients,
                dateReceived: dateReceived,
                dateSent: dateSent,
                mailboxName: mailboxName.isEmpty ? nil : mailboxName,
                accountName: accountName.isEmpty ? nil : accountName,
                bodyText: bodyText,
                attachments: attachments
            ))
        }

        return results
    }

    // MARK: - Subprocess Execution

    private func runAppleScript(_ script: String, arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-"] + arguments

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: MailPluginError.scriptExecutionFailed(error.localizedDescription))
                    return
                }

                if let scriptData = script.data(using: .utf8) {
                    stdinPipe.fileHandleForWriting.write(scriptData)
                }
                try? stdinPipe.fileHandleForWriting.close()

                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderr = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if process.terminationStatus != 0 {
                    let lower = stderr.lowercased()
                    if lower.contains("-1743")
                        || lower.contains("not authorized to send apple events")
                        || lower.contains("not permitted to send apple events") {
                        continuation.resume(throwing: MailPluginError.automationPermissionDenied)
                    } else if lower.contains("-600") || lower.contains("application isn’t running") || lower.contains("application isn't running") {
                        continuation.resume(throwing: MailPluginError.mailNotRunning)
                    } else {
                        let detail = stderr.isEmpty ? "osascript exited with status \(process.terminationStatus)" : stderr
                        continuation.resume(throwing: MailPluginError.scriptExecutionFailed(detail))
                    }
                    return
                }

                continuation.resume(returning: stdout)
            }
        }
    }
}
