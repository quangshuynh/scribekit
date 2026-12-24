//
//  HistoryRenamePinSortTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// Renaming, pinning and ordering meetings on the History screen: the list
/// follows the labels in the derived sidecar, a search still ranks by match,
/// and nothing a meeting recorded is read again or written.
@Suite("History list order")
struct HistoryListOrderTests {

    private func result(
        _ name: String,
        title: String,
        startHour: Double?,
        minutes: Double? = nil,
        pinned: Bool = false,
        displayName: String? = nil
    ) -> HistorySearchResult {
        let directory = URL(filePath: "/Users/example/Meetings/\(name)", directoryHint: .isDirectory)
        let start = startHour.map { TranscriptFixture.startedAt.addingTimeInterval($0 * 3_600) }
        let session = HistorySession(
            directory: directory,
            sessionID: UUID(),
            title: title,
            status: .completed,
            startedAt: start,
            endedAt: minutes.flatMap { minutes in start.map { $0.addingTimeInterval(minutes * 60) } },
            sourceNames: [],
            localeIdentifier: nil,
            transcriptURL: SessionArtifactLayout(directory: directory).transcriptURL,
            transcript: SessionFileInfo(byteCount: 1, modifiedAt: nil),
            audioRetention: nil,
            audio: nil
        ).labelled(HistoryMeetingLabels(displayName: displayName, isPinned: pinned))
        return HistorySearchResult(session: session, kind: .unfiltered, transcriptMatchCount: 0, excerpt: nil)
    }

    private func names(_ results: [HistorySearchResult]) -> [String] {
        results.map(\.session.directory.lastPathComponent)
    }

    private var meetings: [HistorySearchResult] {
        [
            result("a", title: "Item 10", startHour: 1, minutes: 30),
            result("b", title: "item 2", startHour: 3, minutes: nil),
            result("c", title: "Zebra", startHour: 2, minutes: 90, displayName: "Alpha"),
            result("d", title: "Middle", startHour: 0, minutes: 30),
        ]
    }

    @Test("Newest first is the order History has always listed in")
    func newestFirst() {
        #expect(names(HistoryListOrder.arranged(meetings, by: .newestFirst)) == ["b", "c", "a", "d"])
    }

    @Test("Oldest first reverses it")
    func oldestFirst() {
        #expect(names(HistoryListOrder.arranged(meetings, by: .oldestFirst)) == ["d", "a", "c", "b"])
    }

    @Test("Title order uses the name shown, compared as Finder compares names")
    func titleOrder() {
        // "Alpha" is c's name; "item 2" sorts before "Item 10".
        #expect(names(HistoryListOrder.arranged(meetings, by: .title)) == ["c", "b", "a", "d"])
    }

    @Test("Longest first puts a meeting with no recorded length last, without inventing one")
    func longestFirst() {
        // a and d tie on 30 minutes, and the newer of them comes first.
        #expect(names(HistoryListOrder.arranged(meetings, by: .longestFirst)) == ["c", "a", "d", "b"])
    }

    @Test("Pinned meetings come first in every order", arguments: HistorySortOrder.allCases)
    func pinnedFirst(order: HistorySortOrder) {
        var list = meetings
        list.append(result("p", title: "Pinned", startHour: -5, minutes: 1, pinned: true))
        list.append(result("q", title: "Also pinned", startHour: -6, minutes: 2, pinned: true))
        let arranged = names(HistoryListOrder.arranged(list, by: order))
        #expect(Set(arranged.prefix(2)) == ["p", "q"])
        #expect(Set(arranged.dropFirst(2)) == ["a", "b", "c", "d"])
    }

    @Test("Meetings that tie on everything are ordered by folder")
    func tiesByPath() {
        let tied = [
            result("z", title: "Same", startHour: 1, minutes: 5),
            result("y", title: "Same", startHour: 1, minutes: 5),
        ]
        for order in HistorySortOrder.allCases {
            #expect(names(HistoryListOrder.arranged(tied, by: order)) == ["y", "z"])
        }
    }
}

@MainActor
@Suite("Renaming and pinning on the History screen")
struct HistoryModelLabelsTests {

    private let fixture = HistoryConcurrencyFixture()

    private func makeModel(
        _ store: FakeHistoryStore,
        derivedStore: FakeDerivedSessionStore
    ) -> HistoryModel {
        HistoryModel(
            service: HistoryService(store: store, access: FakeSecurityScopedAccess()),
            saveLocation: StaticSaveLocation(fixture.destination),
            derived: DerivedSessionModel(
                service: DerivedSessionService(store: derivedStore, access: FakeSecurityScopedAccess())
            )
        )
    }

