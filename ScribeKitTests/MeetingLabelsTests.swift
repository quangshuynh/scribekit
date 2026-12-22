//
//  MeetingLabelsTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// The name and pin a user gives a meeting live in its derived sidecar, kept
/// apart from everything the meeting recorded. These tests hold the record to
/// staying readable by the release before it, the editor to carrying the
/// user's other state through, and History to listing and searching by the
/// labels without touching what was recorded.
@Suite("Meeting names and pins in the derived sidecar")
struct DerivedMeetingLabelsTests {

    private let sessionID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private let date = Date(timeIntervalSince1970: 1_788_012_060)

    /// The top-level keys of a JSON object.
    private func keys(of data: Data) throws -> Set<String> {
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return Set(object.keys)
    }

    @Test("A record with no name and no pin is written as version 1, key for key what 0.2.0 wrote")
    func unlabelledRecordStaysVersionOne() throws {
        let state = DerivedSessionState(sessionID: sessionID, notes: "Follow up", reviewedSpanIndexes: [3, 1, 3])
            .preparedForWrite(at: date)
        let data = try state.encoded()

        #expect(state.schemaVersion == 1)
        #expect(try keys(of: data) == ["notes", "reviewedSpanIndexes", "revision", "schemaVersion", "sessionID",
                                       "updatedAt"])
        #expect(try DerivedSessionState.decoded(from: data) == state)
    }

    @Test("A name or a pin makes the record version 2, and it reads back exactly")
    func labelledRecordIsVersionTwo() throws {
        let named = DerivedSessionState(sessionID: sessionID, displayName: "Budget review").preparedForWrite(at: date)
        let pinned = DerivedSessionState(sessionID: sessionID, isPinned: true).preparedForWrite(at: date)

        #expect(named.schemaVersion == 2)
        #expect(try keys(of: named.encoded()).contains("displayName"))
        #expect(try !keys(of: named.encoded()).contains("pinned"))
        #expect(try DerivedSessionState.decoded(from: named.encoded()) == named)

        #expect(pinned.schemaVersion == 2)
        #expect(pinned.isPinned)
        #expect(try keys(of: pinned.encoded()).contains("pinned"))
        #expect(try DerivedSessionState.decoded(from: pinned.encoded()) == pinned)
    }

    @Test("Bytes written by ScribeKit 0.2.0 are read with no name and no pin")
    func versionOneBytesAreRead() throws {
        let bytes = Data("""
        {
          "notes" : "Ship on Friday",
          "reviewedSpanIndexes" : [
            2
          ],
          "revision" : "C2F0B1E4-1E05-4C47-9A7A-0F3C8B7C2D11",
          "schemaVersion" : 1,
          "sessionID" : "\(sessionID.uuidString)",
          "updatedAt" : "2026-08-29T14:01:00Z"
        }
        """.utf8)

        let state = try DerivedSessionState.decoded(from: bytes)
        #expect(state.notes == "Ship on Friday")
        #expect(state.reviewedSpanIndexes == [2])
        #expect(state.displayName == nil)
        #expect(!state.isPinned)
    }

    @Test("A version this build does not know is still refused")
    func laterVersionRefused() throws {
        let later = try DerivedSessionState(schemaVersion: 3, sessionID: sessionID).encoded()
        #expect(throws: DerivedSessionError.unsupportedSchemaVersion(3)) {
            try DerivedSessionState.decoded(from: later)
        }
    }

    @Test("A name keeps its wording; only runs of whitespace and the ends are tidied",
          arguments: [
              ("Quarterly planning", "Quarterly planning"),
              ("  Quarterly \n\t planning  ", "Quarterly planning"),
              ("Café ☕️ — 東京", "Café ☕️ — 東京"),
              ("e\u{301}te\u{301}", "e\u{301}te\u{301}"),
          ])
    func nameNormalisation(typed: String, kept: String) {
        #expect(DerivedSessionState.normalizedDisplayName(typed) == kept)
    }

    @Test("Whitespace alone is no name", arguments: ["", " ", "\n\t "])
    func blankNameIsNone(typed: String) {
        #expect(DerivedSessionState.normalizedDisplayName(typed) == nil)
        #expect(DerivedSessionState(sessionID: sessionID, displayName: typed).displayName == nil)
    }

    @Test("Notes and marks keep the name and pin; removing both returns the record to version 1")
    func labelsSurviveOtherChanges() {
        let labelled = DerivedSessionState(sessionID: sessionID, notes: "a", displayName: "Budget", isPinned: true)
        let edited = labelled.settingNotes("b").settingReviewed(true, spanIndex: 4)

        #expect(edited.displayName == "Budget")
        #expect(edited.isPinned)
        #expect(edited.schemaVersion == 2)

        let cleared = edited.settingDisplayName(nil).settingPinned(false)
        #expect(cleared.schemaVersion == 1)
        #expect(cleared.notes == "b")
        #expect(cleared.reviewedSpanIndexes == [4])
        #expect(!cleared.isEmpty)
        #expect(DerivedSessionState(sessionID: sessionID, isPinned: true).settingPinned(false).isEmpty)
    }
}

