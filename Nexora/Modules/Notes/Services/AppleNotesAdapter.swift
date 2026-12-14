import AppKit
import Foundation

/// Apple Notes adapter built on native AppleScript automation.
///
/// Apple's private Notes database is never accessed directly. Reading and
/// writing happen through `NSAppleScript`, which requires the Automation
/// permission and the `com.apple.security.automation.apple-events` entitlement.
///
/// The actor confines AppleScript execution to a single executor. Calls are
/// synchronous inside the actor, so the main thread is not blocked by the
/// script itself.
actor AppleNotesAdapter: NotesSourceProviding {
    private static let notesBundleID = "com.apple.Notes"
    private static let fieldSeparator = ASCII.unitSeparator
    private static let recordSeparator = ASCII.recordSeparator

    /// Notes lives in a "Recently Deleted" folder after deletion. The folder
    /// name is localized by macOS, so this is a best-effort filter of the
    /// common names; notes in an unrecognized trash folder may still appear.
    private static let excludedFolderNames: Set<String> = [
        "recently deleted",
        "recently removed",
        "baru dihapus",
        "terbaru dihapus",
        "dihapus baru-baru ini",
        "zuletzt gelöscht",
        "récemment supprimé"
    ]

    private let localDateFormatter: DateFormatter

    /// Once macOS has granted access, further scripts do not need to ask
    /// again. A later denial still surfaces through `NotesSourceError`.
    private var hasAutomationPermission = false

    init() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        localDateFormatter = formatter
    }

    // MARK: - NotesSourceProviding

    func fetchFolders() async throws -> [NoteFolderSnapshot] {
        try await ensureAutomationPermission()

        let output = try execute(Self.folderScript)
        return parseFolders(output).filter { !Self.isExcludedFolder($0.name) }
    }

    func fetchNoteSummaries() async throws -> [NoteSnapshotSummary] {
        try await ensureAutomationPermission()

        let output = try execute(Self.summariesScript)
        return parseSummaries(output).filter { summary in
            !Self.isExcludedFolder(summary.folderName ?? "")
        }
    }

    /// Full body read. Kept for targeted fetches and compatibility; sync uses
    /// `fetchNoteSummaries` and only calls this for notes that changed.
    func fetchNotes() async throws -> [NoteSnapshot] {
        try await ensureAutomationPermission()

        let output = try execute(Self.notesScript)
        return parseNotes(output).filter { snapshot in
            !Self.isExcludedFolder(snapshot.folderName ?? "")
        }
    }

    func fetchNote(sourceID: String) async throws -> NoteSnapshot? {
        try await ensureAutomationPermission()

        do {
            let output = try execute(Self.singleNoteScript(sourceID: sourceID))
            return parseNotes(output).first
        } catch NotesSourceError.noteNotFound {
            // `first note whose id is …` raises -1728 when the note is gone.
            // The protocol treats a missing note as `nil` so callers can offer
            // conflict resolution instead of a generic failure.
            return nil
        }
    }

    func createNote(
        title: String,
        contentHTML: String,
        folderID: String?,
        folderName: String?
    ) async throws -> NoteSnapshot {
        try await ensureAutomationPermission()

        let id: String

        if let folderID, !folderID.isEmpty {
            id = try execute(
                Self.createNoteInFolderScript(
                    title: title,
                    contentHTML: contentHTML,
                    folderID: folderID
                )
            )
        } else if let folderName, !folderName.isEmpty {
            id = try execute(
                Self.createNoteInNamedFolderScript(
                    title: title,
                    contentHTML: contentHTML,
                    folderName: folderName
                )
            )
        } else {
            id = try execute(
                Self.createNoteScript(title: title, contentHTML: contentHTML)
            )
        }

        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw NotesSourceError.scriptFailed("Apple Notes did not return an identifier for the new note.")
        }

        guard let snapshot = try await fetchNote(sourceID: trimmedID) else {
            throw NotesSourceError.noteNotFound
        }
        return snapshot
    }

    func updateNote(sourceID: String, title: String, contentHTML: String) async throws -> NoteSnapshot {
        try await ensureAutomationPermission()

        _ = try execute(
            Self.updateNoteScript(sourceID: sourceID, title: title, contentHTML: contentHTML)
        )

        guard let snapshot = try await fetchNote(sourceID: sourceID) else {
            throw NotesSourceError.noteNotFound
        }
        return snapshot
    }

    // MARK: - Automation permission

    /// Requests Automation access before the first script.
    ///
    /// macOS only shows the consent prompt for a sandboxed app when the app
    /// asks through `AEDeterminePermissionToAutomateTarget`; a plain Apple
    /// Events send is denied by the sandbox with a misleading `-600`.
    private func ensureAutomationPermission() async throws {
        guard !hasAutomationPermission else { return }

        await Self.openNotesIfNeeded()

        switch await AutomationPermission.request(forBundleID: Self.notesBundleID) {
        case .granted:
            hasAutomationPermission = true
        case .denied:
            throw NotesSourceError.permissionDenied
        case .targetNotRunning:
            throw NotesSourceError.notesUnavailable(
                "Apple Notes is not running. Open Notes, then try again."
            )
        case .timedOut:
            throw NotesSourceError.notesUnavailable(
                "macOS did not answer the Automation request. Check System Settings → Privacy & Security → Automation, then try again."
            )
        case .failed(let status):
            throw NotesSourceError.scriptFailed(
                "macOS could not grant access to Apple Notes (code \(status))."
            )
        }
    }

    /// `AEDeterminePermissionToAutomateTarget` needs a running target. This
    /// also mirrors what `tell application "Notes"` does on its own.
    @MainActor
    private static func openNotesIfNeeded() async {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: notesBundleID).isEmpty else {
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: notesBundleID) else {
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)

        for _ in 0..<20 {
            if !NSRunningApplication.runningApplications(withBundleIdentifier: notesBundleID).isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: 250 * 1_000_000)
        }
    }

    // MARK: - Script execution

    private func execute(_ source: String) throws -> String {
        guard let script = NSAppleScript(source: source) else {
            throw NotesSourceError.scriptFailed("The automation script could not be compiled.")
        }

        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)

        if let errorInfo {
            throw Self.mapScriptError(errorInfo)
        }

        return descriptor.stringValue ?? ""
    }

    private static func mapScriptError(_ errorInfo: NSDictionary) -> NotesSourceError {
        let number = errorInfo[NSAppleScript.errorNumber] as? Int ?? 0

        // Deliberately do not forward AppleScript's message text: a compile or
        // execution error can echo parts of the generated script, which may
        // contain note titles or bodies. Logs and UI only receive the code.
        switch number {
        case -1743:
            return .permissionDenied
        case -600, -609:
            // After the permission preflight this normally means Notes quit or
            // the Automation grant was revoked while the app was running.
            return .notesUnavailable(
                "Apple Notes did not respond (code \(number)). Check Nexora's Automation permission in System Settings."
            )
        case -1728:
            return .noteNotFound
        default:
            return .scriptFailed("Apple Notes returned an automation error (code \(number)).")
        }
    }

    // MARK: - Parsing

    private func parseFolders(_ output: String) -> [NoteFolderSnapshot] {
        output
            .split(separator: Character(Self.recordSeparator), omittingEmptySubsequences: true)
            .compactMap { record -> NoteFolderSnapshot? in
                let fields = record.split(
                    separator: Character(Self.fieldSeparator),
                    omittingEmptySubsequences: false
                )
                guard fields.count >= 3 else { return nil }

                let id = String(fields[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                let name = String(fields[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty, !name.isEmpty else { return nil }

                let account = String(fields[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                return NoteFolderSnapshot(
                    sourceID: id,
                    name: name,
                    accountName: account.isEmpty ? nil : account
                )
            }
    }

    private func parseSummaries(_ output: String) -> [NoteSnapshotSummary] {
        output
            .split(separator: Character(Self.recordSeparator), omittingEmptySubsequences: true)
            .compactMap { record -> NoteSnapshotSummary? in
                let fields = record.split(
                    separator: Character(Self.fieldSeparator),
                    omittingEmptySubsequences: false
                )
                // id, title, created, modified, folderID, folderName
                guard fields.count == 6 else { return nil }

                let sourceID = String(fields[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sourceID.isEmpty else { return nil }

                let title = String(fields[1])
                let createdAt = parseDate(String(fields[2]))
                let modifiedAt = parseDate(String(fields[3]))

                let folderID = String(fields[4]).trimmingCharacters(in: .whitespacesAndNewlines)
                let folderName = String(fields[5]).trimmingCharacters(in: .whitespacesAndNewlines)

                return NoteSnapshotSummary(
                    sourceID: sourceID,
                    title: title,
                    folderID: folderID.isEmpty ? nil : folderID,
                    folderName: folderName.isEmpty ? nil : folderName,
                    createdAt: createdAt,
                    modifiedAt: modifiedAt
                )
            }
    }

    private func parseNotes(_ output: String) -> [NoteSnapshot] {
        output
            .split(separator: Character(Self.recordSeparator), omittingEmptySubsequences: true)
            .compactMap { record -> NoteSnapshot? in
                let fields = record.split(
                    separator: Character(Self.fieldSeparator),
                    omittingEmptySubsequences: false
                )
                // id, title, body, created, modified, folderID, folderName
                guard fields.count == 7 else { return nil }

                let sourceID = String(fields[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sourceID.isEmpty else { return nil }

                let title = String(fields[1])
                let contentHTML = String(fields[2])
                let createdAt = parseDate(String(fields[3]))
                let modifiedAt = parseDate(String(fields[4]))

                let folderID = String(fields[5]).trimmingCharacters(in: .whitespacesAndNewlines)
                let folderName = String(fields[6]).trimmingCharacters(in: .whitespacesAndNewlines)

                return NoteSnapshot(
                    sourceID: sourceID,
                    title: title,
                    contentHTML: contentHTML,
                    folderID: folderID.isEmpty ? nil : folderID,
                    folderName: folderName.isEmpty ? nil : folderName,
                    createdAt: createdAt,
                    modifiedAt: modifiedAt
                )
            }
    }

    private func parseDate(_ value: String) -> Date {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Date(timeIntervalSince1970: 0) }

        if let date = localDateFormatter.date(from: trimmed) {
            return date
        }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) {
            return date
        }

        let internet = ISO8601DateFormatter()
        internet.formatOptions = [.withInternetDateTime]
        if let date = internet.date(from: trimmed) {
            return date
        }

        return Date(timeIntervalSince1970: 0)
    }

    private static func isExcludedFolder(_ name: String) -> Bool {
        excludedFolderNames.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    // MARK: - Script construction

    private static func appleScriptLiteral(_ value: String) -> String {
        // AppleScript string literals cannot reliably contain raw line breaks
        // in every dictionary context; HTML and titles treat a space as
        // equivalent whitespace.
        let normalized = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")

        let escaped = normalized
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        return "\"\(escaped)\""
    }

    private static let scriptPrelude = """
    set fs to (ASCII character 31)
    set rs to (ASCII character 30)
    """

    private static let folderScript = """
    \(scriptPrelude)
    tell application "Notes"
        set output to ""
        repeat with f in folders
            try
                set folderID to (id of f) as string
                set folderName to (name of f) as string
                set accountName to ""
                try
                    set accountName to (name of container of f) as string
                end try
                set output to output & folderID & fs & folderName & fs & accountName & rs
            end try
        end repeat
    end tell
    return output
    """

    /// Metadata-only pass. Never reads `body`, so syncing a large library does
    /// not pull every note's HTML into memory.
    private static let summariesScript = """
    \(scriptPrelude)
    tell application "Notes"
        set output to ""
        repeat with n in notes
            try
                set noteID to (id of n) as string
                set noteTitle to (name of n) as string
                set createdText to ((creation date of n) as «class isot») as string
                set modifiedText to ((modification date of n) as «class isot») as string
                set folderID to ""
                set folderName to ""
                try
                    set folderID to (id of container of n) as string
                    set folderName to (name of container of n) as string
                end try
                set output to output & noteID & fs & noteTitle & fs & createdText & fs & modifiedText & fs & folderID & fs & folderName & rs
            end try
        end repeat
    end tell
    return output
    """

    private static let notesScript = """
    \(scriptPrelude)
    tell application "Notes"
        set output to ""
        repeat with n in notes
            try
                set noteID to (id of n) as string
                set noteTitle to (name of n) as string
                set noteBody to (body of n) as string
                set createdText to ((creation date of n) as «class isot») as string
                set modifiedText to ((modification date of n) as «class isot») as string
                set folderID to ""
                set folderName to ""
                try
                    set folderID to (id of container of n) as string
                    set folderName to (name of container of n) as string
                end try
                set output to output & noteID & fs & noteTitle & fs & noteBody & fs & createdText & fs & modifiedText & fs & folderID & fs & folderName & rs
            end try
        end repeat
    end tell
    return output
    """

    private static func singleNoteScript(sourceID: String) -> String {
        """
        \(scriptPrelude)
        tell application "Notes"
            set n to first note whose id is \(appleScriptLiteral(sourceID))
            set noteID to (id of n) as string
            set noteTitle to (name of n) as string
            set noteBody to (body of n) as string
            set createdText to ((creation date of n) as «class isot») as string
            set modifiedText to ((modification date of n) as «class isot») as string
            set folderID to ""
            set folderName to ""
            try
                set folderID to (id of container of n) as string
                set folderName to (name of container of n) as string
            end try
            return noteID & fs & noteTitle & fs & noteBody & fs & createdText & fs & modifiedText & fs & folderID & fs & folderName
        end tell
        """
    }

    private static func createNoteScript(title: String, contentHTML: String) -> String {
        """
        tell application "Notes"
            set newNote to make new note with properties {name: \(appleScriptLiteral(title)), body: \(appleScriptLiteral(contentHTML))}
            return (id of newNote) as string
        end tell
        """
    }

    private static func createNoteInFolderScript(
        title: String,
        contentHTML: String,
        folderID: String
    ) -> String {
        """
        tell application "Notes"
            set targetFolder to first folder whose id is \(appleScriptLiteral(folderID))
            set newNote to make new note at targetFolder with properties {name: \(appleScriptLiteral(title)), body: \(appleScriptLiteral(contentHTML))}
            return (id of newNote) as string
        end tell
        """
    }

    private static func createNoteInNamedFolderScript(
        title: String,
        contentHTML: String,
        folderName: String
    ) -> String {
        """
        tell application "Notes"
            set targetFolder to first folder whose name is \(appleScriptLiteral(folderName))
            set newNote to make new note at targetFolder with properties {name: \(appleScriptLiteral(title)), body: \(appleScriptLiteral(contentHTML))}
            return (id of newNote) as string
        end tell
        """
    }

    private static func updateNoteScript(
        sourceID: String,
        title: String,
        contentHTML: String
    ) -> String {
        """
        tell application "Notes"
            set n to first note whose id is \(appleScriptLiteral(sourceID))
            set name of n to \(appleScriptLiteral(title))
            set body of n to \(appleScriptLiteral(contentHTML))
            return (id of n) as string
        end tell
        """
    }
}

private enum ASCII {
    static let unitSeparator = "\u{1F}"
    static let recordSeparator = "\u{1E}"
}
