//
//  TranscriptExportTests.swift
//  ScribeKitTests
//

import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import ScribeKit

/// Export file operations in memory, able to fail or corrupt on demand, so the
/// exporter's refusal and confirmation paths are testable without arranging a
/// failing disk.
///
/// Staged and published copies live in one table of paths, as they would on
/// one volume: staging folders are paths under `/staging/`, a publication
/// moves a staged entry to the destination, and an exchange swaps two.
private nonisolated final class FakeExportFiles: TranscriptExportFiling, @unchecked Sendable {

    private struct State {
        var transcripts: [String: Data] = [:]
        var meetingDirectories: Set<String> = []
        var files: [String: Data] = [:]
        var stagingFolders = 0
        var removals: [String] = []
        var stagingError: (any Error)?
        var writeError: (any Error)?
        var publishError: (any Error)?
        var corruptsStaged = false
        var corruptsPublished = false
        var stagedReadBackFails = false
        var readBackFails = false
        var appearing: Data?
        var exchangeFails = false
        var exchangesUnsupported = false
        var laterPublicationsFail = false
        var publications: [StagedPublication] = []
        var timings: [String: PassageTimingEvidence] = [:]
        var timingReads: [String] = []
        var transcriptReads = 0
    }

    private let state = Mutex(State())

    func addTranscript(_ data: Data, at url: URL) {
        state.withLock { $0.transcripts[url.path(percentEncoded: false)] = data }
    }

    func removeTranscript(at url: URL) {
        state.withLock { $0.transcripts[url.path(percentEncoded: false)] = nil }
    }

    /// Puts a file at a location before the export starts.
    func addFile(_ data: Data, at url: URL) {
        state.withLock { $0.files[url.path(percentEncoded: false)] = data }
    }

    /// Sets what reading a meeting folder's passage-timing sidecar finds.
    func setPassageTiming(_ evidence: PassageTimingEvidence, inMeetingAt directory: URL) {
        state.withLock { $0.timings[directory.path(percentEncoded: false)] = evidence }
    }

    func failStaging(_ error: any Error) { state.withLock { $0.stagingError = error } }
    func failWrites(_ error: any Error = CocoaError(.fileWriteUnknown)) { state.withLock { $0.writeError = error } }
    func failPublishing(_ error: any Error) { state.withLock { $0.publishError = error } }
    func clearFaults() {
        state.withLock {
            $0.stagingError = nil
            $0.writeError = nil
            $0.publishError = nil
        }
    }
    func corruptStagedCopies() { state.withLock { $0.corruptsStaged = true } }
    /// Damages the next copy published, and only that one, as a fault on
    /// the way to the disk would.
    func corruptPublishedCopies() { state.withLock { $0.corruptsPublished = true } }
    func failStagedReadBack() { state.withLock { $0.stagedReadBackFails = true } }
    func failReadBack() { state.withLock { $0.readBackFails = true } }
    func failExchanges() { state.withLock { $0.exchangeFails = true } }

    /// Publishes a replacement the way a volume that cannot exchange two
    /// files does: the earlier file is gone once the copy lands.
    func makeExchangesUnsupported() { state.withLock { $0.exchangesUnsupported = true } }

    /// Lets the first publication through and fails every one after it.
    func failLaterPublications() { state.withLock { $0.laterPublicationsFail = true } }

    /// Makes a file appear at the destination after the export has started
    /// and before the copy is published.
    func makeFileAppear(_ data: Data) { state.withLock { $0.appearing = data } }

    func copy(at url: URL) -> Data? { state.withLock { $0.files[url.path(percentEncoded: false)] } }
    var removals: [String] { state.withLock { $0.removals } }
    var publications: [StagedPublication] { state.withLock { $0.publications } }
    var transcriptBytes: [String: Data] { state.withLock { $0.transcripts } }

    /// The meeting folders whose passage-timing sidecar was read, in order.
    var timingReads: [String] { state.withLock { $0.timingReads } }

    /// How many times a transcript was read.
    var transcriptReads: Int { state.withLock { $0.transcriptReads } }

    /// Every file written outside a staging folder.
    var writtenFiles: [String: Data] { state.withLock { $0.files.filter { !$0.key.hasPrefix("/staging/") } } }

    /// Every path still under a staging folder.
    var stagedLeftovers: [String] {
        state.withLock { $0.files.keys.filter { $0.hasPrefix("/staging/") }.sorted() }
    }

    func readTranscript(at url: URL) throws -> Data {
        let data = state.withLock { state in
            state.transcriptReads += 1
            return state.transcripts[url.path(percentEncoded: false)]
        }
        guard let data else { throw TranscriptExportError.transcriptMissing }
        return data
    }

    func readPassageTiming(inMeetingAt directory: URL) -> PassageTimingEvidence {
        state.withLock { state in
            let path = directory.path(percentEncoded: false)
            state.timingReads.append(path)
            return state.timings[path] ?? .absent
        }
    }

    func isMeetingDirectory(_ url: URL) -> Bool {
        state.withLock { $0.meetingDirectories.contains(url.standardizedFileURL.path(percentEncoded: false)) }
    }

    func itemExists(at url: URL) -> Bool {
        state.withLock { $0.files[url.path(percentEncoded: false)] != nil }
    }

    func makeStagingDirectory(for destination: URL) throws -> URL {
        try state.withLock { state in
            if let error = state.stagingError { throw error }
            state.stagingFolders += 1
            return URL(filePath: "/staging/\(state.stagingFolders)", directoryHint: .isDirectory)
        }
    }

    func writeStagedCopy(_ data: Data, to url: URL) throws {
        try state.withLock { state in
            if let error = state.writeError {
                // A write that fails partway leaves part of a file behind.
                state.files[url.path(percentEncoded: false)] = data.prefix(data.count / 2)
                throw error
            }
            state.files[url.path(percentEncoded: false)] = state.corruptsStaged ? data.dropLast() : data
        }
    }

    func readCopy(at url: URL) throws -> Data {
        try state.withLock { state in
            let path = url.path(percentEncoded: false)
            let isStaged = path.hasPrefix("/staging/")
            if isStaged ? state.stagedReadBackFails : state.readBackFails { throw CocoaError(.fileReadNoPermission) }
            guard let data = state.files[path] else { throw CocoaError(.fileNoSuchFile) }
            return data
        }
    }

    func publish(_ staged: URL, to destination: URL, replacingExisting: Bool) throws -> StagedPublication {
        try state.withLock { state in
            let source = staged.path(percentEncoded: false)
            let target = destination.path(percentEncoded: false)
            if let appearing = state.appearing {
                state.files[target] = appearing
                state.appearing = nil
            }
            if let error = state.publishError { throw error }
            if state.laterPublicationsFail, !state.publications.isEmpty { throw POSIXError(.EIO) }
            guard let copy = state.files.removeValue(forKey: source) else { throw CocoaError(.fileNoSuchFile) }
            let landed = state.corruptsPublished ? copy.dropLast() : copy
            state.corruptsPublished = false
            let publication: StagedPublication
            if let previous = state.files[target] {
                guard replacingExisting else {
                    state.files[source] = copy
                    throw StagedWriteFailure.destinationExists
                }
                if state.exchangesUnsupported {
                    publication = .replaced
                } else {
                    state.files[source] = previous
                    publication = .exchanged(previous: staged)
                }
            } else {
                publication = .created
            }
            state.files[target] = landed
            state.publications.append(publication)
            return publication
        }
    }

    func exchange(_ first: URL, with second: URL) throws {
        try state.withLock { state in
            if state.exchangeFails { throw POSIXError(.EIO) }
            let a = first.path(percentEncoded: false)
            let b = second.path(percentEncoded: false)
            (state.files[a], state.files[b]) = (state.files[b], state.files[a])
        }
    }

    func removeItem(at url: URL) throws {
        state.withLock { state in
            let path = url.path(percentEncoded: false)
            let folder = path.hasSuffix("/") ? path : path + "/"
            for key in state.files.keys where key == path || key.hasPrefix(folder) {
                state.files[key] = nil
            }
            state.removals.append(path)
        }
    }
}

