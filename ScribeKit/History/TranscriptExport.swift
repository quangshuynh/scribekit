//
//  TranscriptExport.swift
//  ScribeKit
//

import Foundation
import OSLog
import UniformTypeIdentifiers

/// Why a transcript could not be exported.
///
/// Every case leaves the meeting exactly as it was. None quotes the
/// transcript, and only one names a path: ``earlierFileNotRestored(keptAt:)``,
/// whose message has to say where a file of the user's was kept for them to
/// find it. Messages are shown on screen and never logged.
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
    /// not kept. The destination holds what it held before: nothing, or the
    /// file the user agreed to replace, exchanged back into its place.
    case verificationFailed

    /// The copy did not match the transcript when it was read back, so it was
    /// not kept, on a volume that cannot exchange two files: the file the
    /// user agreed to replace had already been replaced by it.
    case replacedCopyNotKept

    /// The copy was written and could not be read back to confirm it, so it
    /// was left where the user put it.
    case couldNotConfirm

    /// The copy replaced a file and could not be read back to confirm it, so
    /// it was taken back and the earlier file exchanged back into its place.
    case unconfirmedCopyTakenBack

    /// The copy replaced a file and could not be confirmed, and the earlier
    /// file could not be put back. It was not deleted: it is at this
    /// location, the temporary folder the copy was staged in, under the
    /// destination's name.
    case earlierFileNotRestored(keptAt: URL)

    /// Another format was asked for, and the transcript is not laid out the
    /// way ScribeKit writes one, so its passages cannot be told apart from
    /// the rest of the file. Nothing was written; an exact copy can still be
    /// made.
    case transcriptNotConvertible

    /// Subtitles were asked for, and the meeting's recorded passage times
    /// cannot support them, for this reason. Nothing was written.
    case subtitlesUnavailable(SubtitleUnavailableReason)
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
            "The copy did not match the transcript when it was read back, so it was not kept. Any file that "
            + "was already there is as it was. Try again, or choose another location."
        case .replacedCopyNotKept:
            "The copy did not match the transcript when it was read back, so it was not kept. That disk cannot "
            + "swap two files in one step, so the file that was there before had already been replaced. Try "
            + "again, or choose another location."
        case .couldNotConfirm:
            "A copy was written but could not be read back to confirm it matches. Check it before relying on it."
        case .unconfirmedCopyTakenBack:
            "A copy was written but could not be read back to confirm it matches, so it was taken back, and the "
            + "file that was there before is in its place again. Try again, or choose another location."
        case let .earlierFileNotRestored(keptAt):
            "The copy could not be confirmed, and the file that was there before could not be put back in its "
            + "place. ScribeKit has not deleted it: it is in a temporary folder, at "
            + "\(DisplayPath.abbreviated(keptAt)). Move it somewhere safe, then check the file where you saved "
            + "the copy before relying on it."
        case .transcriptNotConvertible:
            "This transcript is not laid out the way ScribeKit writes one, so it cannot be converted to another "
            + "format. Nothing was written. An exact copy can still be exported."
        case let .subtitlesUnavailable(reason):
            reason.explanation + " Subtitles need a recorded start and end for every passage, so nothing was "
            + "written."
        }
    }

    /// Whether choosing a location again could succeed where this failed.
    ///
    /// A full disk, a refused or locked location, a file that appeared, or a
    /// copy that failed its check can all go differently a second time, or
    /// somewhere else. A meeting still being written, a transcript that is
    /// missing, unreadable or cannot be converted, or passage times that
    /// cannot support subtitles, cannot be fixed by choosing again.
    var canTryAgain: Bool {
        switch self {
        case .meetingNotFinished, .folderUnavailable, .transcriptMissing, .transcriptUnreadable,
             .transcriptNotConvertible, .subtitlesUnavailable:
            false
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

/// What a meeting's transcript can be exported as.
///
/// ``markdown`` is the exact copy: `transcript.md` byte for byte, which is the
/// Markdown export and the default. Every other format is a rendition made
/// from the same read of the same bytes, through the same staged and confirmed
/// write. The subtitle formats are offered only when the meeting's recorded
/// passage times support them; see ``TranscriptExporter/subtitleAvailability(for:spanCount:from:)``.
nonisolated enum TranscriptExportFormat: String, CaseIterable, Identifiable, Sendable {

    /// The canonical transcript, byte for byte.
    case markdown

    /// The title, the header's facts and every passage with its time, as
    /// plain UTF-8 text.
    case plainText

    /// The meeting's recorded facts and its passages as structured JSON, with
    /// passage times when they were recorded and pass every check.
    case json

    /// SubRip subtitles, one cue per passage, from recorded passage times.
    case subRip

    /// WebVTT subtitles, one cue per passage, from recorded passage times.
    case webVTT

    var id: String { rawValue }

    /// The extension a file in this format is offered with.
    var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .plainText: "txt"
        case .json: "json"
        case .subRip: "srt"
        case .webVTT: "vtt"
        }
    }

    /// The format's name, as a menu or a save panel shows it.
    var displayName: String {
        switch self {
        case .markdown: "Markdown (Exact Copy)"
        case .plainText: "Plain Text"
        case .json: "JSON"
        case .subRip: "SubRip Subtitles (SRT)"
        case .webVTT: "WebVTT Subtitles (VTT)"
        }
    }

    /// The type a save panel offers the file as.
    var contentType: UTType {
        switch self {
        case .plainText: .plainText
        case .json: .json
        case .markdown, .subRip, .webVTT: UTType(filenameExtension: fileExtension) ?? .plainText
        }
    }

    /// Whether the format places each passage in time, and so is made only
    /// from recorded passage times that pass every check.
    var isSubtitles: Bool {
        switch self {
        case .subRip, .webVTT: true
        case .markdown, .plainText, .json: false
        }
    }
}

