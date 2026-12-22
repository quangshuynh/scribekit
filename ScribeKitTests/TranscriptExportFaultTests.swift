//
//  TranscriptExportFaultTests.swift
//  ScribeKitTests
//

import Darwin
import Foundation
import Synchronization
import Testing
@testable import ScribeKit

/// Real files, real renames, and system calls that fail on demand.
///
/// Every test exports a transcript written to a temporary folder through the
/// exporter and the staged writer the application uses, with one system call
/// replaced by a version that fails the way a disk does: full partway through
/// a write, refusing a rename, losing a flush. Locked files, unwritable
/// folders and folders where a file was expected are real ones, made with
/// `chflags` and `chmod`, not simulated.
///
/// Run on their own with:
///
/// ```bash
/// xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' \
///   test -only-testing:ScribeKitTests/TranscriptExportFaultTests
/// ```
/// A value shared between a test and the system calls it substitutes, which
/// run as escaping closures.
private final class Shared<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) { mutex = Mutex(value) }

    func withLock<Result: Sendable>(_ body: (inout Value) -> Result) -> Result {
        mutex.withLock { body(&$0) }
    }
}

@Suite("Transcript export faults", .serialized)
struct TranscriptExportFaultTests {

    /// A transcript long enough to take several chunks, with Unicode and CRLF.
    private static let transcript: Data = {
        var text = TranscriptIntegrityTests.unicodeMarkdown
        while text.utf8.count < StagedFileWriter.chunkSize * 2 + 4_321 {
            text += "Line \(text.utf8.count): café, naïve, 東京, 🎙️ — and a CRLF.\r\n"
        }
        return Data(text.utf8)
    }()

    private static let earlier = Data("The user's own earlier file, which must survive.\n".utf8)

    /// A temporary save folder holding one finished meeting, and an exports
    /// folder beside it.
    private struct Fixture {
        let root: URL
        let saveFolder: URL
        let exports: URL
        let session: HistorySession

        var destination: URL { exports.appending(path: "copy.md") }

        init() throws {
            root = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
                .appending(path: "ScribeKitExportFaults-\(UUID().uuidString)", directoryHint: .isDirectory)
            saveFolder = root.appending(path: "Meetings", directoryHint: .isDirectory)
            exports = root.appending(path: "Exports", directoryHint: .isDirectory)
            let directory = saveFolder.appending(path: "2026-08-29-closures-walkthrough", directoryHint: .isDirectory)
            let layout = SessionArtifactLayout(directory: directory)
            try FileManager.default.createDirectory(at: layout.metadataDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
            try TranscriptExportFaultTests.transcript.write(to: layout.transcriptURL)
            session = HistorySession(
                directory: directory,
                sessionID: UUID(),
                title: "Closures Walkthrough",
                status: .completed,
                startedAt: TranscriptFixture.startedAt,
                endedAt: TranscriptFixture.startedAt.addingTimeInterval(60),
                sourceNames: ["QuickTime Player"],
                localeIdentifier: "en-US",
                transcriptURL: layout.transcriptURL,
                transcript: SessionFileInfo(byteCount: TranscriptExportFaultTests.transcript.count, modifiedAt: nil),
                audioRetention: nil,
                audio: nil,
                transcriptSeal: .sealing(TranscriptExportFaultTests.transcript)
            )
        }

        /// Unlocks and opens up everything, then removes the folder.
        func remove() {
            if let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
                for case let url as URL in items {
                    var values = URLResourceValues()
                    values.isUserImmutable = false
                    var item = url
                    try? item.setResourceValues(values)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
                }
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exports.path(percentEncoded: false))
            try? FileManager.default.removeItem(at: root)
        }