/// A remembered save folder, without a bookmark or the sandbox.
private nonisolated final class ExportSaveLocation: SaveLocationPersisting, @unchecked Sendable {
    let folder: URL
    init(_ folder: URL) { self.folder = folder }
    func save(_ url: URL) throws {}
    func restore() throws -> URL? { folder }
    func clear() throws {}
}

@Suite("Transcript export")
struct TranscriptExportTests {

    private let saveFolder = URL(filePath: "/Users/example/Meetings", directoryHint: .isDirectory)
    private let target = URL(filePath: "/Users/example/Desktop/copy.md")
    private let bytes = Data(TranscriptIntegrityTests.unicodeMarkdown.utf8)

    /// Where the fake stages the first copy written to ``target``.
    private let stagedCopy = URL(filePath: "/staging/1/copy.md")

    private func session(
        _ name: String = "2026-08-29-closures-walkthrough",
        status: HistorySessionStatus = .completed,
        seal: TranscriptSeal? = nil
    ) -> HistorySession {
        let directory = saveFolder.appending(path: name, directoryHint: .isDirectory)
        return HistorySession(
            directory: directory,
            sessionID: UUID(),
            title: "Closures Walkthrough",
            status: status,
            startedAt: TranscriptFixture.startedAt,
            endedAt: status == .inProgress ? nil : TranscriptFixture.startedAt.addingTimeInterval(60),
            sourceNames: ["QuickTime Player"],
            localeIdentifier: "en-US",
            transcriptURL: SessionArtifactLayout(directory: directory).transcriptURL,
            transcript: SessionFileInfo(byteCount: bytes.count, modifiedAt: nil),
            audioRetention: nil,
            audio: nil,
            transcriptSeal: seal
        )
    }

    private func exporter(_ files: FakeExportFiles) -> TranscriptExporter {
        TranscriptExporter(files: files, access: FakeSecurityScopedAccess())
    }

    @Test("A copy is the transcript's bytes, and the verdict comes from those bytes")
    func copyIsExact() async throws {
        let files = FakeExportFiles()
        let sealed = session(seal: .sealing(bytes))
        files.addTranscript(bytes, at: sealed.transcriptURL)

        let result = try await exporter(files).export(sealed, from: saveFolder, to: target)

        #expect(files.copy(at: target) == bytes)
        #expect(result == TranscriptExportResult(destination: target, byteCount: bytes.count, integrity: .verified))
        #expect(files.transcriptBytes == [sealed.transcriptURL.path(percentEncoded: false): bytes])
        #expect(files.publications == [.created])
        #expect(files.stagedLeftovers.isEmpty)
        #expect(files.removals == ["/staging/1/"])
    }