/// A transcript export that was written and confirmed.
nonisolated struct TranscriptExportResult: Equatable, Sendable {

    /// Where the file is.
    let destination: URL

    /// How many bytes it holds: for an exact copy, the same number the
    /// transcript held.
    let byteCount: Int

    /// Whether the transcript it was made from matched its seal.
    let integrity: TranscriptIntegrity

    /// What the file was written as.
    let format: TranscriptExportFormat

    /// Why a JSON export carries no passage times; `nil` when it carries them,
    /// and for every format that never does.
    let passageTimesOmitted: SubtitleUnavailableReason?

    /// Creates a result.
    ///
    /// - Parameters:
    ///   - destination: Where the file is.
    ///   - byteCount: How many bytes it holds.
    ///   - integrity: Whether the transcript it was made from matched its seal.
    ///   - format: What it was written as. The exact copy by default.
    ///   - passageTimesOmitted: Why a JSON export carries no passage times.
    init(
        destination: URL,
        byteCount: Int,
        integrity: TranscriptIntegrity,
        format: TranscriptExportFormat = .markdown,
        passageTimesOmitted: SubtitleUnavailableReason? = nil
    ) {
        self.destination = destination
        self.byteCount = byteCount
        self.integrity = integrity
        self.format = format
        self.passageTimesOmitted = passageTimesOmitted
    }
}