@MainActor
@Suite("Renaming and pinning through the derived model")
struct DerivedMeetingLabelsModelTests {

    private let directory = URL(filePath: "/tmp/ScribeKitLabels/meeting", directoryHint: .isDirectory)
    private var layout: SessionArtifactLayout { SessionArtifactLayout(directory: directory) }

    private func session(_ sessionID: UUID?) -> HistorySession {
        HistorySession(
            directory: directory,
            sessionID: sessionID,
            title: "Weekly sync",
            status: sessionID == nil ? .unrecorded : .completed,
            startedAt: nil,
            endedAt: nil,
            sourceNames: [],
            localeIdentifier: nil,
            transcriptURL: layout.transcriptURL,
            transcript: SessionFileInfo(byteCount: 10, modifiedAt: nil),
            audioRetention: nil,
            audio: nil
        )
    }

    private func makeModel(_ store: FakeDerivedSessionStore) -> DerivedSessionModel {
        DerivedSessionModel(service: DerivedSessionService(store: store, access: FakeSecurityScopedAccess()))
    }

    private func stored(_ store: FakeDerivedSessionStore) throws -> DerivedSessionState {
        try DerivedSessionState.decoded(from: try #require(store.storedBytes(for: layout)))
    }

    @Test("A rename writes the notes on disk and the marks, and leaves a draft a draft")
    func renameCarriesSavedStateThrough() async throws {
        let store = FakeDerivedSessionStore()
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)
        model.notesDraft = "Saved notes"
        await model.saveNotes()
        await model.setReviewed(true, spanIndex: 3)
        model.notesDraft = "A draft not yet saved"

        #expect(await model.setDisplayName("  Budget   review "))

        let state = try stored(store)
        #expect(state.displayName == "Budget review")
        #expect(state.notes == "Saved notes")
        #expect(state.reviewedSpanIndexes == [3])
        #expect(model.displayName == "Budget review")
        #expect(model.notesDraft == "A draft not yet saved")
        #expect(model.hasUnsavedNotes)
    }

    @Test("Saving notes keeps the name and the pin")
    func notesKeepLabels() async throws {
        let store = FakeDerivedSessionStore()
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)
        await model.setDisplayName("Budget")
        await model.setPinned(true)

        model.notesDraft = "Later notes"
        await model.saveNotes()