    @Test("A staged copy that does not match is never published, and the destination is untouched")
    func mismatchedStagedCopyIsNotPublished() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(Data("the user's earlier copy".utf8), at: target)
        files.corruptStagedCopies()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == Data("the user's earlier copy".utf8))
        #expect(files.publications.isEmpty)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A staged copy that cannot be read back is never published")
    func unreadableStagedCopyIsNotPublished() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.failStagedReadBack()

        await #expect(throws: TranscriptExportError.writeFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == nil)
        #expect(files.publications.isEmpty)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A new copy that does not match where it landed is removed")
    func mismatchedNewCopyIsRemoved() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.corruptPublishedCopies()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == nil)
        #expect(files.removals.contains(target.path(percentEncoded: false)))
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A replacement that does not match where it landed is exchanged back, restoring the earlier file")
    func mismatchedReplacementRestoresTheEarlierFile() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        let earlier = Data("the user's earlier copy".utf8)
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(earlier, at: target)
        files.corruptPublishedCopies()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A mismatched replacement that cannot be exchanged back is removed, and the earlier file moved back")
    func unexchangeableReplacementMovesTheEarlierFileBack() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        let earlier = Data("the user's earlier copy".utf8)
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(earlier, at: target)
        files.corruptPublishedCopies()
        files.failExchanges()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.publications == [.exchanged(previous: stagedCopy), .created])
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("An earlier file that can be neither exchanged nor moved back is kept, never deleted, and its place named")
    func earlierFileThatCannotBePutBackIsKept() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        let earlier = Data("the user's earlier copy".utf8)
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(earlier, at: target)
        files.corruptPublishedCopies()
        files.failExchanges()
        files.failLaterPublications()

        await #expect(throws: TranscriptExportError.earlierFileNotRestored(keptAt: stagedCopy)) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: stagedCopy) == earlier)
        #expect(files.copy(at: target) == nil)
        #expect(!files.removals.contains("/staging/1/"))
    }

    @Test("A replacement that cannot be read back is taken back, and the earlier file exchanged back into its place")
    func unconfirmedReplacementIsTakenBack() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        let earlier = Data("the user's earlier copy".utf8)
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(earlier, at: target)
        files.failReadBack()

        await #expect(throws: TranscriptExportError.unconfirmedCopyTakenBack) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("An unconfirmed replacement that cannot be exchanged back leaves both files, and names where the earlier is")
    func unconfirmedReplacementThatCannotBeTakenBackKeepsBoth() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        let earlier = Data("the user's earlier copy".utf8)
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(earlier, at: target)
        files.failReadBack()
        files.failExchanges()

        await #expect(throws: TranscriptExportError.earlierFileNotRestored(keptAt: stagedCopy)) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == bytes)
        #expect(files.copy(at: stagedCopy) == earlier)
        #expect(!files.removals.contains("/staging/1/"))
    }

    @Test("Where files cannot be exchanged, a replacement that does not match is removed, and the message says so")
    func mismatchedReplacementWithoutExchangeIsRemoved() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(Data("the user's earlier copy".utf8), at: target)
        files.makeExchangesUnsupported()
        files.corruptPublishedCopies()

        await #expect(throws: TranscriptExportError.replacedCopyNotKept) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.publications == [.replaced])
        #expect(files.copy(at: target) == nil)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("Where files cannot be exchanged, a replacement that cannot be read back is left and reported as unconfirmed")
    func unconfirmedReplacementWithoutExchangeIsLeft() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(Data("the user's earlier copy".utf8), at: target)
        files.makeExchangesUnsupported()
        files.failReadBack()

        await #expect(throws: TranscriptExportError.couldNotConfirm) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == bytes)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("The message for an earlier file that could not be put back says where it is")
    func keptEarlierFileIsNamed() {
        let kept = URL(filePath: "/private/var/folders/ab/T/TemporaryItems/NSIRD_ScribeKit/copy.md")
        let message = TranscriptExportError.earlierFileNotRestored(keptAt: kept).errorDescription ?? ""
        #expect(message.contains(kept.path(percentEncoded: false)))
    }

    @Test("A copy that cannot be read back where it landed is reported as unconfirmed and left where the user put it")
    func unconfirmedCopyIsLeft() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.failReadBack()

        await #expect(throws: TranscriptExportError.couldNotConfirm) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == bytes)
        #expect(!files.removals.contains(target.path(percentEncoded: false)))
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A file that was at the destination when the export started is the one the panel asked about, and is replaced")
    func agreedReplacementReplaces() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(Data("earlier".utf8), at: target)

        _ = try await exporter(files).export(unsealed, from: saveFolder, to: target)

        #expect(files.copy(at: target) == bytes)
        #expect(files.publications == [.exchanged(previous: URL(filePath: "/staging/1/copy.md"))])
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A file that appears at the destination after the export started is left alone and reported")
    func appearingFileIsLeftAlone() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.makeFileAppear(Data("someone else's file".utf8))

        await #expect(throws: TranscriptExportError.destinationExists) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == Data("someone else's file".utf8))
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A failed write is reported as one, leaves no copy and leaves an earlier file as it was")
    func failedWriteLeavesNothing() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(Data("earlier".utf8), at: target)
        files.failWrites(POSIXError(.EIO))

        await #expect(throws: TranscriptExportError.writeFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == Data("earlier".utf8))
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("Each way a write can fail is reported in terms the user can act on", arguments: [
        (POSIXError(.ENOSPC) as any Error, TranscriptExportError.notEnoughSpace),
        (POSIXError(.EDQUOT), .notEnoughSpace),
        (CocoaError(.fileWriteOutOfSpace), .notEnoughSpace),
        (POSIXError(.EACCES), .permissionDenied),
        (POSIXError(.EPERM), .permissionDenied),
        (CocoaError(.fileWriteNoPermission), .permissionDenied),
        (POSIXError(.EROFS), .readOnlyVolume),
        (CocoaError(.fileWriteVolumeReadOnly), .readOnlyVolume),
        (StagedWriteFailure.destinationLocked, .destinationLocked),
        (POSIXError(.EISDIR), .invalidDestination),
        (POSIXError(.EIO), .writeFailed),
        (CocoaError(.fileWriteUnknown), .writeFailed),
        (NSError(domain: "elsewhere", code: 1), .writeFailed)
    ])
    func failuresAreClassified(error: any Error, expected: TranscriptExportError) async throws {
        for step in ["staging", "writing", "publishing"] {
            let files = FakeExportFiles()
            let unsealed = session()
            files.addTranscript(bytes, at: unsealed.transcriptURL)
            switch step {
            case "staging": files.failStaging(error)
            case "writing": files.failWrites(error)
            default: files.failPublishing(error)
            }

            await #expect(throws: expected, "while \(step)") {
                try await exporter(files).export(unsealed, from: saveFolder, to: target)
            }
            #expect(files.copy(at: target) == nil, "while \(step)")
            #expect(files.stagedLeftovers.isEmpty, "while \(step)")
        }
    }

    @Test("A POSIX error wrapped by Foundation is classified by the error it wraps")
    func wrappedPOSIXErrorsAreClassified() {
        let wrapped = CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC) as NSError])
        #expect(StagedWriteFailure(wrapped) == .notEnoughSpace)
        #expect(StagedWriteFailure(NSError(domain: NSPOSIXErrorDomain, code: Int(EROFS))) == .readOnlyVolume)
    }

    @Test("Only failures that choosing again could fix offer to try again")
    func tryAgainIsOfferedOnlyWhereItCanHelp() {
        #expect(TranscriptExportError.notEnoughSpace.canTryAgain)
        #expect(TranscriptExportError.destinationLocked.canTryAgain)
        #expect(TranscriptExportError.destinationExists.canTryAgain)
        #expect(TranscriptExportError.verificationFailed.canTryAgain)
        #expect(TranscriptExportError.replacedCopyNotKept.canTryAgain)
        #expect(TranscriptExportError.unconfirmedCopyTakenBack.canTryAgain)
        #expect(TranscriptExportError.earlierFileNotRestored(keptAt: URL(filePath: "/tmp/copy.md")).canTryAgain)
        #expect(TranscriptExportError.destinationInsideMeeting.canTryAgain)
        #expect(!TranscriptExportError.meetingNotFinished.canTryAgain)
        #expect(!TranscriptExportError.transcriptMissing.canTryAgain)
        #expect(!TranscriptExportError.transcriptUnreadable.canTryAgain)
        #expect(!TranscriptExportError.folderUnavailable.canTryAgain)
    }

    @Test("Every message but the one locating a kept file says what happened without naming a path")
    func messagesNameNoPath() {
        let all: [TranscriptExportError] = [
            .meetingNotFinished, .folderUnavailable, .transcriptMissing, .transcriptUnreadable, .invalidDestination,
            .destinationIsTranscript, .destinationInsideMeeting, .writeFailed, .notEnoughSpace, .permissionDenied,
            .readOnlyVolume, .destinationLocked, .destinationExists, .verificationFailed, .replacedCopyNotKept,
            .couldNotConfirm, .unconfirmedCopyTakenBack
        ]
        for error in all {
            let message = error.errorDescription ?? ""
            #expect(!message.isEmpty)
            #expect(!message.contains("/"))
        }
    }

    @Test("Destinations are refused by where they are, not by their name")
    func destinationValidation() throws {
        let meeting = session()
        let validate = { (url: URL) in
            try TranscriptExporter.validate(destination: url, for: meeting, saveFolder: saveFolder) { _ in true }
        }

        #expect(throws: TranscriptExportError.destinationIsTranscript) { try validate(meeting.transcriptURL) }
        #expect(throws: TranscriptExportError.destinationIsTranscript) {
            try validate(meeting.directory.appending(path: "./sub/../transcript.md"))
        }
        #expect(throws: TranscriptExportError.destinationInsideMeeting) {
            try validate(meeting.directory.appending(path: "copy.md"))
        }
        #expect(throws: TranscriptExportError.destinationInsideMeeting) {
            try validate(saveFolder.appending(path: "another-meeting/transcript.md"))
        }
        #expect(throws: TranscriptExportError.invalidDestination) {
            try validate(URL(filePath: "/Users/example/Desktop/", directoryHint: .isDirectory))
        }
        // Beside the meetings, and anywhere outside the save folder, is fine;
        // so is a folder under the save folder that is not a meeting.
        try validate(saveFolder.appending(path: "transcript.md"))
        try validate(URL(filePath: "/Users/example/Desktop/transcript.md"))
        try TranscriptExporter.validate(
            destination: saveFolder.appending(path: "Exports/copy.md"),
            for: meeting,
            saveFolder: saveFolder
        ) { _ in false }
    }

    @Test("The offered name is the meeting folder's own, as Markdown")
    func suggestedName() {
        #expect(TranscriptExporter.suggestedFilename(for: session("2026-08-29-standup-2")) == "2026-08-29-standup-2.md")
    }

    // MARK: - History screen

    /// A History model over an in-memory folder holding one meeting, with an
    /// exporter over in-memory files and a save panel that answers `answer`,
    /// in `format` or whichever format the panel offered first, with that
    /// format's extension.
    @MainActor
    private func makeModel(
        status: SessionRecoveryStatus = .completed,
        answer: URL?,
        format: TranscriptExportFormat? = nil,
        displayName: String? = nil
    ) throws -> (HistoryModel, FakeExportFiles, () -> [TranscriptExportRequest]) {
        let store = FakeHistoryStore()
        let directory = saveFolder.appending(path: "2026-08-29-closures-walkthrough", directoryHint: .isDirectory)
        let text = TranscriptFixture.transcript(texts: ["A closure captures the variables it refers to."])
        let sessionID = UUID()
        if let displayName {
            store.addDerived(try DerivedSessionState(sessionID: sessionID, displayName: displayName).encoded(), to: directory)
        }
        try store.addSession(
            directory,
            in: saveFolder,
            metadata: SessionRecoveryMetadata(
                sessionID: sessionID,
                title: "Closures Walkthrough",
                startedAt: TranscriptFixture.startedAt,
                sourceNames: ["QuickTime Player"],
                localeIdentifier: "en-US",
                status: status,
                endedAt: status == .inProgress ? nil : TranscriptFixture.startedAt.addingTimeInterval(60),
                transcriptSeal: .sealing(Data(text.utf8))
            ),
            transcript: text
        )
        let other = saveFolder.appending(path: "2026-08-30-standup", directoryHint: .isDirectory)
        try store.addSession(other, in: saveFolder, metadata: nil,
                             transcript: TranscriptFixture.transcript(title: "Standup", texts: ["Nothing."]))
        let files = FakeExportFiles()
        files.addTranscript(Data(text.utf8), at: SessionArtifactLayout(directory: directory).transcriptURL)
        var requests: [TranscriptExportRequest] = []
        let model = HistoryModel(
            service: HistoryService(store: store, access: FakeSecurityScopedAccess()),
            saveLocation: ExportSaveLocation(saveFolder),
            exporter: TranscriptExporter(files: files, access: FakeSecurityScopedAccess()),
            chooseExportDestination: { request in
                requests.append(request)
                let chosen = format ?? request.initialFormat
                return answer.map {
                    TranscriptExportChoice(
                        destination: $0.deletingPathExtension().appendingPathExtension(chosen.fileExtension),
                        format: chosen
                    )
                }
            }
        )
        return (model, files, { requests })
    }

    @Test("Cancelling the save panel writes nothing and says nothing")
    @MainActor
    func cancelWritesNothing() async throws {
        let (model, files, _) = try makeModel(answer: nil)
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)

        await model.exportTranscript(of: session)

        #expect(model.exportState == .idle)
        #expect(files.copy(at: target) == nil)
    }

    @Test("A verified export is reported against its meeting, and cleared when another is selected")
    @MainActor
    func successIsReportedAndScoped() async throws {
        let (model, files, _) = try makeModel(answer: target)
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)
        let other = try #require(model.documents.first { $0.session.isLegacy }?.session)
        await model.selectSession(session.id)
        #expect(session.integrity == .verified)

        await model.exportTranscript(of: session)

        guard case let .exported(_, result) = model.exportFeedback(for: session.id) else {
            Issue.record("Expected an exported state, got \(model.exportState)")
            return
        }
        #expect(result.integrity == .verified)
        #expect(files.copy(at: target) != nil)
        #expect(model.exportFeedback(for: other.id) == .idle)
        #expect(HistorySessionDetailView.exportSuccessMessage(for: result).contains("copy.md"))
        #expect(HistorySessionDetailView.exportAnnouncement(for: model.exportState)?.hasPrefix("Transcript exported") == true)

        // A reload keeps the same meeting's feedback; choosing another drops it.
        await model.load()
        #expect(model.exportFeedback(for: session.id) != .idle)
        await model.selectSession(other.id)
        #expect(model.exportState == .idle)
    }

    @Test("A failed export is reported with a message that names no path and quotes no transcript")
    @MainActor
    func failureIsReported() async throws {
        let (model, files, _) = try makeModel(answer: target)
        files.failWrites(POSIXError(.ENOSPC))
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)

        await model.exportTranscript(of: session)

        guard case let .failed(_, message) = model.exportFeedback(for: session.id) else {
            Issue.record("Expected a failed state, got \(model.exportState)")
            return
        }
        #expect(message == TranscriptExportError.notEnoughSpace.errorDescription)
        #expect(!message.contains("/Users"))
        #expect(!message.contains("closure"))

        model.dismissExportFeedback()
        #expect(model.exportState == .idle)
        #expect(!model.canRetryExport(session))
    }

    @Test("Trying again asks again, offering the name that failed, and succeeds once the cause is gone")
    @MainActor
    func retryAsksAgainWithTheSameName() async throws {
        let (model, files, names) = try makeModel(answer: target)
        files.failWrites(POSIXError(.ENOSPC))
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)

        await model.exportTranscript(of: session)
        #expect(model.canRetryExport(session))

        files.clearFaults()
        await model.retryExport(of: session)

        #expect(names().map(\.suggestedName) == ["2026-08-29-closures-walkthrough.md", "copy.md"])
        #expect(names().map(\.initialFormat) == [.markdown, .markdown])
        guard case .exported = model.exportFeedback(for: session.id) else {
            Issue.record("Expected an exported state, got \(model.exportState)")
            return
        }
        #expect(!model.canRetryExport(session))
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A failure that choosing again cannot fix offers no retry")
    @MainActor
    func unfixableFailureOffersNoRetry() async throws {
        let (model, files, _) = try makeModel(answer: target)
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)
        // The transcript disappears between the listing and the export.
        files.removeTranscript(at: session.transcriptURL)

        await model.exportTranscript(of: session)

        guard case let .failed(_, message) = model.exportFeedback(for: session.id) else {
            Issue.record("Expected a failed state, got \(model.exportState)")
            return
        }
        #expect(message == TranscriptExportError.transcriptMissing.errorDescription)
        #expect(!model.canRetryExport(session))
    }

    @Test("A meeting still being written offers no export and opens no panel")
    @MainActor
    func inProgressOffersNoExport() async throws {
        let (model, files, panels) = try makeModel(status: .inProgress, answer: target)
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .inProgress }?.session)

        #expect(!model.canExport(session))
        await model.exportTranscript(of: session)

        #expect(panels().isEmpty)
        #expect(files.copy(at: target) == nil)
        #expect(model.exportState == .idle)
    }

    @Test("The panel offers every format, dims subtitles with the reason, and reads only timing.json first")
    @MainActor
    func panelOffersFormats() async throws {
        let (model, files, requests) = try makeModel(answer: nil)
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)

        await model.exportTranscript(of: session)

        let request = try #require(requests().first)
        #expect(request.initialFormat == .markdown)
        #expect(request.subtitles == .unavailable(.timingNotRecorded))
        #expect(TranscriptExportFormat.allCases.filter(request.offers) == [.markdown, .plainText, .json])
        #expect(request.subtitlesNote?.hasPrefix("Subtitles are not available for this meeting.") == true)
        #expect(files.transcriptReads == 0)
        #expect(files.timingReads == [session.directory.path(percentEncoded: false)])

        // Times that fit the listed passages make the subtitle formats
        // available too.
        let timing = SessionPassageTiming(
            sessionID: try #require(session.sessionID),
            spans: [PassageTiming(spanIndex: 0, startSeconds: 1.25, endSeconds: 3.5)]
        )
        files.setPassageTiming(.recorded(try timing.encoded()), inMeetingAt: session.directory)
        await model.exportTranscript(of: session)

        #expect(requests().last?.subtitles == .available)
        #expect(requests().last.map { TranscriptExportFormat.allCases.allSatisfy($0.offers) } == true)
        #expect(requests().last?.subtitlesNote == nil)
        #expect(model.exportState == .idle)
    }

    @Test("Choosing a format exports in it, naming the meeting's own name as the user's")
    @MainActor
    func chosenFormatIsExported() async throws {
        let (model, files, _) = try makeModel(answer: target, format: .plainText, displayName: "Swift study group")
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)
        #expect(session.labels.displayName == "Swift study group")

        await model.exportTranscript(of: session)

        guard case let .exported(_, result) = model.exportFeedback(for: session.id) else {
            Issue.record("Expected an exported state, got \(model.exportState)")
            return
        }
        #expect(result.format == .plainText)
        #expect(result.destination.lastPathComponent == "copy.txt")
        let text = String(decoding: try #require(files.copy(at: result.destination)), as: UTF8.self)
        #expect(text.contains("Display name (set by the user): Swift study group"))
        #expect(text.contains("A closure captures the variables it refers to."))
        #expect(HistorySessionDetailView.exportSuccessMessage(for: result).hasPrefix("A plain-text version"))
    }

    @Test("Trying again after a failed export offers the same name and format")
    @MainActor
    func retryKeepsTheFormat() async throws {
        let (model, files, requests) = try makeModel(answer: target, format: .json)
        files.failWrites(POSIXError(.ENOSPC))
        await model.load()
        let session = try #require(model.documents.first { $0.session.status == .completed }?.session)

        await model.exportTranscript(of: session)
        #expect(model.canRetryExport(session))
        files.clearFaults()
        await model.retryExport(of: session)

        #expect(requests().map(\.suggestedName) == ["2026-08-29-closures-walkthrough.md", "copy.json"])
        #expect(requests().map(\.initialFormat) == [.markdown, .json])
        guard case let .exported(_, result) = model.exportFeedback(for: session.id) else {
            Issue.record("Expected an exported state, got \(model.exportState)")
            return
        }
        #expect(result.format == .json)
        #expect(result.passageTimesOmitted == .timingNotRecorded)
        #expect(HistorySessionDetailView.exportSuccessMessage(for: result).contains("Passage times were left out."))
    }

    @Test("While a panel is open, Export is not offered again")
    @MainActor
    func noSecondPanel() async throws {
        let store = FakeHistoryStore()
        let directory = saveFolder.appending(path: "2026-08-29-standup", directoryHint: .isDirectory)
        try store.addSession(directory, in: saveFolder, metadata: nil,
                             transcript: TranscriptFixture.transcript(title: "Standup", texts: ["Nothing."]))
        let probe = PanelProbe()
        let history = HistoryModel(
            service: HistoryService(store: store, access: FakeSecurityScopedAccess()),
            saveLocation: ExportSaveLocation(saveFolder),
            exporter: TranscriptExporter(files: FakeExportFiles(), access: FakeSecurityScopedAccess()),
            chooseExportDestination: { _ in
                if let model = probe.model, let session = probe.session {
                    probe.offeredWhileOpen.append(model.canExport(session))
                }
                return nil
            }
        )
        probe.model = history
        await history.load()
        let session = try #require(history.documents.first?.session)
        probe.session = session

        await history.exportTranscript(of: session)

        #expect(probe.offeredWhileOpen == [false])
        #expect(history.canExport(session))
    }

    /// What the save panel saw of the screen while it was open.
    @MainActor
    private final class PanelProbe {
        var model: HistoryModel?
        var session: HistorySession?
        var offeredWhileOpen: [Bool] = []
    }

    @Test("The save panel warns before exporting a changed transcript, and only then")
    @MainActor
    func panelMessageWarnsOnlyWhenChanged() {
        let changed = session(seal: .sealing(Data("other".utf8)))
            .verified(against: TranscriptReading(text: "x", observed: .sealing(Data("x".utf8))))
        #expect(HistoryModel.exportMessage(for: changed).hasPrefix("This transcript has changed"))
        #expect(!HistoryModel.exportMessage(for: session()).contains("has changed"))
        #expect(HistoryModel.exportMessage(for: session()).contains("nothing is uploaded"))
    }
}