/// The filesystem operations an export needs, and nothing else.
///
/// The read side reaches the transcript and, for the formats that carry
/// passage times, the passage-timing sidecar beside it — read, never written.
/// The write side reaches only the location the user picked in a save panel
/// and a staging folder ScribeKit owns on that location's volume. None can
/// address the session record, the review or derived sidecars or a recording,
/// and nothing can write inside a meeting folder, so an export has no path to
/// change any of them.
nonisolated protocol TranscriptExportFiling: Sendable {

    /// Reads a transcript's bytes, exactly as they are on disk.
    ///
    /// - Parameter url: The transcript.
    /// - Returns: Its bytes.
    /// - Throws: ``TranscriptExportError/transcriptMissing`` when it is not
    ///   there, or ``TranscriptExportError/transcriptUnreadable`` when it
    ///   cannot be read.
    func readTranscript(at url: URL) throws -> Data

    /// Reads a meeting's passage-timing sidecar, exactly as it is on disk.
    ///
    /// - Parameter directory: The meeting folder. Only `timing.json` inside
    ///   its metadata directory is read.
    /// - Returns: What is where the sidecar would be: nothing, something that
    ///   could not be read, or its bytes.
    func readPassageTiming(inMeetingAt directory: URL) -> PassageTimingEvidence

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

    func readPassageTiming(inMeetingAt directory: URL) -> PassageTimingEvidence {
        let url = SessionArtifactLayout(directory: directory).timingURL
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return .absent }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        return .recorded(data)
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

/// Copies a meeting's canonical transcript to a location the user chose, or
/// writes it there as plain text, JSON or subtitles.
///
/// The exact copy is the file, byte for byte: nothing is decoded, normalised,
/// re-encoded, summarised or annotated on the way, so Markdown, Unicode,
/// line endings and timestamps arrive exactly as `transcript.md` holds them.
/// The transcript is only read, and the meeting folder gains nothing: a
/// destination inside a meeting folder, or the transcript itself, is refused
/// before anything is written.
///
/// Every other format is a rendition of one read of the transcript — the read
/// the integrity verdict is taken from — made by ``TranscriptRendition``, and
/// is written through exactly the same staged, compared, published and
/// confirmed path as the exact copy. Subtitles are made only from the
/// meeting's recorded passage times, read in the same folder access and
/// checked against that same read; when they cannot support subtitles, the
/// export is refused with the reason and nothing is written. A time is never
/// made up to fill the gap.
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
/// service, and nothing about the transcript but its length, the format and
/// the outcome is logged.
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
        suggestedFilename(for: session, format: .markdown)
    }

    /// The name an export is offered under: the meeting folder's own name
    /// with the format's extension.
    ///
    /// - Parameters:
    ///   - session: The meeting.
    ///   - format: What it will be written as.
    /// - Returns: A filename.
    nonisolated static func suggestedFilename(for session: HistorySession, format: TranscriptExportFormat) -> String {
        let name = session.directory.lastPathComponent
        return (name.isEmpty ? "transcript" : name) + "." + format.fileExtension
    }

    /// Whether a meeting can be exported as subtitles, for a screen deciding
    /// whether to offer them.
    ///
    /// Cheap enough to ask whenever a meeting is shown: given the passage
    /// count of the transcript History parsed, it reads `timing.json` and
    /// nothing else, and takes the transcript's integrity from the verdict
    /// History listed the meeting with. Without a count — History has no
    /// parsed transcript for the meeting — it reads the transcript too, in
    /// the same folder access, and takes both from those bytes rather than
    /// claim a count it does not have. An export checks everything again
    /// against the transcript it reads, so a transcript that changed after
    /// it was listed is refused then, whatever this said.
    ///
    /// - Parameters:
    ///   - session: The meeting, as History listed it.
    ///   - spanCount: How many passages History found in its transcript, or
    ///     `nil` when History has not parsed it.
    ///   - saveFolder: The save folder it was found in, whose security-scoped
    ///     access is held for exactly the length of the read.
    /// - Returns: Whether subtitles can be offered, and why not when they
    ///   cannot.
    func subtitleAvailability(
        for session: HistorySession,
        spanCount: Int?,
        from saveFolder: URL?
    ) -> SubtitleAvailability {
        guard session.status != .inProgress else { return .unavailable(.meetingStillOpen) }
        let evidence: PassageTimingEvidence
        let transcript: Data?
        do {
            (evidence, transcript) = try withFolderAccess(saveFolder) {
                let evidence = files.readPassageTiming(inMeetingAt: session.directory)
                guard spanCount == nil, evidence != .absent else { return (evidence, nil) }
                return (evidence, try? files.readTranscript(at: session.transcriptURL))
            }
        } catch {
            return .unavailable(.timingUnreadable)
        }

        let integrity: TranscriptIntegrity
        let passages: Int
        if let spanCount {
            integrity = session.integrity
            passages = spanCount
        } else if let transcript {
            integrity = session.integrity(of: TranscriptSeal.sealing(transcript))
            passages = Self.passageCount(of: transcript)
        } else if evidence == .absent {
            return .unavailable(.timingNotRecorded)
        } else {
            return .unavailable(.transcriptUnreadable)
        }
        switch PassageTimingValidation.validate(
            evidence,
            for: session,
            integrity: integrity,
            spanCount: passages
        ) {
        case .success: return .available
        case let .failure(reason): return .unavailable(reason)
        }
    }

    /// Exports one meeting's transcript in a chosen format.
    ///
    /// ``TranscriptExportFormat/markdown`` is the exact copy, identical to
    /// ``export(_:from:to:)``. Every other format is rendered from the same
    /// read the integrity verdict is taken from and written through the same
    /// confirmed path. The subtitle formats read the passage-timing sidecar
    /// in the same folder access and are refused, with nothing written, when
    /// it cannot support them; JSON reads it too and carries the times only
    /// when they pass every check, saying why not when they do not. Plain
    /// text never reads it.
    ///
    /// - Parameters:
    ///   - session: The meeting, as History listed it.
    ///   - format: What to write.
    ///   - displayName: The user's own name for the meeting, from its derived
    ///     sidecar, or `nil`. Plain text and JSON label it as the user's and
    ///     keep the recorded title; the other formats do not carry it.
    ///   - saveFolder: The save folder it was found in, whose security-scoped
    ///     access is held for exactly the length of the read and the write.
    ///   - destination: Where the user asked for the file, in a save panel
    ///     that asked before replacing a file already there.
    /// - Returns: The confirmed file.
    /// - Throws: ``TranscriptExportError`` describing why nothing, or nothing
    ///   trustworthy, was written.
    func export(
        _ session: HistorySession,
        as format: TranscriptExportFormat,
        displayName: String? = nil,
        from saveFolder: URL?,
        to destination: URL
    ) throws -> TranscriptExportResult {
        guard format != .markdown else { return try export(session, from: saveFolder, to: destination) }
        guard session.status != .inProgress else { throw TranscriptExportError.meetingNotFinished }

        // Plain text never carries passage times, so it never reads them.
        let readsTiming = format == .json || format.isSubtitles
        let (data, evidence, replacingExisting) = try withFolderAccess(saveFolder) {
            () throws -> (Data, PassageTimingEvidence, Bool) in
            try Self.validate(
                destination: destination,
                for: session,
                saveFolder: saveFolder,
                isMeetingDirectory: { files.isMeetingDirectory($0) }
            )
            // What is there now is what the save panel asked about.
            let replacingExisting = files.itemExists(at: destination)
            let data = try files.readTranscript(at: session.transcriptURL)
            let evidence = readsTiming ? files.readPassageTiming(inMeetingAt: session.directory) : .absent
            return (data, evidence, replacingExisting)
        }
        let integrity = session.integrity(of: TranscriptSeal.sealing(data))

        let (output, omitted) = try render(
            data,
            as: format,
            session: session,
            displayName: displayName,
            integrity: integrity,
            evidence: evidence
        )

        try withFolderAccess(saveFolder) {
            try writeConfirmedCopy(output, to: destination, replacingExisting: replacingExisting)
        }

        ScribeKitLog.history.info(
            "Transcript exported as \(format.rawValue, privacy: .public): \(output.count, privacy: .public) bytes"
        )
        return TranscriptExportResult(
            destination: destination,
            byteCount: output.count,
            integrity: integrity,
            format: format,
            passageTimesOmitted: omitted
        )
    }

    /// Renders one read of a transcript in the chosen format.
    ///
    /// - Parameters:
    ///   - data: The transcript's bytes, as read.
    ///   - format: What to render.
    ///   - session: The meeting, as History listed it.
    ///   - displayName: The user's own name for the meeting, or `nil`.
    ///   - integrity: The verdict on `data`.
    ///   - evidence: What the same folder access found where `timing.json`
    ///     would be.
    /// - Returns: The bytes to write, and why a JSON rendition carries no
    ///   passage times.
    /// - Throws: ``TranscriptExportError/transcriptNotConvertible`` when the
    ///   bytes are not a ScribeKit transcript, or
    ///   ``TranscriptExportError/subtitlesUnavailable(_:)`` when subtitles
    ///   cannot be made.
    private func render(
        _ data: Data,
        as format: TranscriptExportFormat,
        session: HistorySession,
        displayName: String?,
        integrity: TranscriptIntegrity,
        evidence: PassageTimingEvidence
    ) throws -> (Data, SubtitleUnavailableReason?) {
        switch format {
        case .markdown:
            // The exact copy is never rendered: it is the bytes that were read.
            return (data, nil)

        case .plainText:
            let document = try Self.convertibleDocument(from: data)
            let text = TranscriptRendition.plainText(of: document, session: session, displayName: displayName)
            return (Data(text.utf8), nil)

        case .json:
            let document = try Self.convertibleDocument(from: data)
            let timings = PassageTimingValidation.validate(
                evidence,
                for: session,
                integrity: integrity,
                spanCount: document.spans.count
            )
            let json: String
            do {
                json = try TranscriptRendition.json(
                    of: document,
                    session: session,
                    displayName: displayName,
                    integrity: integrity,
                    timings: timings
                )
            } catch {
                ScribeKitLog.history.error("Transcript export refused: the JSON could not be encoded")
                throw TranscriptExportError.transcriptNotConvertible
            }
            guard case let .failure(reason) = timings else { return (Data(json.utf8), nil) }
            ScribeKitLog.history.info("Transcript JSON carries no passage times: \(reason.code, privacy: .public)")
            return (Data(json.utf8), reason)

        case .subRip, .webVTT:
            let document = try Self.convertibleDocument(from: data)
            let validated = PassageTimingValidation.cues(
                for: document,
                evidence: evidence,
                session: session,
                integrity: integrity
            )
            switch validated {
            case let .success(cues):
                let text = format == .subRip ? TranscriptRendition.subRip(cues) : TranscriptRendition.webVTT(cues)
                return (Data(text.utf8), nil)
            case let .failure(reason):
                ScribeKitLog.history.error("Subtitles refused: \(reason.code, privacy: .public); nothing was written")
                throw TranscriptExportError.subtitlesUnavailable(reason)
            }
        }
    }

    /// How many passages a transcript has, as History and every rendition
    /// count them: none when the bytes are not a ScribeKit transcript.
    ///
    /// - Parameter data: The transcript's bytes.
    /// - Returns: The number of passages.
    private nonisolated static func passageCount(of data: Data) -> Int {
        (try? convertibleDocument(from: data))?.spans.count ?? 0
    }

    /// Reads transcript bytes as a ScribeKit transcript whose passages can be
    /// told apart, decoding them as History does.
    ///
    /// - Parameter data: The transcript's bytes.
    /// - Returns: The parsed document.
    /// - Throws: ``TranscriptExportError/transcriptNotConvertible`` when the
    ///   bytes are not UTF-8 text or not in ScribeKit's layout.
    private nonisolated static func convertibleDocument(from data: Data) throws -> TranscriptDocument {
        guard let text = String(data: data, encoding: .utf8) else {
            ScribeKitLog.history.error("Transcript export refused: the transcript is not UTF-8 text")
            throw TranscriptExportError.transcriptNotConvertible
        }
        let document = TranscriptDocument.parse(text)
        guard document.isScribeKitTranscript else {
            ScribeKitLog.history.error("Transcript export refused: the transcript is not in ScribeKit's layout")
            throw TranscriptExportError.transcriptNotConvertible
        }
        return document
    }

    /// Exports one meeting's transcript as an exact copy.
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
    /// as it was. After it, a copy that cannot be confirmed where it landed
    /// is dealt with by how it got there; see
    /// ``takeBackUnconfirmed(_:wasRead:at:)``. The staging folder is removed
    /// on every path but one: when it still holds the file the user had, so
    /// that nothing of theirs is deleted with it.
    ///
    /// - Parameters:
    ///   - data: The transcript's bytes.
    ///   - destination: Where the user asked for the copy.
    ///   - replacingExisting: Whether a file at the destination may be
    ///     replaced.
    /// - Throws: ``TranscriptExportError``.
    private func writeConfirmedCopy(_ data: Data, to destination: URL, replacingExisting: Bool) throws {
        let staging = try writing { try files.makeStagingDirectory(for: destination) }
        var keepsStaging = false
        defer { if !keepsStaging { try? files.removeItem(at: staging) } }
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

        let landed = try? files.readCopy(at: destination)
        guard landed != data else { return }
        do {
            try takeBackUnconfirmed(publication, wasRead: landed != nil, at: destination)
        } catch TranscriptExportError.earlierFileNotRestored(let keptAt) {
            keepsStaging = true
            throw TranscriptExportError.earlierFileNotRestored(keptAt: keptAt)
        }
    }

    /// Deals with a published copy that could not be confirmed where it
    /// landed, and says what became of it.
    ///
    /// - An exchanged file is exchanged back, which puts the file the user
    ///   had back in its place and moves the copy into the staging folder, to
    ///   be removed with it. When the exchange fails and the copy is known to
    ///   be wrong, the copy is removed and the earlier file moved back into
    ///   the empty place instead. When neither works, the earlier file is
    ///   left where the copy was staged, never deleted.
    /// - A created or replaced copy that does not match is removed, so that
    ///   it is not mistaken for the transcript. One that could not be read at
    ///   all is left where the user put it and reported as unconfirmed.
    ///
    /// - Parameters:
    ///   - publication: How the copy reached the destination.
    ///   - wasRead: Whether the copy could be read back at all: `true` when
    ///     it was read and differed, `false` when reading it failed.
    ///   - destination: Where the copy landed.
    /// - Throws: Always: the ``TranscriptExportError`` that says what the
    ///   destination now holds.
    private func takeBackUnconfirmed(_ publication: StagedPublication, wasRead: Bool, at destination: URL) throws {
        switch publication {
        case let .exchanged(previous):
            if (try? files.exchange(previous, with: destination)) != nil {
                guard wasRead else {
                    ScribeKitLog.history.error("Transcript export not confirmed; the replaced file was put back")
                    throw TranscriptExportError.unconfirmedCopyTakenBack
                }
                ScribeKitLog.history.error("Transcript export did not match where it landed; the replaced file was put back")
                throw TranscriptExportError.verificationFailed
            }
            if wasRead {
                try? files.removeItem(at: destination)
                if (try? files.publish(previous, to: destination, replacingExisting: false)) != nil {
                    ScribeKitLog.history.error("Transcript export did not match where it landed; the replaced file was moved back")
                    throw TranscriptExportError.verificationFailed
                }
            }
            ScribeKitLog.history.error("Transcript export not confirmed and the replaced file could not be put back; it was kept")
            throw TranscriptExportError.earlierFileNotRestored(keptAt: previous)
        case .created, .replaced:
            guard wasRead else {
                ScribeKitLog.history.error("Transcript export written but not confirmed")
                throw TranscriptExportError.couldNotConfirm
            }
            try? files.removeItem(at: destination)
            ScribeKitLog.history.error("Transcript export did not match where it landed and was not kept")
            if case .replaced = publication { throw TranscriptExportError.replacedCopyNotKept }
            throw TranscriptExportError.verificationFailed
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
    /// meeting folder is the meeting folder. A destination that is itself a
    /// link is checked twice: where the link points, and where the link is,
    /// because the copy replaces the link rather than writing through it. A
    /// destination directly in the save folder is allowed — History lists
    /// folders, not files, so a copy there is not mistaken for a meeting —
    /// and one in any meeting folder below it is not.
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

        let targets = [resolved(destination), placeWritten(destination)]
        if targets.contains(resolved(session.transcriptURL)) {
            throw TranscriptExportError.destinationIsTranscript
        }
        let meeting = resolved(session.directory)
        if targets.contains(where: { isInside($0, meeting) }) {
            throw TranscriptExportError.destinationInsideMeeting
        }
        guard let saveFolder else { return }
        let folder = resolved(saveFolder)
        // Anything deeper than the save folder's own level sits in one of its
        // subfolders; refuse it when that subfolder is a meeting.
        for target in targets where isInside(target, folder) && target.count > folder.count + 1 {
            let subfolder = URL(filePath: NSString.path(withComponents: Array(target.prefix(folder.count + 1))),
                                directoryHint: .isDirectory)
            if isMeetingDirectory(subfolder) {
                throw TranscriptExportError.destinationInsideMeeting
            }
        }
    }

    /// Where a copy is written: the location's folder with symbolic links
    /// resolved, and its own name as it is, since a rename replaces a link
    /// there rather than following it.
    ///
    /// - Parameter url: The location.
    /// - Returns: Its components.
    private nonisolated static func placeWritten(_ url: URL) -> [String] {
        let standard = url.standardizedFileURL
        let parent = standard.deletingLastPathComponent().resolvingSymlinksInPath()
        return parent.appending(path: standard.lastPathComponent).standardizedFileURL.pathComponents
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
