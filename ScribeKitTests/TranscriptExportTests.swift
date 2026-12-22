//
//  TranscriptExportTests.swift
//  ScribeKitTests
//

import Foundation
import Synchronization
import Testing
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
        var publications: [StagedPublication] = []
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
    func corruptPublishedCopies() { state.withLock { $0.corruptsPublished = true } }
    func failStagedReadBack() { state.withLock { $0.stagedReadBackFails = true } }
    func failReadBack() { state.withLock { $0.readBackFails = true } }
    func failExchanges() { state.withLock { $0.exchangeFails = true } }

    /// Makes a file appear at the destination after the export has started
    /// and before the copy is published.
    func makeFileAppear(_ data: Data) { state.withLock { $0.appearing = data } }

    func copy(at url: URL) -> Data? { state.withLock { $0.files[url.path(percentEncoded: false)] } }
    var removals: [String] { state.withLock { $0.removals } }
    var publications: [StagedPublication] { state.withLock { $0.publications } }
    var transcriptBytes: [String: Data] { state.withLock { $0.transcripts } }

    /// Every path still under a staging folder.
    var stagedLeftovers: [String] {
        state.withLock { $0.files.keys.filter { $0.hasPrefix("/staging/") }.sorted() }
    }

    func readTranscript(at url: URL) throws -> Data {
        guard let data = state.withLock({ $0.transcripts[url.path(percentEncoded: false)] }) else {
            throw TranscriptExportError.transcriptMissing
        }
        return data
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
            guard let copy = state.files.removeValue(forKey: source) else { throw CocoaError(.fileNoSuchFile) }
            let landed = state.corruptsPublished ? copy.dropLast() : copy
            let publication: StagedPublication
            if let previous = state.files[target] {
                guard replacingExisting else {
                    state.files[source] = copy
                    throw StagedWriteFailure.destinationExists
                }
                state.files[source] = previous
                publication = .exchanged(previous: staged)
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

    @Test("A replacement that cannot be exchanged back is removed rather than left to be mistaken for the transcript")
    func unrestorableReplacementIsRemoved() async throws {
        let files = FakeExportFiles()
        let unsealed = session()
        files.addTranscript(bytes, at: unsealed.transcriptURL)
        files.addFile(Data("earlier".utf8), at: target)
        files.corruptPublishedCopies()
        files.failExchanges()

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await exporter(files).export(unsealed, from: saveFolder, to: target)
        }
        #expect(files.copy(at: target) == nil)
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
        #expect(TranscriptExportError.destinationInsideMeeting.canTryAgain)
        #expect(!TranscriptExportError.meetingNotFinished.canTryAgain)
        #expect(!TranscriptExportError.transcriptMissing.canTryAgain)
        #expect(!TranscriptExportError.transcriptUnreadable.canTryAgain)
        #expect(!TranscriptExportError.folderUnavailable.canTryAgain)
    }

    @Test("Every message says what happened without naming a path")
    func messagesNameNoPath() {
        let all: [TranscriptExportError] = [
            .meetingNotFinished, .folderUnavailable, .transcriptMissing, .transcriptUnreadable, .invalidDestination,
            .destinationIsTranscript, .destinationInsideMeeting, .writeFailed, .notEnoughSpace, .permissionDenied,
            .readOnlyVolume, .destinationLocked, .destinationExists, .verificationFailed, .couldNotConfirm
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
    /// exporter over in-memory files and a save panel that answers `target`.
    @MainActor
    private func makeModel(
        status: SessionRecoveryStatus = .completed,
        answer: URL?
    ) throws -> (HistoryModel, FakeExportFiles, () -> [String]) {
        let store = FakeHistoryStore()
        let directory = saveFolder.appending(path: "2026-08-29-closures-walkthrough", directoryHint: .isDirectory)
        let text = TranscriptFixture.transcript(texts: ["A closure captures the variables it refers to."])
        try store.addSession(
            directory,
            in: saveFolder,
            metadata: SessionRecoveryMetadata(
                sessionID: UUID(),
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
        var names: [String] = []
        let model = HistoryModel(
            service: HistoryService(store: store, access: FakeSecurityScopedAccess()),
            saveLocation: ExportSaveLocation(saveFolder),
            exporter: TranscriptExporter(files: files, access: FakeSecurityScopedAccess()),
            chooseExportDestination: { name, _ in
                names.append(name)
                return answer
            }
        )
        return (model, files, { names })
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

        #expect(names() == ["2026-08-29-closures-walkthrough.md", "copy.md"])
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
