//
//  TranscriptExport.swift
//  ScribeKit
//

import Foundation
import OSLog

/// Why a transcript could not be exported.
///
/// Every case leaves the meeting exactly as it was. None quotes the
/// transcript, and none names a folder path, so a message can be shown or
/// logged without carrying anything the user said.
nonisolated enum TranscriptExportError: Error, Equatable, Sendable, LocalizedError {

    /// The meeting is still open, so its transcript is still growing and a
    /// copy would be a moment's prefix presented as the meeting.
    case meetingNotFinished

    /// The save folder could not be opened to read the transcript.
    case folderUnavailable

    /// The transcript is not where History found it.
    case transcriptMissing

    /// The transcript is there and could not be read.
    case transcriptUnreadable

    /// The destination is not a file location a copy can be written to.
    case invalidDestination

    /// The destination is the meeting's own transcript.
    case destinationIsTranscript

    /// The destination is inside a ScribeKit meeting folder, where a copy
    /// would add to or replace the meeting's own files.
    case destinationInsideMeeting

    /// The copy could not be written, for a reason the system did not name.
    /// Nothing was written at the destination, and a file already there is
    /// unchanged.
    case writeFailed

    /// The destination's volume is full, or the user's quota on it is used
    /// up. Nothing was written there.
    case notEnoughSpace

    /// The system refused to let ScribeKit write there. Nothing was written.
    case permissionDenied

    /// The destination's volume cannot be written to at all.
    case readOnlyVolume

    /// The file already at the destination is locked, so it was left as it
    /// is.
    case destinationLocked

    /// A file appeared at the destination after the user chose it, so it was
    /// left as it is rather than replaced without being asked.
    case destinationExists

    /// The copy did not match the transcript when it was read back, so it was
    /// not kept: a file the user agreed to replace is put back where the
    /// volume allows it.
    case verificationFailed

    /// The copy was written and could not be read back to confirm it, so it
    /// was left where the user put it.
    case couldNotConfirm
}

nonisolated extension TranscriptExportError {

    /// A message for the History screen that says what happened, what was
    /// left behind, and that the meeting is unchanged.
    var errorDescription: String? {
        switch self {
        case .meetingNotFinished:
            "This meeting is still open, so its transcript is still being written. Export it once it has finished."
        case .folderUnavailable:
            "ScribeKit could not open the save folder, so the transcript was not exported."
        case .transcriptMissing:
            "The transcript is no longer where History found it. It may have been moved, renamed or deleted. "
            + "Refresh History and try again."
        case .transcriptUnreadable:
            "The transcript could not be read, so it was not exported. It has been left exactly as it is."
        case .invalidDestination:
            "That location cannot hold a copy of the transcript. Choose a file name in a folder."
        case .destinationIsTranscript:
            "That is the meeting's own transcript. Choose another location; ScribeKit never replaces the original."
        case .destinationInsideMeeting:
            "That location is inside a ScribeKit meeting folder. Choose a location outside it, so the meeting's "
            + "own files stay as ScribeKit wrote them."
        case .writeFailed:
            "The copy could not be written to that location. Nothing was written there, and any file already "
            + "there is unchanged."
        case .notEnoughSpace:
            "There is not enough free space on that disk for the copy. Nothing was written there, and any file "
            + "already there is unchanged. Free some space, or choose another location."
        case .permissionDenied:
            "ScribeKit is not allowed to write to that location. Nothing was written there, and any file already "
            + "there is unchanged. Choose another location."
        case .readOnlyVolume:
            "That disk is read-only, so nothing could be written to it. Choose a location on another disk."
        case .destinationLocked:
            "The file already at that location is locked, so it was left unchanged. Unlock it in its Get Info "
            + "window in the Finder, or choose another name."
        case .destinationExists:
            "A file appeared at that location after you chose it, so ScribeKit left it alone. Export again to "
            + "choose whether to replace it."
        case .verificationFailed:
            "The copy did not match the transcript when it was read back, so it was not kept. Try again, or "
            + "choose another location."
        case .couldNotConfirm:
            "A copy was written but could not be read back to confirm it matches. Check it before relying on it."
        }
    }

    /// Whether choosing a location again could succeed where this failed.
    ///
    /// A full disk, a refused or locked location, a file that appeared, or a
    /// copy that failed its check can all go differently a second time, or
    /// somewhere else. A meeting still being written, or a transcript that is
    /// missing or unreadable, cannot be fixed by choosing again.
    var canTryAgain: Bool {
        switch self {
        case .meetingNotFinished, .folderUnavailable, .transcriptMissing, .transcriptUnreadable: false
        default: true
        }
    }

    /// The error a staged write's failure is shown as.
    ///
    /// - Parameter failure: How the write failed.
    init(_ failure: StagedWriteFailure) {
        switch failure {
        case .notEnoughSpace: self = .notEnoughSpace
        case .permissionDenied: self = .permissionDenied
        case .readOnlyVolume: self = .readOnlyVolume
        case .destinationLocked: self = .destinationLocked
        case .destinationExists: self = .destinationExists
        case .notAFile: self = .invalidDestination
        case .other: self = .writeFailed
        }
    }
}

