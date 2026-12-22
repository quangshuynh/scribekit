//
//  HistoryLoadConcurrencyTests.swift
//  ScribeKitTests
//

import Foundation
import Synchronization
import Testing
@testable import ScribeKit

/// A small save folder for tests of History's concurrent work, held in a
/// store double.
struct HistoryConcurrencyFixture {

    let destination = URL(filePath: "/Users/example/Meetings", directoryHint: .isDirectory)

    func directory(_ name: String) -> URL {
        destination.appending(path: name, directoryHint: .isDirectory)
    }

    /// Adds one finished meeting to a store.
    func addMeeting(_ name: String, title: String, text: String, hour: Double, to store: FakeHistoryStore) throws {
        try store.addSession(
            directory(name),
            in: destination,
            metadata: SessionRecoveryMetadata(
                sessionID: UUID(),
                title: title,
                startedAt: TranscriptFixture.startedAt.addingTimeInterval(hour * 3_600),
                sourceNames: ["Zoom"],
                localeIdentifier: "en-US",
                status: .completed,
                endedAt: TranscriptFixture.startedAt.addingTimeInterval(hour * 3_600 + 120)
            ),
            transcript: TranscriptFixture.transcript(title: title, texts: [text])
        )
    }

    /// Three meetings, the oldest first.
    func makeStore() throws -> FakeHistoryStore {
        let store = FakeHistoryStore()
        try addMeeting("a-closures", title: "Closures Walkthrough", text: "A closure captures what it uses.", hour: 0, to: store)
        try addMeeting("b-standup", title: "Standup", text: "Nothing blocking the closure review.", hour: 1, to: store)
        try addMeeting("c-planning", title: "Planning", text: "Close the quarter.", hour: 2, to: store)
        return store
    }

    /// A model over a store, with the save folder always remembered.
    @MainActor
    func makeModel(_ store: some HistoryStoring) -> HistoryModel {
        HistoryModel(
            service: HistoryService(store: store, access: FakeSecurityScopedAccess()),
            saveLocation: StaticSaveLocation(destination)
        )
    }
}

/// A save folder that is always the same one, with no bookmark.
nonisolated struct StaticSaveLocation: SaveLocationPersisting {
    let folder: URL

    init(_ folder: URL) { self.folder = folder }

    func save(_ url: URL) throws {}
    func restore() throws -> URL? { folder }
    func clear() throws {}
}

/// History's load reads session directories on several tasks at once. These
/// tests hold the work to coming back in order, and the screen to showing the
/// latest load whichever finishes last.
@Suite("History load concurrency")
struct HistoryLoadConcurrencyTests {

    private let fixture = HistoryConcurrencyFixture()

    @Test("Work spread over several tasks comes back in the order it was given, at any width",
          arguments: [1, 2, 3, 8])
    func boundedMapKeepsOrder(width: Int) async {
        let numbers = Array(0..<500)
        let doubled = await BoundedConcurrency.map(numbers, width: width) { number in
            if number.isMultiple(of: 7) { usleep(50) }
            return number * 2
        }
        #expect(doubled == numbers.map { $0 * 2 })

        let runs = BoundedConcurrency.chunks(of: numbers, count: 7)
        #expect(Array(runs.joined()) == numbers)
        #expect(runs.allSatisfy { !$0.isEmpty })
        #expect(BoundedConcurrency.chunks(of: [Int](), count: 4).isEmpty)
        #expect(BoundedConcurrency.chunks(of: [1, 2], count: 8).count == 2)
    }

    @MainActor
    @Test("A load that finishes after a later one started does not replace the later listing")
    func earlierLoadDoesNotReplaceALaterOne() async throws {
        let store = GatedHistoryStore(try fixture.makeStore())
        let model = fixture.makeModel(store)

        store.holdNextTranscriptRead()
        let first = Task { await model.load() }
        try await store.waitUntilHolding()

        // The folder changes while the first load is still reading.
        try fixture.addMeeting("d-retro", title: "Retro", text: "What went well.", hour: 3, to: store.inner)
        await model.load()
        #expect(model.sessionCount == 4)

        store.release()
        await first.value
        #expect(model.sessionCount == 4, "the first load's older listing was dropped")
        #expect(model.results.map(\.session.title) == ["Retro", "Planning", "Standup", "Closures Walkthrough"])
        #expect(!model.isLoading)
    }