    private func titles(_ model: HistoryModel) -> [String] {
        model.results.map(\.session.displayTitle)
    }

    @Test("Pinning a meeting that is not selected lists it first without reading the folder again")
    func pinUnselected() async throws {
        let store = try fixture.makeStore()
        let derivedStore = FakeDerivedSessionStore()
        let model = makeModel(store, derivedStore: derivedStore)
        await model.load()
        #expect(titles(model) == ["Planning", "Standup", "Closures Walkthrough"])
        let reads = store.readCount
        let oldest = try #require(model.results.last?.session)

        #expect(await model.setPinned(true, for: oldest))

        #expect(titles(model) == ["Closures Walkthrough", "Planning", "Standup"])
        #expect(model.results.first?.session.labels.isPinned == true)
        #expect(store.readCount == reads)
        #expect(derivedStore.storedBytes(for: SessionArtifactLayout(directory: oldest.directory)) != nil)
        #expect(model.derived.sessionID == nil)
    }

    @Test("Choosing Pin twice in quick succession pins and then unpins, with no alert, selected or not",
          arguments: [false, true])
    func togglesTakeTurns(selected: Bool) async throws {
        let store = try fixture.makeStore()
        let model = makeModel(store, derivedStore: FakeDerivedSessionStore())
        await model.load()
        let oldest = try #require(model.results.last?.session)
        if selected { await model.selectSession(oldest.id) }

        async let first = model.togglePinned(for: oldest)
        async let second = model.togglePinned(for: oldest)
        let (firstSaved, secondSaved) = await (first, second)

        #expect(firstSaved)
        #expect(secondSaved)
        #expect(model.labelFailure == nil)
        #expect(model.document(for: oldest.id)?.session.labels.isPinned == false)
    }

    @Test("A rename asked for while a pin is still being written is saved after it, not refused")
    func renameWaitsForPin() async throws {
        let store = try fixture.makeStore()
        let model = makeModel(store, derivedStore: FakeDerivedSessionStore())
        await model.load()
        let oldest = try #require(model.results.last?.session)

        async let pinned = model.setPinned(true, for: oldest)
        async let renamed = model.rename(oldest, to: "Closures, again")
        let (wasPinned, wasRenamed) = await (pinned, renamed)

        #expect(wasPinned)
        #expect(wasRenamed)
        #expect(model.labelFailure == nil)
        let labels = model.document(for: oldest.id)?.session.labels
        #expect(labels?.isPinned == true)
        #expect(labels?.displayName == "Closures, again")
    }

    @Test("Renaming the selected meeting shows the name everywhere and keeps it selected")
    func renameSelected() async throws {
        let store = try fixture.makeStore()
        let model = makeModel(store, derivedStore: FakeDerivedSessionStore())
        await model.load()
        let standup = try #require(model.results.first { $0.session.title == "Standup" }?.session)
        await model.selectSession(standup.id)
        model.derived.notesDraft = "unsaved"

        #expect(await model.rename(standup, to: "Daily check-in"))

        #expect(model.document(for: standup.id)?.session.displayTitle == "Daily check-in")
        #expect(model.document(for: standup.id)?.session.title == "Standup")
        #expect(titles(model).contains("Daily check-in"))
        #expect(model.derived.notesDraft == "unsaved")

        model.query = "check-in"
        await model.waitForSearch()
        #expect(model.results.map(\.session.id) == [standup.id])
        #expect(model.results.first?.kind == .titleSubstring)
    }

    @Test("A search keeps ranking by match; a pin does not move a result")
    func pinDoesNotReorderSearch() async throws {
        let store = try fixture.makeStore()
        let model = makeModel(store, derivedStore: FakeDerivedSessionStore())
        await model.load()
        model.query = "closure"
        await model.waitForSearch()
        let ranked = model.results.map(\.session.id)
        let last = try #require(model.results.last?.session)

        await model.setPinned(true, for: last)
        await model.waitForSearch()

        #expect(model.results.map(\.session.id) == ranked)
    }