/// A transcript copy that was written and confirmed.
nonisolated struct TranscriptExportResult: Equatable, Sendable {

    /// Where the copy is.
    let destination: URL

    /// How many bytes it holds, the same number the transcript held.
    let byteCount: Int

    /// Whether the transcript that was copied matched its seal.
    let integrity: TranscriptIntegrity
}

/// The filesystem operations an export needs, and nothing else.
///
/// The read side reaches the transcript and nothing beside it; the write side
/// reaches only the location the user picked in a save panel and a staging
/// folder ScribeKit owns on that location's volume. None can address a
/// session record, a sidecar or a recording, so an export has no path to any
/// of them.
nonisolated protocol TranscriptExportFiling: Sendable {

    /// Reads a transcript's bytes, exactly as they are on disk.
    ///
    /// - Parameter url: The transcript.
    /// - Returns: Its bytes.
    /// - Throws: ``TranscriptExportError/transcriptMissing`` when it is not
    ///   there, or ``TranscriptExportError/transcriptUnreadable`` when it
    ///   cannot be read.
    func readTranscript(at url: URL) throws -> Data

    /// Whether a directory is a ScribeKit meeting folder: one holding a
    /// transcript or ScribeKit's own metadata directory.
    ///
    /// - Parameter url: The directory.
    /// - Returns: `true` when it is one.
    func isMeetingDirectory(_ url: URL) -> Bool

    /// Whether anything is at a location, without following a symbolic link.
    ///
    /// - Parameter url: The location.
    /// - Returns: `true` when something is there.
    func itemExists(at url: URL) -> Bool

    /// Creates a private staging folder on the destination's volume.
    ///
    /// - Parameter destination: Where the copy will go.
    /// - Returns: The folder.
    /// - Throws: The system error when it cannot be created.
    func makeStagingDirectory(for destination: URL) throws -> URL

    /// Writes the copy to a new file in the staging folder and flushes it.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - url: The staged file.
    /// - Throws: The system error when the copy cannot be written.
    func writeStagedCopy(_ data: Data, to url: URL) throws

    /// Reads a written copy back, staged or in place.
    ///
    /// - Parameter url: The copy.
    /// - Returns: Its bytes.
    /// - Throws: The system error when it cannot be read.
    func readCopy(at url: URL) throws -> Data

    /// Moves the staged copy to the destination in one step.
    ///
    /// - Parameters:
    ///   - staged: The staged copy.
    ///   - destination: The location the user picked.
    ///   - replacingExisting: Whether a file at the destination may be
    ///     replaced.
    /// - Returns: How the copy reached the destination.
    /// - Throws: The system error, or a ``StagedWriteFailure``.
    func publish(_ staged: URL, to destination: URL, replacingExisting: Bool) throws -> StagedPublication

    /// Exchanges two files in one step, to undo a publication that exchanged
    /// them.
    ///
    /// - Parameters:
    ///   - first: One file.
    ///   - second: The other.
    /// - Throws: The system error when they cannot be exchanged.
    func exchange(_ first: URL, with second: URL) throws

    /// Removes a staging folder, or a copy that was found not to match.
    ///
    /// - Parameter url: The item.
    /// - Throws: The system error when it cannot be removed.
    func removeItem(at url: URL) throws
}