@Suite("Transcript export formats")
struct TranscriptExportFormatTests {

    private let saveFolder = URL(filePath: "/Users/example/Meetings", directoryHint: .isDirectory)
    private let earlier = Data("the user's earlier file".utf8)
    private var meetingPath: String { RenditionFixture.directory.path(percentEncoded: false) }

    private func destination(_ format: TranscriptExportFormat) -> URL {
        URL(filePath: "/Users/example/Desktop/copy.\(format.fileExtension)")
    }

    /// The fixture meeting's transcript in place, and what reading its
    /// passage-timing sidecar finds: its recorded times unless told otherwise.
    private func meetingFiles(
        transcript: Data = RenditionFixture.bytes,
        timing: PassageTimingEvidence? = nil
    ) throws -> FakeExportFiles {
        let files = FakeExportFiles()
        files.addTranscript(transcript, at: RenditionFixture.session().transcriptURL)
        files.setPassageTiming(
            try timing ?? .recorded(RenditionFixture.timing.encoded()),
            inMeetingAt: RenditionFixture.directory
        )
        return files
    }

    private func exporter(
        _ files: FakeExportFiles,
        access: FakeSecurityScopedAccess = FakeSecurityScopedAccess()
    ) -> TranscriptExporter {
        TranscriptExporter(files: files, access: access)
    }

