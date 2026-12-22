//
//  HistorySearchConcurrencyTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// History's index and search run on several tasks at once and off the main
/// actor. These tests hold them to answering exactly what the same work done
/// one document at a time answers.
@Suite("History search concurrency")
struct HistorySearchConcurrencyTests {

    /// Queries chosen to reach every path matching takes: folded ASCII bytes,
    /// the keys of text outside ASCII, `String.range(of:options:)` for text
    /// with no keys, case, canonical equivalence, ligatures and sharp s, runs
    /// of whitespace, titles, sources and capture modes.
    static let queries = [
        "", "   ", "e", "é", "ss", "ß", "fi", "deployment", "DEPLOYMENT", "Déploiement", "déploiement",
        "  deployment   checklist ", "zephyr migration checklist", "migration zéphyr", "MIGRATION ZÉPHYR",
        "migration ze\u{301}phyr", "josé", "JOSÉ", "jose\u{301}", "zoë", "été", "review 1", "planning",
        "zoom", "microphone", "macbook air", "app audio", "xylophone", "the", "a b",
    ]

    /// Writes a small synthetic save folder and loads it as History does.
    ///
    /// Small on purpose: each document is a run of its own at this size, so
    /// every concurrent path is taken, while the comparison stays light
    /// enough not to crowd the timing checks other suites run in parallel.
    ///
    /// - Parameter language: The corpus language.
    /// - Returns: The loaded documents.
    private static func loadCorpus(_ language: HistoryCorpus.Language) async throws -> [TranscriptSearchDocument] {
        let folder = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
            .appending(path: "scribekit-concurrency-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try HistoryCorpus.write(
            HistoryCorpus.Options(meetings: 24, spansPerMeeting: 24, language: language, reviewEvery: 5),
            into: folder
        )
        let service = HistoryService(store: FileManagerHistoryStore(), access: FakeSecurityScopedAccess())
        let report = try await service.load(folder)
        #expect(report.documents.count == 24)
        #expect(report.problems.isEmpty)
        return report.documents
    }

    @Test("A concurrent search finds exactly what a search one document at a time finds, in the same order",
          arguments: HistoryCorpus.Language.allCases)
    func concurrentSearchIsTheSequentialSearch(language: HistoryCorpus.Language) async throws {
        let index = TranscriptSearchIndex(try await Self.loadCorpus(language))
        var compared = 0
        for query in Self.queries {
            for filter in HistoryCaptureFilter.allCases {
                let sequential = TranscriptSearch.results(for: query, in: index, filter: filter)
                let concurrent = try await TranscriptSearch.concurrentResults(for: query, in: index, filter: filter)
                #expect(concurrent == sequential, "query \(query.debugDescription), filter \(filter)")
                compared += sequential.count
            }
        }
        #expect(compared > 0, "the queries matched something to compare")
    }

    @Test("An index built several documents at once answers every query as one built in order",
          arguments: HistoryCorpus.Language.allCases)
    func concurrentIndexIsTheSequentialIndex(language: HistoryCorpus.Language) async throws {
        let documents = try await Self.loadCorpus(language)
        let sequential = TranscriptSearchIndex(documents)
        let concurrent = await TranscriptSearchIndex.building(documents)

        #expect(concurrent.documents == sequential.documents)
        for query in Self.queries {
            #expect(TranscriptSearch.results(for: query, in: concurrent) == TranscriptSearch.results(for: query, in: sequential))
        }
        for document in documents.prefix(6) {
            for query in ["deployment", "déploiement", "été", "e"] {
                #expect(concurrent.occurrences(of: query, inDocument: document.id)
                    == sequential.occurrences(of: query, inDocument: document.id))
            }
        }
    }

    @Test("A cancelled search ends in cancellation, never in part of an answer")
    func cancelledSearchReturnsNothing() async throws {
        let index = TranscriptSearchIndex(try await Self.loadCorpus(.french))
        let search = Task<[HistorySearchResult], Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TranscriptSearch.concurrentResults(for: "déploiement", in: index)
        }
        await #expect(throws: CancellationError.self) { try await search.value }
    }
}

/// The History model while searches overlap.
@MainActor
@Suite("History model search concurrency")
struct HistoryModelSearchConcurrencyTests {

    private let fixture = HistoryConcurrencyFixture()

    @Test("Until a search finishes, the list keeps answering the query before it, and says which")
    func resultsAnswerTheEarlierQueryUntilTheSearchFinishes() async throws {
        let model = fixture.makeModel(try fixture.makeStore())
        await model.load()
        #expect(model.results.count == 3)

        model.query = "closure"
        #expect(model.isSearching)
        #expect(model.results.count == 3, "nothing is replaced before the search finishes")
        #expect(model.listedQuery.isEmpty)

        await model.waitForSearch()
        #expect(!model.isSearching)
        #expect(!model.showsSearchProgress)
        #expect(model.listedQuery == "closure")
        #expect(model.results.map(\.session.title) == ["Closures Walkthrough", "Standup"])
    }

    @Test("Typing quickly shows only the last query's results")
    func typingPastQueriesShowsOnlyTheLast() async throws {
        let model = fixture.makeModel(try fixture.makeStore())
        await model.load()

        for prefix in ["c", "cl", "clo", "clos", "close", "close t"] { model.query = prefix }
        await model.waitForSearch()

        #expect(model.listedQuery == "close t")
        #expect(model.results == TranscriptSearch.results(
            for: "close t",
            in: TranscriptSearchIndex(model.documents)
        ))
        #expect(model.results.map(\.session.title) == ["Planning"])
    }

    @Test("Clearing the search lists every meeting at once, and the abandoned search never replaces it")
    func clearingTheSearchAbandonsIt() async throws {
        let model = fixture.makeModel(try fixture.makeStore())
        await model.load()

        model.query = "closure"
        model.query = ""
        #expect(!model.isSearching)
        #expect(model.results.count == 3)

        try await Task.sleep(for: .milliseconds(100))
        #expect(model.results.count == 3)
        #expect(model.listedQuery.isEmpty)
    }
}