/// Export file operations as `FileManager`, `Data` and the staged writer
/// provide them.
nonisolated struct FileManagerTranscriptExportFiles: TranscriptExportFiling {

    private let writer: StagedFileWriter

    /// Creates the system-backed operations.
    ///
    /// - Parameter writer: How a copy is staged and put in place. The system
    ///   by default; tests substitute one whose system calls fail on demand.
    init(writer: StagedFileWriter = StagedFileWriter()) {
        self.writer = writer
    }

    func readTranscript(at url: URL) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw TranscriptExportError.transcriptMissing
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw TranscriptExportError.transcriptUnreadable
        }
    }

    func isMeetingDirectory(_ url: URL) -> Bool {
        let layout = SessionArtifactLayout(directory: url)
        return FileManager.default.fileExists(atPath: layout.transcriptURL.path(percentEncoded: false))
            || FileManager.default.fileExists(atPath: layout.metadataDirectory.path(percentEncoded: false))
    }

    func itemExists(at url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))) != nil
    }

    func makeStagingDirectory(for destination: URL) throws -> URL {
        try writer.makeStagingDirectory(for: destination)
    }

    func writeStagedCopy(_ data: Data, to url: URL) throws {
        try writer.writeNewFile(data, at: url)
    }

    func readCopy(at url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    func publish(_ staged: URL, to destination: URL, replacingExisting: Bool) throws -> StagedPublication {
        try writer.publish(staged, to: destination, replacingExisting: replacingExisting)
    }

    func exchange(_ first: URL, with second: URL) throws {
        try writer.exchange(first, with: second)
    }

    func removeItem(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}

/// Copies a meeting's canonical transcript to a location the user chose.
///
/// The copy is the file, byte for byte: nothing is decoded, normalised,
/// re-encoded, summarised or annotated on the way, so Markdown, Unicode,
/// line endings and timestamps arrive exactly as `transcript.md` holds them.
/// The transcript is only read, and the meeting folder gains nothing: a
/// destination inside a meeting folder, or the transcript itself, is refused
/// before anything is written.
///
/// The copy is written into a staging folder on the destination's volume,
/// flushed, read back and compared with the bytes that were read, and only
/// then renamed into place in one step; it is read back once more where it
/// landed. So a destination holds either the whole transcript or — after any
/// failure, at any moment, including the process stopping — whatever it held
/// before. A copy that does not match is never left to be mistaken for the
/// transcript, and a file the user agreed to replace is kept until its
/// replacement is confirmed wherever the volume can exchange two files.
///
/// A file at the destination when the export starts is one the save panel
/// already asked the user about, so it is replaced; one that appears after
/// that is left alone and reported. A write that fails says why in terms the
/// user can act on — a full disk, a refused or read-only location, a locked
/// file — and the staging folder is removed whatever happened.
///
/// The integrity verdict is taken from the same read the copy is made from, so
/// a transcript that changed after History listed it is described as it is
/// now. A changed transcript is still exported: the user's file is theirs to
/// copy, and the verdict travels with the result so the screen can say so.
///
/// Everything is local. Nothing is uploaded, nothing is shared with another
/// service, and nothing about the transcript but its length is logged.
actor TranscriptExporter {

    private let files: any TranscriptExportFiling
    private let access: any SecurityScopedResourceAccessing

    /// Creates an exporter.
    ///
    /// - Parameters:
    ///   - files: How the transcript is read and the copy written. The system
    ///     by default; tests substitute a double that can fail on demand.
    ///   - access: How security-scoped access to the save folder is started
    ///     and stopped.
    init(
        files: any TranscriptExportFiling = FileManagerTranscriptExportFiles(),
        access: any SecurityScopedResourceAccessing = SystemSecurityScopedResourceAccess()
    ) {
        self.files = files
        self.access = access
    }

    /// The name a copy is offered under: the meeting folder's own name, which
    /// is already a date and a title slug, as a Markdown file.
    ///
    /// - Parameter session: The meeting.
    /// - Returns: A filename.
    nonisolated static func suggestedFilename(for session: HistorySession) -> String {
        let name = session.directory.lastPathComponent
        return (name.isEmpty ? "transcript" : name) + ".md"
    }

    /// Exports one meeting's transcript.
    ///
    /// - Parameters:
    ///   - session: The meeting, as History listed it.
    ///   - saveFolder: The save folder it was found in, whose security-scoped
    ///     access is held for exactly the length of the read and the write.
    ///   - destination: Where the user asked for the copy, in a save panel
    ///     that asked before replacing a file already there.
    /// - Returns: The confirmed copy.
    /// - Throws: ``TranscriptExportError`` describing why nothing, or nothing
    ///   trustworthy, was written.
    func export(
        _ session: HistorySession,
        from saveFolder: URL?,
        to destination: URL
    ) throws -> TranscriptExportResult {
        guard session.status != .inProgress else { throw TranscriptExportError.meetingNotFinished }

        let (data, replacingExisting) = try withFolderAccess(saveFolder) { () throws -> (Data, Bool) in
            try Self.validate(
                destination: destination,
                for: session,
                saveFolder: saveFolder,
                isMeetingDirectory: { files.isMeetingDirectory($0) }
            )
            // What is there now is what the save panel asked about.
            let replacingExisting = files.itemExists(at: destination)
            return (try files.readTranscript(at: session.transcriptURL), replacingExisting)
        }
        let integrity = session.integrity(of: TranscriptSeal.sealing(data))

        try withFolderAccess(saveFolder) {
            try writeConfirmedCopy(data, to: destination, replacingExisting: replacingExisting)
        }

        ScribeKitLog.history.info("Transcript exported: \(data.count, privacy: .public) bytes")
        return TranscriptExportResult(destination: destination, byteCount: data.count, integrity: integrity)
    }

    /// Stages, checks, publishes and confirms one copy.
    ///
    /// Every failure before the publication leaves the destination exactly
    /// as it was; the staging folder is removed on every path.
    ///
    /// - Parameters:
    ///   - data: The transcript's bytes.
    ///   - destination: Where the user asked for the copy.
    ///   - replacingExisting: Whether a file at the destination may be
    ///     replaced.
    /// - Throws: ``TranscriptExportError``.
    private func writeConfirmedCopy(_ data: Data, to destination: URL, replacingExisting: Bool) throws {
        let staging = try writing { try files.makeStagingDirectory(for: destination) }
        defer { try? files.removeItem(at: staging) }
        let staged = staging.appending(path: destination.lastPathComponent, directoryHint: .notDirectory)

        try writing { try files.writeStagedCopy(data, to: staged) }
        let stagedCopy: Data
        do {
            stagedCopy = try files.readCopy(at: staged)
        } catch {
            ScribeKitLog.history.error("Transcript export staged but not readable; nothing was published")
            throw TranscriptExportError.writeFailed
        }
        guard stagedCopy == data else {
            ScribeKitLog.history.error("Transcript export staged copy did not match; nothing was published")
            throw TranscriptExportError.verificationFailed
        }

        let publication = try writing {
            try files.publish(staged, to: destination, replacingExisting: replacingExisting)
        }

        let copy: Data
        do {
            copy = try files.readCopy(at: destination)
        } catch {
            ScribeKitLog.history.error("Transcript export written but not confirmed")
            throw TranscriptExportError.couldNotConfirm
        }
        guard copy == data else {
            undo(publication, at: destination)
            ScribeKitLog.history.error("Transcript export did not match where it landed and was not kept")
            throw TranscriptExportError.verificationFailed
        }
    }

    /// Takes back a published copy that did not match.
    ///
    /// An exchanged file is exchanged back, which restores the file the user
    /// had; a created or replaced one is removed. If an exchange cannot be
    /// undone, the copy is removed so it is not mistaken for the transcript.
    private func undo(_ publication: StagedPublication, at destination: URL) {
        switch publication {
        case let .exchanged(previous):
            do {
                try files.exchange(previous, with: destination)
            } catch {
                try? files.removeItem(at: destination)
            }
        case .created, .replaced:
            try? files.removeItem(at: destination)
        }
    }

    /// Runs one write step, turning the system's error into one the screen
    /// can explain.
    private func writing<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as TranscriptExportError {
            throw error
        } catch {
            let failure = StagedWriteFailure(error)
            ScribeKitLog.history.error("Transcript export not written: \(String(describing: failure), privacy: .public)")
            throw TranscriptExportError(failure)
        }
    }

    /// Refuses a destination that would overwrite the transcript or add to a
    /// meeting folder.
    ///
    /// Paths are compared after symbolic links are resolved, so a link to the
    /// meeting folder is the meeting folder. A destination directly in the
    /// save folder is allowed — History lists folders, not files, so a copy
    /// there is not mistaken for a meeting — and one in any meeting folder
    /// below it is not.
    ///
    /// - Parameters:
    ///   - destination: Where the user asked for the copy.
    ///   - session: The meeting being exported.
    ///   - saveFolder: The save folder, when known.
    ///   - isMeetingDirectory: Whether a directory is a ScribeKit meeting
    ///     folder.
    /// - Throws: ``TranscriptExportError/invalidDestination``,
    ///   ``TranscriptExportError/destinationIsTranscript`` or
    ///   ``TranscriptExportError/destinationInsideMeeting``.
    nonisolated static func validate(
        destination: URL,
        for session: HistorySession,
        saveFolder: URL?,
        isMeetingDirectory: (URL) -> Bool
    ) throws {
        guard destination.isFileURL, !destination.hasDirectoryPath,
              !destination.lastPathComponent.isEmpty, destination.lastPathComponent != "/"
        else { throw TranscriptExportError.invalidDestination }

        let target = resolved(destination)
        if target == resolved(session.transcriptURL) {
            throw TranscriptExportError.destinationIsTranscript
        }
        if isInside(target, resolved(session.directory)) {
            throw TranscriptExportError.destinationInsideMeeting
        }
        guard let saveFolder else { return }
        let folder = resolved(saveFolder)
        // Anything deeper than the save folder's own level sits in one of its
        // subfolders; refuse it when that subfolder is a meeting.
        guard isInside(target, folder), target.count > folder.count + 1 else { return }
        let subfolder = URL(filePath: NSString.path(withComponents: Array(target.prefix(folder.count + 1))),
                            directoryHint: .isDirectory)
        if isMeetingDirectory(subfolder) {
            throw TranscriptExportError.destinationInsideMeeting
        }
    }

    /// A location's path components with symbolic links resolved.
    ///
    /// A location that exists is resolved whole. One that does not yet — a
    /// destination about to be written — keeps its last component and has
    /// its parent resolved, so it is compared by where it will be written.
    ///
    /// - Parameter url: The location.
    /// - Returns: Its components.
    private nonisolated static func resolved(_ url: URL) -> [String] {
        let standard = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: standard.path(percentEncoded: false)) {
            return standard.resolvingSymlinksInPath().pathComponents
        }
        let parent = standard.deletingLastPathComponent().resolvingSymlinksInPath()
        return parent.appending(path: standard.lastPathComponent).standardizedFileURL.pathComponents
    }

    /// Whether one path lies strictly below another.
    ///
    /// - Parameters:
    ///   - path: The candidate's components.
    ///   - folder: The folder's components.
    /// - Returns: `true` when `path` is inside `folder`.
    private nonisolated static func isInside(_ path: [String], _ folder: [String]) -> Bool {
        path.count > folder.count && Array(path.prefix(folder.count)) == folder
    }

    /// Runs work with security-scoped access to the save folder held open for
    /// exactly the length of that work.
    ///
    /// - Parameters:
    ///   - folder: The save folder, or `nil` to run the work without access.
    ///   - body: The work.
    /// - Returns: Whatever `body` returns.
    /// - Throws: ``TranscriptExportError/folderUnavailable`` when macOS
    ///   refuses access, or whatever `body` throws.
    private func withFolderAccess<T>(_ folder: URL?, perform body: () throws -> T) throws -> T {
        guard let folder else { return try body() }
        do {
            return try SecurityScopedAccess.withAccess(to: folder, using: access) { _ in try body() }
        } catch is SaveLocationError {
            throw TranscriptExportError.folderUnavailable
        }
    }
}