        /// What the exports folder holds, by name.
        func exportsListing() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: exports.path(percentEncoded: false))) ?? []).sorted()
        }

        /// The transcript is exactly what was written, so nothing touched it.
        func transcriptIsIntact() -> Bool {
            (try? Data(contentsOf: session.transcriptURL)) == TranscriptExportFaultTests.transcript
        }
    }

    /// Records the staging folders an export made, so a test can check every
    /// one of them is gone afterwards.
    private final class StagingRecorder: Sendable {
        private let folders = Mutex<[URL]>([])
        var all: [URL] { folders.withLock { $0 } }
        func record(_ url: URL) { folders.withLock { $0.append(url) } }
        var leftovers: [URL] {
            all.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
        }
    }

    /// The system calls, with staging folders recorded.
    private static func calls(recording recorder: StagingRecorder) -> StagedWriteSystemCalls {
        var calls = StagedWriteSystemCalls.system
        calls.makeStagingDirectory = { destination in
            let folder = try StagedWriteSystemCalls.system.makeStagingDirectory(destination)
            recorder.record(folder)
            return folder
        }
        return calls
    }

    private static func exporter(_ calls: StagedWriteSystemCalls) -> TranscriptExporter {
        TranscriptExporter(
            files: FileManagerTranscriptExportFiles(writer: StagedFileWriter(calls: calls)),
            access: FakeSecurityScopedAccess()
        )
    }

    // MARK: - Writes that fail partway

    @Test("A disk that fills partway through the write leaves the destination as it was", arguments: [false, true])
    func diskFillsPartway(withEarlierFile: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        if withEarlierFile { try Self.earlier.write(to: fixture.destination) }
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let written = Shared(0)
        let capacity = StagedFileWriter.chunkSize + 1_000
        calls.write = { descriptor, buffer in
            let room = capacity - written.withLock { $0 }
            guard room > 0 else { throw POSIXError(.ENOSPC) }
            let count = try StagedWriteSystemCalls.system.write(
                descriptor, UnsafeRawBufferPointer(rebasing: buffer.prefix(room))
            )
            written.withLock { $0 += count }
            return count
        }

        await #expect(throws: TranscriptExportError.notEnoughSpace) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }

        #expect(written.withLock { $0 } == capacity, "the write really did stop partway")
        #expect((try? Data(contentsOf: fixture.destination)) == (withEarlierFile ? Self.earlier : nil))
        #expect(fixture.exportsListing() == (withEarlierFile ? ["copy.md"] : []))
        #expect(recorder.all.count == 1)
        #expect(recorder.leftovers.isEmpty)
        #expect(fixture.transcriptIsIntact())
    }

    @Test("Short writes and interrupted writes are carried on until every byte is written")
    func shortAndInterruptedWritesComplete() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let attempts = Shared(0)
        calls.write = { descriptor, buffer in
            let attempt = attempts.withLock { $0 += 1; return $0 }
            if attempt.isMultiple(of: 3) { throw POSIXError(.EINTR) }
            return try StagedWriteSystemCalls.system.write(
                descriptor, UnsafeRawBufferPointer(rebasing: buffer.prefix(65_537))
            )
        }

        let result = try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
        #expect(result.byteCount == Self.transcript.count)
        #expect(attempts.withLock { $0 } > 40)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("A flush or close that fails is a failed write, and nothing is published", arguments: ["flush", "close"])
    func failedFlushOrClose(step: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        if step == "flush" {
            calls.synchronize = { _ in throw POSIXError(.EIO) }
        } else {
            calls.close = { descriptor in
                _ = Darwin.close(descriptor)
                throw POSIXError(.EIO)
            }
        }

        await #expect(throws: TranscriptExportError.writeFailed) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("Failures before anything is written say why", arguments: [
        ("staging", POSIXError(.EACCES), TranscriptExportError.permissionDenied),
        ("staging", POSIXError(.ENOSPC), .notEnoughSpace),
        ("create", POSIXError(.EROFS), .readOnlyVolume),
        ("create", POSIXError(.EDQUOT), .notEnoughSpace),
        ("rename", POSIXError(.EACCES), .permissionDenied),
        ("rename", POSIXError(.EIO), .writeFailed)
    ])
    func failuresBeforePublication(step: String, error: POSIXError, expected: TranscriptExportError) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        switch step {
        case "staging": calls.makeStagingDirectory = { _ in throw error }
        case "create": calls.createExclusive = { _ in throw error }
        default: calls.rename = { _, _, _ in throw error }
        }

        await #expect(throws: expected) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)
        #expect(fixture.exportsListing() == ["copy.md"])
        #expect(recorder.leftovers.isEmpty)
        #expect(fixture.transcriptIsIntact())
    }

    // MARK: - Real obstacles at the destination

    @Test("A locked file at the destination is left locked and unchanged")
    func lockedDestination() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        var values = URLResourceValues()
        values.isUserImmutable = true
        var locked = fixture.destination
        try locked.setResourceValues(values)
        let recorder = StagingRecorder()

        await #expect(throws: TranscriptExportError.destinationLocked) {
            try await Self.exporter(Self.calls(recording: recorder))
                .export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)
        #expect(try fixture.destination.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable == true)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("A folder at the destination is refused and left as it is")
    func folderAtDestination() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.destination, withIntermediateDirectories: false)
        try Data("inside".utf8).write(to: fixture.destination.appending(path: "keep.txt"))
        let recorder = StagingRecorder()

        await #expect(throws: TranscriptExportError.invalidDestination) {
            try await Self.exporter(Self.calls(recording: recorder))
                .export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination.appending(path: "keep.txt")) == Data("inside".utf8))
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("A folder that cannot be written to is reported as refused, and its file is unchanged")
    func unwritableFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.exports.path(percentEncoded: false))
        let recorder = StagingRecorder()

        await #expect(throws: TranscriptExportError.permissionDenied) {
            try await Self.exporter(Self.calls(recording: recorder))
                .export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("A file that appears at the destination after the export started is not replaced")
    func fileAppearsDuringExport() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let appeared = Data("Written by another app a moment ago.\n".utf8)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let destination = fixture.destination
        calls.rename = { source, target, flags in
            if !FileManager.default.fileExists(atPath: target) { try appeared.write(to: destination) }
            try StagedWriteSystemCalls.system.rename(source, target, flags)
        }

        await #expect(throws: TranscriptExportError.destinationExists) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == appeared)
        #expect(recorder.leftovers.isEmpty)
    }

    // MARK: - Replacing

    @Test("Replacing a file exchanges it for the copy, and the earlier file goes only once the copy is confirmed")
    func replacementExchanges() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let flagsSeen = Shared<[UInt32]>([])
        calls.rename = { source, target, flags in
            flagsSeen.withLock { $0.append(flags) }
            try StagedWriteSystemCalls.system.rename(source, target, flags)
        }

        _ = try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
        #expect(flagsSeen.withLock { $0 } == [UInt32(RENAME_SWAP)])
        #expect(fixture.exportsListing() == ["copy.md"])
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("A replacement that does not survive its final check is exchanged back, restoring the earlier file")
    func failedReplacementIsRolledBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let exchanges = Shared(0)
        calls.rename = { source, target, flags in
            try StagedWriteSystemCalls.system.rename(source, target, flags)
            // The first exchange lands a copy that is then damaged in place,
            // as a failing volume might; the second is the roll-back.
            if exchanges.withLock({ $0 += 1; return $0 }) == 1 {
                let handle = try FileHandle(forWritingTo: URL(filePath: target))
                try handle.write(contentsOf: Data("XX".utf8))
                try handle.close()
            }
        }

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)
        #expect(exchanges.withLock { $0 } == 2)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("Replacing a file keeps who may read it, and a new file is readable as any new file is")
    func replacementKeepsPermissions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.destination.path(percentEncoded: false)
        let exporter = Self.exporter(.system)

        _ = try await exporter.export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        #expect(try Self.permissions(at: path) == 0o644)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        _ = try await exporter.export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        #expect(try Self.permissions(at: path) == 0o600)
        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
    }

    private static func permissions(at path: String) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    @Test("A damaged replacement that cannot be exchanged back is removed, and the earlier file moved back")
    func failedRollBackMovesTheEarlierFileBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let renames = Shared(0)
        calls.rename = { source, target, flags in
            switch renames.withLock({ $0 += 1; return $0 }) {
            case 1:
                try StagedWriteSystemCalls.system.rename(source, target, flags)
                let handle = try FileHandle(forWritingTo: URL(filePath: target))
                try handle.write(contentsOf: Data("XX".utf8))
                try handle.close()
            case 2:
                // The exchange back fails; the exclusive move after it works.
                throw POSIXError(.EIO)
            default:
                try StagedWriteSystemCalls.system.rename(source, target, flags)
            }
        }

        await #expect(throws: TranscriptExportError.verificationFailed) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)
        #expect(renames.withLock { $0 } == 3)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("An earlier file that can be neither exchanged nor moved back is kept where it was staged, and named")
    func earlierFileThatCannotBePutBackIsKept() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let renames = Shared(0)
        calls.rename = { source, target, flags in
            guard renames.withLock({ $0 += 1; return $0 }) == 1 else { throw POSIXError(.EIO) }
            try StagedWriteSystemCalls.system.rename(source, target, flags)
            let handle = try FileHandle(forWritingTo: URL(filePath: target))
            try handle.write(contentsOf: Data("XX".utf8))
            try handle.close()
        }
        defer { for folder in recorder.all { try? FileManager.default.removeItem(at: folder) } }

        let error = await #expect(throws: TranscriptExportError.self) {
            try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        guard case let .earlierFileNotRestored(keptAt) = error else {
            Issue.record("Expected the earlier file to be reported as kept, got \(String(describing: error))")
            return
        }
        #expect(try Data(contentsOf: keptAt) == Self.earlier)
        let folder = keptAt.deletingLastPathComponent().pathComponents
        #expect(recorder.all.contains { $0.pathComponents == folder })
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path(percentEncoded: false)))
    }

    @Test("A volume that cannot exchange files still replaces in one step", arguments: [ENOTSUP, EINVAL])
    func replacementWithoutExchange(code: Int32) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        calls.rename = { source, target, flags in
            if flags != 0 { throw POSIXError(POSIXErrorCode(rawValue: code)!) }
            try StagedWriteSystemCalls.system.rename(source, target, flags)
        }

        _ = try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("A volume that cannot refuse an existing name is checked before the rename instead")
    func createWithoutExclusiveRename() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        calls.rename = { source, target, flags in
            if flags == UInt32(RENAME_EXCL) { throw POSIXError(.ENOTSUP) }
            try StagedWriteSystemCalls.system.rename(source, target, flags)
        }

        _ = try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
        #expect(recorder.leftovers.isEmpty)
    }

    // MARK: - Stopping at any moment

    @Test("Wherever the process stops, the destination holds the earlier file or the whole copy, and nothing beside it",
          arguments: [false, true])
    func everyMomentIsSafe(withEarlierFile: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        if withEarlierFile { try Self.earlier.write(to: fixture.destination) }
        let recorder = StagingRecorder()
        let destination = fixture.destination
        let exports = fixture.exports
        // Before and after every system call, record what someone looking at
        // the destination folder would find if the process stopped there.
        let moments = Shared<[(String, Data?, [String])]>([])
        let look = { @Sendable (step: String) in
            let listing = ((try? FileManager.default.contentsOfDirectory(atPath: exports.path(percentEncoded: false))) ?? []).sorted()
            moments.withLock { $0.append((step, try? Data(contentsOf: destination), listing)) }
        }
        let system = Self.calls(recording: recorder)
        var calls = system
        calls.createExclusive = { look("create"); defer { look("created") }; return try system.createExclusive($0) }
        calls.write = { descriptor, buffer in
            look("write")
            defer { look("wrote") }
            return try system.write(descriptor, UnsafeRawBufferPointer(rebasing: buffer.prefix(100_000)))
        }
        calls.synchronize = { look("flush"); defer { look("flushed") }; try system.synchronize($0) }
        calls.close = { look("close"); defer { look("closed") }; try system.close($0) }
        calls.rename = { look("rename"); defer { look("renamed") }; try system.rename($0, $1, $2) }

        _ = try await Self.exporter(calls).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        let seen = moments.withLock { $0 }
        #expect(seen.count > 50)
        for (step, contents, listing) in seen {
            let whole = contents == Self.transcript
            let before = withEarlierFile ? contents == Self.earlier : contents == nil
            #expect(whole || before, "at \(step) the destination held \(contents?.count ?? -1) bytes")
            #expect(listing == ((contents == nil) ? [] : ["copy.md"]), "at \(step) the folder held \(listing)")
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
        #expect(recorder.leftovers.isEmpty)
    }

    @Test("After a failure, exporting again to the same place succeeds and leaves nothing behind")
    func retryAfterFailure() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Self.earlier.write(to: fixture.destination)
        let recorder = StagingRecorder()
        var failing = Self.calls(recording: recorder)
        failing.write = { _, _ in throw POSIXError(.ENOSPC) }

        await #expect(throws: TranscriptExportError.notEnoughSpace) {
            try await Self.exporter(failing).export(fixture.session, from: fixture.saveFolder, to: fixture.destination)
        }
        #expect(try Data(contentsOf: fixture.destination) == Self.earlier)

        let result = try await Self.exporter(Self.calls(recording: recorder))
            .export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        #expect(result.integrity == .verified)
        #expect(try Data(contentsOf: fixture.destination) == Self.transcript)
        #expect(fixture.exportsListing() == ["copy.md"])
        #expect(recorder.all.count == 2)
        #expect(recorder.leftovers.isEmpty)
        #expect(fixture.transcriptIsIntact())
    }

    @Test("Staging folders are ScribeKit's own, never beside the destination or in the meeting")
    func stagingIsPrivate() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let recorder = StagingRecorder()

        _ = try await Self.exporter(Self.calls(recording: recorder))
            .export(fixture.session, from: fixture.saveFolder, to: fixture.destination)

        let staging = try #require(recorder.all.first).standardizedFileURL.path(percentEncoded: false)
        #expect(!staging.hasPrefix(fixture.exports.standardizedFileURL.path(percentEncoded: false)))
        #expect(!staging.hasPrefix(fixture.saveFolder.standardizedFileURL.path(percentEncoded: false)))
        let meetingFiles = try FileManager.default.contentsOfDirectory(atPath: fixture.session.directory.path(percentEncoded: false))
        #expect(meetingFiles.sorted() == [".scribekit", "transcript.md"])
    }

    // MARK: - Renditions

    /// The rendition fixture's meeting written to a temporary save folder,
    /// with its recorded passage times beside it unless told otherwise.
    private struct MeetingOnDisk {
        let root: URL
        let saveFolder: URL
        let exports: URL
        let layout: SessionArtifactLayout
        let session: HistorySession
        let timing: Data

        init(writesTiming: Bool = true) throws {
            root = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
                .appending(path: "ScribeKitRenditionFaults-\(UUID().uuidString)", directoryHint: .isDirectory)
            saveFolder = root.appending(path: "Meetings", directoryHint: .isDirectory)
            exports = root.appending(path: "Exports", directoryHint: .isDirectory)
            layout = SessionArtifactLayout(
                directory: saveFolder.appending(path: "2026-08-29-reunion-tokyo", directoryHint: .isDirectory)
            )
            try FileManager.default.createDirectory(at: layout.metadataDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
            try RenditionFixture.bytes.write(to: layout.transcriptURL)
            timing = try RenditionFixture.timing.encoded()
            if writesTiming { try timing.write(to: layout.timingURL) }
            session = HistorySession(
                directory: layout.directory,
                sessionID: RenditionFixture.sessionID,
                title: "Réunion — 東京 🚀",
                status: .completed,
                startedAt: TranscriptFixture.startedAt,
                endedAt: TranscriptFixture.startedAt.addingTimeInterval(120),
                sourceNames: ["QuickTime Player", "Microsoft Teams"],
                localeIdentifier: "en-US",
                transcriptURL: layout.transcriptURL,
                transcript: SessionFileInfo(byteCount: RenditionFixture.bytes.count, modifiedAt: nil),
                audioRetention: nil,
                audio: nil,
                transcriptSeal: .sealing(RenditionFixture.bytes)
            )
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func exportsListing() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: exports.path(percentEncoded: false))) ?? []).sorted()
        }

        /// The transcript and the timing sidecar are exactly what was written.
        func isIntact(writesTiming: Bool = true) -> Bool {
            (try? Data(contentsOf: layout.transcriptURL)) == RenditionFixture.bytes
                && (try? Data(contentsOf: layout.timingURL)) == (writesTiming ? timing : nil)
        }
    }

    @Test("Every format is written through the real staged writer and lands whole")
    func everyFormatLandsWhole() async throws {
        let meeting = try MeetingOnDisk()
        defer { meeting.remove() }
        let recorder = StagingRecorder()
        let goldens: [TranscriptExportFormat: String] = [
            .markdown: RenditionFixture.markdown,
            .plainText: RenditionFixture.plainText,
            .json: RenditionFixture.json,
            .subRip: RenditionFixture.subRip,
            .webVTT: RenditionFixture.webVTT
        ]

        for format in TranscriptExportFormat.allCases {
            let destination = meeting.exports.appending(path: "copy.\(format.fileExtension)")
            let result = try await Self.exporter(Self.calls(recording: recorder)).export(
                meeting.session,
                as: format,
                displayName: "Tokyo weekly sync",
                from: meeting.saveFolder,
                to: destination
            )
            let golden = Data(try #require(goldens[format]).utf8)
            #expect(try Data(contentsOf: destination) == golden, "\(format)")
            #expect(result.byteCount == golden.count)
            #expect(result.integrity == .verified)
        }

        #expect(meeting.exportsListing() == ["copy.json", "copy.md", "copy.srt", "copy.txt", "copy.vtt"])
        #expect(recorder.all.count == TranscriptExportFormat.allCases.count)
        #expect(recorder.leftovers.isEmpty)
        #expect(meeting.isIntact())
    }

    @Test("A subtitle export that fills the disk partway leaves the destination as it was and the meeting untouched")
    func subtitleExportFillsDiskPartway() async throws {
        let meeting = try MeetingOnDisk()
        defer { meeting.remove() }
        let destination = meeting.exports.appending(path: "copy.vtt")
        try Self.earlier.write(to: destination)
        let recorder = StagingRecorder()
        var calls = Self.calls(recording: recorder)
        let written = Shared(0)
        let capacity = RenditionFixture.webVTT.utf8.count / 2
        calls.write = { descriptor, buffer in
            let room = capacity - written.withLock { $0 }
            guard room > 0 else { throw POSIXError(.ENOSPC) }
            let count = try StagedWriteSystemCalls.system.write(
                descriptor, UnsafeRawBufferPointer(rebasing: buffer.prefix(room))
            )
            written.withLock { $0 += count }
            return count
        }

        await #expect(throws: TranscriptExportError.notEnoughSpace) {
            try await Self.exporter(calls).export(meeting.session, as: .webVTT, from: meeting.saveFolder, to: destination)
        }

        #expect(written.withLock { $0 } == capacity, "the write really did stop partway")
        #expect(try Data(contentsOf: destination) == Self.earlier)
        #expect(meeting.exportsListing() == ["copy.vtt"])
        #expect(recorder.all.count == 1)
        #expect(recorder.leftovers.isEmpty)
        #expect(meeting.isIntact())
    }

    @Test("A refused subtitle export makes no staging folder and writes nothing")
    func refusedSubtitlesStageNothing() async throws {
        let meeting = try MeetingOnDisk(writesTiming: false)
        defer { meeting.remove() }
        let recorder = StagingRecorder()

        await #expect(throws: TranscriptExportError.subtitlesUnavailable(.timingNotRecorded)) {
            try await Self.exporter(Self.calls(recording: recorder)).export(
                meeting.session,
                as: .subRip,
                from: meeting.saveFolder,
                to: meeting.exports.appending(path: "copy.srt")
            )
        }

        #expect(recorder.all.isEmpty)
        #expect(meeting.exportsListing().isEmpty)
        #expect(meeting.isIntact(writesTiming: false))
    }
}