        let state = try stored(store)
        #expect(state.notes == "Later notes")
        #expect(state.displayName == "Budget")
        #expect(state.isPinned)
    }

    @Test("A name, a pin and notes asked for together are all written; none is refused as a change elsewhere")
    func concurrentWritesTakeTurns() async throws {
        let store = FakeDerivedSessionStore()
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)
        model.notesDraft = "Notes"

        async let named = model.setDisplayName("Budget")
        async let pinned = model.setPinned(true)
        async let notes: Void = model.saveNotes()
        let (wasNamed, wasPinned, _) = await (named, pinned, notes)

        #expect(wasNamed)
        #expect(wasPinned)
        #expect(model.failureMessage == nil)
        let state = try stored(store)
        #expect(state.displayName == "Budget")
        #expect(state.isPinned)
        #expect(state.notes == "Notes")
        #expect(store.writeCount == 3)
    }

    @Test("Asking for what is already saved writes nothing")
    func unchangedLabelsWriteNothing() async {
        let store = FakeDerivedSessionStore()
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)

        #expect(await model.setDisplayName(nil))
        #expect(await model.setDisplayName("   "))
        #expect(await model.setPinned(false))
        #expect(store.writeCount == 0)
    }

    @Test("Unpinning an unnamed meeting writes version 1 again")
    func unpinReturnsToVersionOne() async throws {
        let store = FakeDerivedSessionStore()
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)

        await model.setPinned(true)
        #expect(try stored(store).schemaVersion == 2)
        await model.setPinned(false)
        #expect(try stored(store).schemaVersion == 1)
        #expect(!model.isPinned)
    }

    @Test("A failed rename is reported to whoever asked and not under the notes")
    func failedRenameIsNotANotesFailure() async {
        let store = FakeDerivedSessionStore()
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)
        store.failWrites()

        #expect(await !model.setDisplayName("Budget"))
        #expect(model.failureMessage == nil)
        #expect(model.labelFailureMessage.contains("could not save this change"))
        #expect(model.displayName == nil)
        #expect(store.storedBytes(for: layout) == nil)
    }

    @Test("A refused sidecar cannot be renamed, and the refusal is the reason given")
    func refusedSidecarIsNotRenamed() async {
        let store = FakeDerivedSessionStore()
        let damaged = Data("{ not a record".utf8)
        store.plant(damaged, for: layout)
        let model = makeModel(store)
        await model.load(session(UUID()), destination: nil)

        #expect(await !model.setPinned(true))
        #expect(model.labelFailureMessage == DerivedSessionError.malformed.errorDescription)
        #expect(store.storedBytes(for: layout) == damaged)
        #expect(store.writeCount == 0)
    }
}

@Suite("Names and pins in History's listing and search")
struct HistoryMeetingLabelsListingTests {

    private let destination = URL(filePath: "/Users/example/Meetings", directoryHint: .isDirectory)

    private func directory(_ name: String) -> URL {
        destination.appending(path: name, directoryHint: .isDirectory)
    }

    /// Adds one finished meeting with a known identity.
    @discardableResult
    private func addMeeting(
        _ name: String,
        title: String,
        text: String,
        to store: FakeHistoryStore,
        sessionID: UUID = UUID()
    ) throws -> UUID {
        try store.addSession(
            directory(name),
            in: destination,
            metadata: SessionRecoveryMetadata(
                sessionID: sessionID,
                title: title,
                startedAt: TranscriptFixture.startedAt,
                sourceNames: ["Zoom"],
                localeIdentifier: "en-US",
                status: .completed,
                endedAt: TranscriptFixture.startedAt.addingTimeInterval(120)
            ),
            transcript: TranscriptFixture.transcript(title: title, texts: [text])
        )
        return sessionID
    }

    private func load(_ store: FakeHistoryStore) async throws -> HistoryReport {
        try await HistoryService(store: store, access: FakeSecurityScopedAccess()).load(destination)
    }

    @Test("A meeting's name and pin are read from its sidecar when History loads")
    func labelsAreLoaded() async throws {
        let store = FakeHistoryStore()
        let id = try addMeeting("m", title: "Weekly sync", text: "Ship it.", to: store)
        store.addDerived(
            try DerivedSessionState(sessionID: id, displayName: "Budget review", isPinned: true).encoded(),
            to: directory("m")
        )

        let report = try await load(store)
        let session = try #require(report.documents.first?.session)
        #expect(session.displayTitle == "Budget review")
        #expect(session.title == "Weekly sync")
        #expect(session.isRenamed)
        #expect(session.labels.isPinned)
    }