    @Test("Changing the order rearranges the list; it waits while a query is on screen")
    func sortOrder() async throws {
        let store = try fixture.makeStore()
        let model = makeModel(store, derivedStore: FakeDerivedSessionStore())
        await model.load()

        model.sortOrder = .oldestFirst
        #expect(titles(model) == ["Closures Walkthrough", "Standup", "Planning"])
        model.sortOrder = .title
        #expect(titles(model) == ["Closures Walkthrough", "Planning", "Standup"])

        model.query = "the"
        await model.waitForSearch()
        let searched = titles(model)
        model.sortOrder = .newestFirst
        #expect(titles(model) == searched)

        model.query = ""
        #expect(titles(model) == ["Planning", "Standup", "Closures Walkthrough"])
    }

    @Test("A rename that cannot be saved says why and changes nothing on screen")
    func failedRename() async throws {
        let store = try fixture.makeStore()
        let derivedStore = FakeDerivedSessionStore()
        derivedStore.failWrites()
        let model = makeModel(store, derivedStore: derivedStore)
        await model.load()
        let before = titles(model)
        let planning = try #require(model.results.first?.session)

        #expect(await !model.rename(planning, to: "Roadmap"))

        #expect(titles(model) == before)
        #expect(model.labelFailure?.title == "Couldn’t Rename “Planning”")
        #expect(model.labelFailure?.message.contains("could not save this change") == true)
        model.dismissLabelFailure()
        #expect(model.labelFailure == nil)
    }

    @Test("The rename sheet opens for a meeting with an identity and saves what it settles on")
    func renameSheetFlow() async throws {
        let store = try fixture.makeStore()
        let model = makeModel(store, derivedStore: FakeDerivedSessionStore())
        await model.load()
        let planning = try #require(model.results.first?.session)

        model.beginRenaming(planning)
        #expect(model.renaming?.id == planning.id)
        await model.finishRenaming("Roadmap")
        #expect(model.renaming == nil)
        #expect(model.results.first?.session.displayTitle == "Roadmap")

        model.beginRenaming(try #require(model.results.first?.session))
        model.cancelRenaming()
        #expect(model.renaming == nil)
        #expect(model.results.first?.session.displayTitle == "Roadmap")
    }

    @Test("A legacy meeting has no identity to keep a name or pin beside")
    func legacyCannotBeLabelled() {
        let model = makeModel(FakeHistoryStore(), derivedStore: FakeDerivedSessionStore())
        let legacy = HistorySession(
            directory: fixture.directory("legacy"),
            sessionID: nil,
            title: "Old",
            status: .unrecorded,
            startedAt: nil,
            endedAt: nil,
            sourceNames: [],
            localeIdentifier: nil,
            transcriptURL: SessionArtifactLayout(directory: fixture.directory("legacy")).transcriptURL,
            transcript: SessionFileInfo(byteCount: 1, modifiedAt: nil),
            audioRetention: nil,
            audio: nil
        )

        #expect(!model.canLabel(legacy))
        model.beginRenaming(legacy)
        #expect(model.renaming == nil)
    }
}

@Suite("Rename sheet")
struct RenameMeetingSheetTests {

    private func session(title: String, displayName: String?) -> HistorySession {
        let directory = URL(filePath: "/Users/example/Meetings/m", directoryHint: .isDirectory)
        return HistorySession(
            directory: directory,
            sessionID: UUID(),
            title: title,
            status: .completed,
            startedAt: nil,
            endedAt: nil,
            sourceNames: [],
            localeIdentifier: nil,
            transcriptURL: SessionArtifactLayout(directory: directory).transcriptURL,
            transcript: SessionFileInfo(byteCount: 1, modifiedAt: nil),
            audioRetention: nil,
            audio: nil
        ).labelled(HistoryMeetingLabels(displayName: displayName, isPinned: false))
    }

    @Test("The recorded title, or nothing, asks for no name")
    func requestedName() {
        let plain = session(title: "Weekly sync", displayName: nil)
        #expect(RenameMeetingSheet.requestedName("Budget", for: plain) == "Budget")
        #expect(RenameMeetingSheet.requestedName("  Weekly   sync ", for: plain) == nil)
        #expect(RenameMeetingSheet.requestedName("   ", for: plain) == nil)
        #expect(!RenameMeetingSheet.isChange("Weekly sync", for: plain))
        #expect(RenameMeetingSheet.isChange("Budget", for: plain))

        let renamed = session(title: "Weekly sync", displayName: "Budget")
        #expect(!RenameMeetingSheet.isChange("Budget ", for: renamed))
        #expect(RenameMeetingSheet.isChange("Weekly sync", for: renamed))
        #expect(RenameMeetingSheet.isChange("", for: renamed))
    }
}