    @Test("Two of the cooperative pool's threads are left for the rest of the app",
          arguments: [(1, 1), (2, 1), (3, 1), (4, 2), (8, 6), (10, 8), (16, 8)])
    func widthLeavesThreadsFree(processors: Int, width: Int) {
        #expect(BoundedConcurrency.width(forProcessors: processors) == width)
        #expect(BoundedConcurrency.defaultWidth
            == BoundedConcurrency.width(forProcessors: ProcessInfo.processInfo.activeProcessorCount))
    }

    @MainActor
    @Test("A load cancelled before it reads anything reads no transcript and reports the cancellation")
    func cancelledLoadReadsNothing() async throws {
        let store = try fixture.makeStore()
        let service = HistoryService(store: store, access: FakeSecurityScopedAccess())

        let load = Task { try await service.load(fixture.destination) }
        load.cancel()

        await #expect(throws: CancellationError.self) { try await load.value }
        #expect(store.readCount == 0)
    }

    @MainActor
    @Test("A pin written while the folder is being read is still shown once the read is in")
    func labelWrittenDuringLoadIsKept() async throws {
        let store = GatedHistoryStore(try fixture.makeStore())
        let model = HistoryModel(
            service: HistoryService(store: store, access: FakeSecurityScopedAccess()),
            saveLocation: StaticSaveLocation(fixture.destination),
            derived: DerivedSessionModel(
                service: DerivedSessionService(store: FakeDerivedSessionStore(), access: FakeSecurityScopedAccess())
            )
        )
        await model.load()
        let oldest = try #require(model.results.last?.session)

        store.holdNextTranscriptRead()
        let reload = Task { await model.load() }
        try await store.waitUntilHolding()
        // The store the read uses never sees this write, as a read that got
        // to the sidecar first would not.
        #expect(await model.setPinned(true, for: oldest))
        store.release()
        await reload.value

        #expect(model.document(for: oldest.id)?.session.labels.isPinned == true)
        #expect(model.results.first?.session.id == oldest.id)
        #expect(model.labelFailure == nil)
    }
}

/// A store whose next transcript read can be held until the test lets it go,
/// so a load can be caught halfway through.
private nonisolated final class GatedHistoryStore: HistoryStoring, @unchecked Sendable {

    let inner: FakeHistoryStore
    private let state = Mutex((armed: false, holding: false))
    private let gate = DispatchSemaphore(value: 0)

    init(_ inner: FakeHistoryStore) { self.inner = inner }

    /// Makes the next transcript read wait for ``release()``.
    func holdNextTranscriptRead() { state.withLock { $0.armed = true } }

    /// Lets the held read go on.
    func release() { gate.signal() }

    /// Waits until a read is being held.
    func waitUntilHolding() async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !state.withLock({ $0.holding }) {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func sessionDirectories(in destination: URL) throws -> [URL] { try inner.sessionDirectories(in: destination) }
    func metadataData(at url: URL) throws -> Data? { try inner.metadataData(at: url) }
    func reviewData(at url: URL) -> Data? { inner.reviewData(at: url) }
    func derivedData(at url: URL) -> Data? { inner.derivedData(at: url) }
    func fileInfo(at url: URL) -> SessionFileInfo? { inner.fileInfo(at: url) }

    func readTranscript(at url: URL) throws -> TranscriptReading {
        let holds = state.withLock { state -> Bool in
            guard state.armed else { return false }
            state.armed = false
            state.holding = true
            return true
        }
        if holds { gate.wait() }
        return try inner.readTranscript(at: url)
    }
}