    @Test("A sidecar that is damaged, newer or another meeting's gives no labels and no problem")
    func unreadableSidecarsGiveNoLabels() async throws {
        let store = FakeHistoryStore()
        try addMeeting("a", title: "Damaged", text: "One.", to: store)
        store.addDerived(Data("{ nope".utf8), to: directory("a"))
        let newer = try addMeeting("b", title: "Newer", text: "Two.", to: store)
        store.addDerived(try DerivedSessionState(schemaVersion: 9, sessionID: newer).encoded(), to: directory("b"))
        try addMeeting("c", title: "Foreign", text: "Three.", to: store)
        store.addDerived(
            try DerivedSessionState(sessionID: UUID(), displayName: "Someone else", isPinned: true).encoded(),
            to: directory("c")
        )

        let report = try await load(store)
        #expect(report.problems.isEmpty)
        #expect(report.documents.count == 3)
        #expect(report.documents.allSatisfy { $0.session.labels == .none })
    }

    @Test("A renamed meeting is found by its name and by the title it was recorded under")
    func searchMatchesBothTitles() async throws {
        let store = FakeHistoryStore()
        let id = try addMeeting("m", title: "Weekly sync", text: "Nothing about budgets.", to: store)
        store.addDerived(try DerivedSessionState(sessionID: id, displayName: "Q3 Budget").encoded(), to: directory("m"))
        let index = TranscriptSearchIndex(try await load(store).documents)

        #expect(TranscriptSearch.results(for: "q3 budget", in: index).first?.kind == .titleExact)
        #expect(TranscriptSearch.results(for: "Q3", in: index).first?.kind == .titlePrefix)
        #expect(TranscriptSearch.results(for: "weekly sync", in: index).first?.kind == .titleExact)
        #expect(TranscriptSearch.results(for: "sync", in: index).first?.kind == .titleSubstring)
    }

    @Test("The stronger of the two titles decides the match")
    func strongerTitleWins() async throws {
        let store = FakeHistoryStore()
        let id = try addMeeting("m", title: "Planning for retro", text: "Nothing here.", to: store)
        store.addDerived(try DerivedSessionState(sessionID: id, displayName: "Retro").encoded(), to: directory("m"))
        let index = TranscriptSearchIndex(try await load(store).documents)

        #expect(TranscriptSearch.results(for: "retro", in: index).first?.kind == .titleExact)
    }

    @Test("Relabelling the index changes the name it matches and keeps the words")
    func relabellingKeepsText() async throws {
        let store = FakeHistoryStore()
        try addMeeting("m", title: "Weekly sync", text: "The zephyr migration is done.", to: store)
        let index = TranscriptSearchIndex(try await load(store).documents)
        let relabelled = index.relabelling(directory("m"), as: HistoryMeetingLabels(displayName: "Zephyr",
                                                                                     isPinned: true))

        #expect(TranscriptSearch.results(for: "zephyr", in: index).first?.kind == .transcript)
        let result = try #require(TranscriptSearch.results(for: "zephyr", in: relabelled).first)
        #expect(result.kind == .titleExact)
        #expect(result.transcriptMatchCount == 1)
        #expect(result.session.labels.isPinned)
        #expect(relabelled.documents.first?.spans == index.documents.first?.spans)
    }

    @Test("VoiceOver hears the name, the recorded title and the pin")
    func accessibilityDescriptionNamesBoth() async throws {
        let store = FakeHistoryStore()
        let id = try addMeeting("m", title: "Weekly sync", text: "Ship it.", to: store)
        store.addDerived(try DerivedSessionState(sessionID: id, displayName: "Budget", isPinned: true).encoded(),
                         to: directory("m"))
        let report = try await load(store)
        let result = try #require(TranscriptSearch.results(for: "", in: TranscriptSearchIndex(report.documents)).first)

        let description = result.accessibilityDescription(date: "Today")
        #expect(description.hasPrefix("Budget. Recorded as Weekly sync. Pinned. "))
    }
}