    private static func golden(_ format: TranscriptExportFormat) -> String {
        switch format {
        case .markdown: RenditionFixture.markdown
        case .plainText: RenditionFixture.plainText
        case .json: RenditionFixture.json
        case .subRip: RenditionFixture.subRip
        case .webVTT: RenditionFixture.webVTT
        }
    }

    // MARK: - Writing each format

    @Test("Each format is the rendition of one read, written through the staged and confirmed path",
          arguments: [TranscriptExportFormat.plainText, .json, .subRip, .webVTT])
    func eachFormatIsWritten(format: TranscriptExportFormat) async throws {
        let files = try meetingFiles()
        let target = destination(format)

        let result = try await exporter(files).export(
            RenditionFixture.session(),
            as: format,
            displayName: "Tokyo weekly sync",
            from: saveFolder,
            to: target
        )

        let expected = Data(Self.golden(format).utf8)
        #expect(files.copy(at: target) == expected)
        #expect(result == TranscriptExportResult(
            destination: target,
            byteCount: expected.count,
            integrity: .verified,
            format: format
        ))
        #expect(files.publications == [.created])
        #expect(files.stagedLeftovers.isEmpty)
        #expect(files.removals == ["/staging/1/"])
        #expect(files.transcriptReads == 1)
        #expect(files.timingReads == (format == .plainText ? [] : [meetingPath]))
        #expect(files.transcriptBytes == [RenditionFixture.session().transcriptURL.path(percentEncoded: false): RenditionFixture.bytes])
    }

    @Test("Markdown is the exact copy, whichever call asks for it, and reads no passage times")
    func markdownIsTheExactCopy() async throws {
        let files = try meetingFiles()
        let target = destination(.markdown)

        let viaFormat = try await exporter(files).export(
            RenditionFixture.session(),
            as: .markdown,
            displayName: "Never written into a copy",
            from: saveFolder,
            to: target
        )
        #expect(files.copy(at: target) == RenditionFixture.bytes)

        let viaCopy = try await exporter(files).export(RenditionFixture.session(), from: saveFolder, to: target)

        #expect(files.copy(at: target) == RenditionFixture.bytes)
        #expect(viaFormat == viaCopy)
        #expect(viaCopy == TranscriptExportResult(
            destination: target,
            byteCount: RenditionFixture.bytes.count,
            integrity: .verified
        ))
        #expect(viaCopy.format == .markdown)
        #expect(viaCopy.passageTimesOmitted == nil)
        #expect(files.timingReads.isEmpty)
    }

    // MARK: - Times that cannot be used

    @Test("Subtitles without recorded times are refused, and nothing is staged or written",
          arguments: [TranscriptExportFormat.subRip, .webVTT])
    func subtitlesWithoutTimesAreRefused(format: TranscriptExportFormat) async throws {
        let files = try meetingFiles(timing: .absent)
        let target = destination(format)
        files.addFile(earlier, at: target)

        await #expect(throws: TranscriptExportError.subtitlesUnavailable(.timingNotRecorded)) {
            try await exporter(files).export(RenditionFixture.session(), as: format, from: saveFolder, to: target)
        }

        #expect(files.writtenFiles == [target.path(percentEncoded: false): earlier])
        #expect(files.publications.isEmpty)
        #expect(files.removals.isEmpty, "no staging folder was even made")
    }

    @Test("Subtitles for a transcript changed since it was sealed are refused, however good the times",
          arguments: [TranscriptExportFormat.subRip, .webVTT])
    func subtitlesForAChangedTranscriptAreRefused(format: TranscriptExportFormat) async throws {
        let files = try meetingFiles(transcript: RenditionFixture.bytes + Data("An edit.\n".utf8))
        let target = destination(format)

        await #expect(throws: TranscriptExportError.subtitlesUnavailable(.transcriptChanged)) {
            try await exporter(files).export(RenditionFixture.session(), as: format, from: saveFolder, to: target)
        }

        #expect(files.writtenFiles.isEmpty)
        #expect(files.publications.isEmpty)
    }

    @Test("Subtitles are refused for each way recorded times can fail to fit")
    func subtitleRefusalsCarryTheirReason() async throws {
        let otherMeeting = SessionPassageTiming(sessionID: UUID(), spans: RenditionFixture.timing.spans)
        let short = SessionPassageTiming(
            sessionID: RenditionFixture.sessionID,
            spans: Array(RenditionFixture.timing.spans.prefix(2))
        )
        let cases: [(PassageTimingEvidence, SubtitleUnavailableReason)] = [
            (.unreadable, .timingUnreadable),
            (.recorded(Data("{".utf8)), .timingDamaged),
            (.recorded(Data(#"{"schemaVersion": 3}"#.utf8)), .timingFromNewerVersion(3)),
            (.recorded(try otherMeeting.encoded()), .timingForAnotherMeeting),
            (.recorded(try short.encoded()), .passageCountMismatch(recorded: 2, inTranscript: 3))
        ]

        for (evidence, reason) in cases {
            let files = try meetingFiles(timing: evidence)
            await #expect(throws: TranscriptExportError.subtitlesUnavailable(reason)) {
                try await exporter(files).export(
                    RenditionFixture.session(),
                    as: .webVTT,
                    from: saveFolder,
                    to: destination(.webVTT)
                )
            }
            #expect(files.writtenFiles.isEmpty)
        }
    }

    @Test("JSON without usable times is still written, carries none, and says why")
    func jsonWithoutTimesSaysWhy() async throws {
        let files = try meetingFiles(timing: .absent)
        let target = destination(.json)

        let result = try await exporter(files).export(RenditionFixture.session(), as: .json, from: saveFolder, to: target)

        #expect(result.format == .json)
        #expect(result.passageTimesOmitted == .timingNotRecorded)
        let json = String(decoding: try #require(files.copy(at: target)), as: UTF8.self)
        #expect(json.contains(#""included" : false"#))
        #expect(json.contains(#""reason" : "timingNotRecorded""#))
        #expect(!json.contains("startSeconds\" :"))
        #expect(!json.contains("endSeconds\" :"))
    }

    @Test("A changed transcript is still written as JSON, with its verdict and without times")
    func changedTranscriptJSONCarriesItsVerdict() async throws {
        let changed = RenditionFixture.bytes + Data("An edit.\n".utf8)
        let files = try meetingFiles(transcript: changed)
        let target = destination(.json)

        let result = try await exporter(files).export(RenditionFixture.session(), as: .json, from: saveFolder, to: target)

        #expect(result.integrity == .changed(expectedByteCount: RenditionFixture.bytes.count, observedByteCount: changed.count))
        #expect(result.passageTimesOmitted == .transcriptChanged)
        let json = String(decoding: try #require(files.copy(at: target)), as: UTF8.self)
        #expect(json.contains(#""status" : "changed""#))
        #expect(json.contains(#""reason" : "transcriptChanged""#))
        #expect(!json.contains("startSeconds\" :"))
    }

    // MARK: - Refusals before anything is written

    @Test("A transcript not in ScribeKit's layout cannot be converted, and nothing is written", arguments: [
        TranscriptExportFormat.plainText, .json, .subRip, .webVTT
    ])
    func unconvertibleTranscriptIsRefused(format: TranscriptExportFormat) async throws {
        for transcript in [Data("# Notes\n\nJust some notes.\n".utf8), Data([0xFF, 0xFE, 0x00, 0x41])] {
            let files = try meetingFiles(transcript: transcript)

            await #expect(throws: TranscriptExportError.transcriptNotConvertible) {
                try await exporter(files).export(
                    RenditionFixture.session(),
                    as: format,
                    from: saveFolder,
                    to: destination(format)
                )
            }
            #expect(files.writtenFiles.isEmpty)
            #expect(files.removals.isEmpty)
        }
    }

    @Test("A meeting still being written is refused in every format before anything is read",
          arguments: TranscriptExportFormat.allCases)
    func inProgressIsRefused(format: TranscriptExportFormat) async throws {
        let files = try meetingFiles()

        await #expect(throws: TranscriptExportError.meetingNotFinished) {
            try await exporter(files).export(
                RenditionFixture.session(status: .inProgress),
                as: format,
                from: saveFolder,
                to: destination(format)
            )
        }
        #expect(files.transcriptReads == 0)
        #expect(files.timingReads.isEmpty)
        #expect(files.writtenFiles.isEmpty)
    }

    @Test("Every format is refused at the destinations the exact copy is refused at",
          arguments: [TranscriptExportFormat.plainText, .json, .subRip, .webVTT])
    func destinationsAreValidated(format: TranscriptExportFormat) async throws {
        let session = RenditionFixture.session()
        let inside = RenditionFixture.directory.appending(path: "copy.\(format.fileExtension)")

        let files = try meetingFiles()
        await #expect(throws: TranscriptExportError.destinationInsideMeeting) {
            try await exporter(files).export(session, as: format, from: saveFolder, to: inside)
        }
        await #expect(throws: TranscriptExportError.destinationIsTranscript) {
            try await exporter(files).export(session, as: format, from: saveFolder, to: session.transcriptURL)
        }
        #expect(files.transcriptReads == 0)
        #expect(files.writtenFiles.isEmpty)
    }

    // MARK: - The confirmed path

    @Test("A rendition that does not match when read back is never published, and an earlier file survives")
    func mismatchedRenditionIsNotPublished() async throws {
        let files = try meetingFiles()
        let target = destination(.webVTT)
        files.addFile(earlier, at: target)
        files.corruptStagedCopies()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(RenditionFixture.session(), as: .webVTT, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.publications.isEmpty)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A rendition that does not match where it landed is exchanged back, restoring the earlier file")
    func mismatchedRenditionIsUndone() async throws {
        let files = try meetingFiles()
        let target = destination(.subRip)
        files.addFile(earlier, at: target)
        files.corruptPublishedCopies()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(RenditionFixture.session(), as: .subRip, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A rendition's write failure is classified like the exact copy's")
    func renditionWriteFailureIsClassified() async throws {
        let files = try meetingFiles()
        let target = destination(.json)
        files.addFile(earlier, at: target)
        files.failPublishing(POSIXError(.ENOSPC))

        await #expect(throws: TranscriptExportError.notEnoughSpace) {
            try await exporter(files).export(RenditionFixture.session(), as: .json, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.stagedLeftovers.isEmpty)
    }

    @Test("A file that appears during a subtitle export is left alone and reported")
    func appearingFileIsLeftAlone() async throws {
        let files = try meetingFiles()
        let target = destination(.subRip)
        files.makeFileAppear(earlier)

        await #expect(throws: TranscriptExportError.destinationExists) {
            try await exporter(files).export(RenditionFixture.session(), as: .subRip, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == earlier)
        #expect(files.stagedLeftovers.isEmpty)
    }

    // MARK: - Availability

    @Test("Subtitles are offered when the recorded times fit, and only timing.json is read to say so")
    func subtitlesAreOffered() async throws {
        let files = try meetingFiles()
        let access = FakeSecurityScopedAccess()

        let availability = await exporter(files, access: access).subtitleAvailability(
            for: RenditionFixture.session(integrity: .verified),
            spanCount: 3,
            from: saveFolder
        )

        #expect(availability == .available)
        #expect(availability.isAvailable)
        #expect(files.transcriptReads == 0)
        #expect(files.timingReads == [meetingPath])
        #expect(files.writtenFiles.isEmpty)
        #expect(access.started == [saveFolder])
        #expect(access.isBalanced)
    }

    @Test("Subtitles are not offered, and the reason is given, when the times do not fit what History listed")
    func subtitlesAreNotOffered() async throws {
        let recorded = PassageTimingEvidence.recorded(try RenditionFixture.timing.encoded())
        let cases: [(PassageTimingEvidence, TranscriptIntegrity, Int, SubtitleUnavailableReason)] = [
            (.absent, .verified, 3, .timingNotRecorded),
            (.unreadable, .verified, 3, .timingUnreadable),
            (recorded, .changed(expectedByteCount: 10, observedByteCount: 11), 3, .transcriptChanged),
            (recorded, .unverified(.notRecorded), 3, .transcriptUnverified(.notRecorded)),
            (recorded, .verified, 2, .passageCountMismatch(recorded: 3, inTranscript: 2))
        ]

        for (evidence, integrity, spanCount, reason) in cases {
            let files = try meetingFiles(timing: evidence)
            let availability = await exporter(files).subtitleAvailability(
                for: RenditionFixture.session(integrity: integrity),
                spanCount: spanCount,
                from: saveFolder
            )
            #expect(availability == .unavailable(reason))
            #expect(!availability.isAvailable)
            #expect(files.transcriptReads == 0)
        }
    }

    @Test("A meeting still being written is not offered subtitles, and nothing is read")
    func inProgressIsNotOffered() async throws {
        let files = try meetingFiles()

        let availability = await exporter(files).subtitleAvailability(
            for: RenditionFixture.session(status: .inProgress),
            spanCount: 3,
            from: saveFolder
        )

        #expect(availability == .unavailable(.meetingStillOpen))
        #expect(files.timingReads.isEmpty)
    }

    @Test("A save folder that cannot be opened offers no subtitles")
    func refusedFolderOffersNoSubtitles() async throws {
        let files = try meetingFiles()

        let availability = await exporter(files, access: FakeSecurityScopedAccess(isGranted: false))
            .subtitleAvailability(for: RenditionFixture.session(integrity: .verified), spanCount: 3, from: saveFolder)

        #expect(availability == .unavailable(.timingUnreadable))
        #expect(files.timingReads.isEmpty)
    }

    @Test("Without History's passage count, the transcript is read and its own count and verdict are used")
    func unlistedTranscriptIsCounted() async throws {
        let files = try meetingFiles()

        let availability = await exporter(files).subtitleAvailability(
            for: RenditionFixture.session(integrity: .unverified(.notRecorded)),
            spanCount: nil,
            from: saveFolder
        )

        #expect(availability == .available)
        #expect(files.transcriptReads == 1)
        #expect(files.writtenFiles.isEmpty)
    }

    @Test("Without History's passage count, what the transcript read shows decides, never a count of none")
    func unlistedTranscriptReasons() async throws {
        let changed = try meetingFiles(transcript: RenditionFixture.bytes + Data("\nAdded later.\n".utf8))
        #expect(await exporter(changed).subtitleAvailability(
            for: RenditionFixture.session(integrity: .verified), spanCount: nil, from: saveFolder
        ) == .unavailable(.transcriptChanged))

        let missing = try meetingFiles()
        missing.removeTranscript(at: RenditionFixture.session().transcriptURL)
        #expect(await exporter(missing).subtitleAvailability(
            for: RenditionFixture.session(integrity: .verified), spanCount: nil, from: saveFolder
        ) == .unavailable(.transcriptUnreadable))

        let untimed = try meetingFiles(timing: .absent)
        #expect(await exporter(untimed).subtitleAvailability(
            for: RenditionFixture.session(integrity: .verified), spanCount: nil, from: saveFolder
        ) == .unavailable(.timingNotRecorded))
        #expect(untimed.transcriptReads == 0)
    }

    // MARK: - Names and messages

    @Test("The offered names keep the meeting folder's name, with each format's extension")
    func suggestedNames() {
        let session = RenditionFixture.session()

        #expect(TranscriptExporter.suggestedFilename(for: session) == "2026-08-29-reunion-tokyo.md")
        #expect(TranscriptExportFormat.allCases.map { TranscriptExporter.suggestedFilename(for: session, format: $0) } == [
            "2026-08-29-reunion-tokyo.md",
            "2026-08-29-reunion-tokyo.txt",
            "2026-08-29-reunion-tokyo.json",
            "2026-08-29-reunion-tokyo.srt",
            "2026-08-29-reunion-tokyo.vtt"
        ])
    }

    @Test("Each format names itself, its extension and the type a save panel offers")
    func formatsDescribeThemselves() {
        let all = TranscriptExportFormat.allCases

        #expect(all == [.markdown, .plainText, .json, .subRip, .webVTT])
        #expect(all.map(\.fileExtension) == ["md", "txt", "json", "srt", "vtt"])
        #expect(all.filter(\.isSubtitles) == [.subRip, .webVTT])
        #expect(Set(all.map(\.displayName)).count == all.count)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(TranscriptExportFormat.markdown.displayName.contains("Exact Copy"))
        #expect(TranscriptExportFormat.plainText.contentType == .plainText)
        #expect(TranscriptExportFormat.json.contentType == .json)
        #expect(TranscriptExportFormat.markdown.contentType.preferredFilenameExtension == "md")
        #expect(TranscriptExportFormat.subRip.contentType.preferredFilenameExtension == "srt")
        #expect(TranscriptExportFormat.webVTT.contentType.preferredFilenameExtension == "vtt")
    }

    @Test("The new refusals name no path, say nothing was written, and offer no retry")
    func refusalMessages() throws {
        let errors: [TranscriptExportError] = [
            .transcriptNotConvertible,
            .subtitlesUnavailable(.timingNotRecorded),
            .subtitlesUnavailable(.transcriptChanged),
            .subtitlesUnavailable(.passageCountMismatch(recorded: 2, inTranscript: 3)),
            .subtitlesUnavailable(.timingFromNewerVersion(2))
        ]

        for error in errors {
            let message = try #require(error.errorDescription)
            #expect(!message.contains("/"))
            #expect(message.localizedCaseInsensitiveContains("nothing was written"))
            #expect(!error.canTryAgain)
        }
        #expect(TranscriptExportError.subtitlesUnavailable(.timingNotRecorded).errorDescription
            == SubtitleUnavailableReason.timingNotRecorded.explanation
            + " Subtitles need a recorded start and end for every passage, so nothing was written.")
    }
}
