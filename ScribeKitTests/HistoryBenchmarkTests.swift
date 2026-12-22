//
//  HistoryBenchmarkTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// What one History benchmark run should measure, read from the environment
/// and from the run file `Tools/HistoryBenchmark/run-benchmark.sh` writes.
///
/// Like the soak harness, the benchmark never runs unless a developer asks for
/// it: an ordinary test run and CI skip it, and nothing in the application
/// reads any of this.
nonisolated struct HistoryBenchmarkConfiguration: Equatable, Sendable {

    /// The key that turns a run on.
    static let enableKey = "SCRIBEKIT_HISTORY_BENCHMARK"

    /// Comma-separated meeting counts, such as `200,1000,2000`.
    static let scalesKey = "SCRIBEKIT_HISTORY_BENCHMARK_SCALES"

    /// Comma-separated languages: `english`, `french`.
    static let languagesKey = "SCRIBEKIT_HISTORY_BENCHMARK_LANGUAGES"

    /// A label written into the report, such as `before` or `after`.
    static let labelKey = "SCRIBEKIT_HISTORY_BENCHMARK_LABEL"

    /// Where the JSON report is written, when not in the sandbox's own
    /// temporary directory.
    static let outputKey = "SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT"

    /// The run file's name inside the sandbox container.
    static let runFileName = ".scribekit-history-benchmark-run"

    let scales: [Int]
    let languages: [HistoryCorpus.Language]
    let label: String
    let output: URL?

    /// Reads a configuration, or `nil` when no run was asked for.
    ///
    /// - Parameter environment: The environment to read.
    /// - Returns: The configuration.
    static func resolve(_ environment: [String: String]) -> HistoryBenchmarkConfiguration? {
        guard let flag = environment[enableKey]?.lowercased(), ["1", "true", "yes"].contains(flag) else {
            return nil
        }
        let scales = (environment[scalesKey] ?? "200,1000,2000")
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { $0 > 0 }
        let languages = (environment[languagesKey] ?? "english,french")
            .split(separator: ",")
            .compactMap { HistoryCorpus.Language(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        return HistoryBenchmarkConfiguration(
            scales: scales.isEmpty ? [200] : scales,
            languages: languages.isEmpty ? [.english] : languages,
            label: environment[labelKey] ?? "unlabelled",
            output: environment[outputKey].map { URL(filePath: $0, directoryHint: .isDirectory) }
        )
    }

    /// The configuration for this process: its environment, with the run file
    /// applied over it when there is one.
    static var current: HistoryBenchmarkConfiguration? {
        let file = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory).appending(path: runFileName)
        let contents = try? String(contentsOf: file, encoding: .utf8)
        return resolve(SoakRunFile.environment(
            processEnvironment: ProcessInfo.processInfo.environment,
            contents: contents
        ))
    }
}

/// Measures how long the main actor goes without being able to run.
///
/// A task on the main actor wakes every millisecond and records the longest
/// interval between two wake-ups. Anything that holds the main actor — a
/// search run synchronously, an index built in a property observer — shows up
/// as a gap that long, which is what a user experiences as a beach ball or a
/// keystroke that does not appear.
@MainActor
final class MainActorStallMonitor {

    private var task: Task<Void, Never>?
    private var last = ContinuousClock.now

    /// The longest interval between two wake-ups since ``start()``.
    private(set) var longest: Duration = .zero

    /// Starts watching.
    func start() {
        longest = .zero
        last = .now
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = ContinuousClock.now
                self.longest = max(self.longest, now - self.last)
                self.last = now
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    /// Stops watching and returns the longest stall seen.
    ///
    /// - Returns: The longest interval between two wake-ups.
    func stop() -> Duration {
        let now = ContinuousClock.now
        longest = max(longest, now - last)
        task?.cancel()
        task = nil
        return longest
    }
}

/// A save location fixed to the benchmark's corpus folder.
private nonisolated final class BenchmarkSaveLocation: SaveLocationPersisting, @unchecked Sendable {
    let folder: URL
    init(_ folder: URL) { self.folder = folder }
    func save(_ url: URL) throws {}
    func restore() throws -> URL? { folder }
    func clear() throws {}
}

/// History over large synthetic collections: loading, indexing, search, find,
/// memory, and how long the main actor is held while it happens.
///
/// Run it with `Tools/HistoryBenchmark/run-benchmark.sh`. Every figure is
/// printed as it is taken and collected into a JSON report; nothing here is
/// asserted against a budget, because the point is to record what the machine
/// did rather than to pass.
@Suite("History benchmark", .serialized)
struct HistoryBenchmarkTests {

    static let configuration = HistoryBenchmarkConfiguration.current
    static let isEnabled = configuration != nil

    /// One row of the report.
    private struct Measurement: Codable {
        let language: String
        let meetings: Int
        let name: String
        let milliseconds: Double?
        let value: Double?
        let note: String?
    }

    @Test("Load, index, search, find and type over large collections",
          .enabled(if: HistoryBenchmarkTests.isEnabled), .timeLimit(.minutes(90)))
    @MainActor
    func benchmark() async throws {
        let configuration = try #require(Self.configuration)
        var report: [Measurement] = []
        let build = isOptimised ? "optimised" : "debug"
        print("BENCH label=\(configuration.label) build=\(build) cores=\(ProcessInfo.processInfo.activeProcessorCount) width=\(BoundedConcurrency.defaultWidth)")

        for language in configuration.languages {
            for scale in configuration.scales {
                try await measure(scale: scale, language: language, into: &report)
            }
        }

        let output = configuration.output
            ?? URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let reportURL = output.appending(path: "history-benchmark-\(configuration.label).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: reportURL)
        print("BENCH report written to \(reportURL.path(percentEncoded: false))")
    }

    // MARK: - One scale

    @MainActor
    private func measure(
        scale: Int,
        language: HistoryCorpus.Language,
        into report: inout [Measurement]
    ) async throws {
        let folder = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
            .appending(path: "ScribeKitHistoryBenchmark-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        func record(_ name: String, _ duration: Duration? = nil, value: Double? = nil, note: String? = nil) {
            let ms = duration.map(Self.milliseconds)
            report.append(Measurement(language: language.rawValue, meetings: scale, name: name,
                                      milliseconds: ms, value: value, note: note))
            var line = "BENCH \(language.rawValue) \(scale) \(name)"
            if let ms { line += String(format: " %.2f ms", ms) }
            if let value { line += String(format: " value=%.0f", value) }
            if let note { line += " (\(note))" }
            print(line)
        }

        var summary: HistoryCorpus.Summary?
        let writing = try ContinuousClock().measure {
            summary = try HistoryCorpus.write(HistoryCorpus.Options(meetings: scale, language: language), into: folder)
        }
        let corpus = try #require(summary)
        record("corpus.write", writing, value: Double(corpus.transcriptBytes),
               note: "\(corpus.spans) spans, \(corpus.transcriptBytes) transcript bytes")

        try attributeLoadPhases(folder: folder, record: record)

        // The service's whole load, as History runs it.
        let service = HistoryService(store: FileManagerHistoryStore(), access: FakeSecurityScopedAccess())
        let before = SoakProcessSampler.sample().footprintBytes
        var loaded: HistoryReport?
        for run in 1...3 {
            let duration = try await ContinuousClock().measure { loaded = try await service.load(folder) }
            record("service.load run \(run)", duration)
        }
        let reportValue = try #require(loaded)
        #expect(reportValue.documents.count == scale)
        #expect(reportValue.sessions.allSatisfy { $0.integrity == .verified })

        var index = TranscriptSearchIndex.empty
        for run in 1...3 {
            record("index.build run \(run)", ContinuousClock().measure { index = TranscriptSearchIndex(reportValue.documents) })
        }
        // Sampled here, after the same loads and builds as before the
        // concurrent build existed, so the figure compares across revisions:
        // a footprint counts memory the allocator kept from earlier work, and
        // the concurrent builds below would add theirs.
        let after = SoakProcessSampler.sample().footprintBytes
        record("memory.loadedAndIndexed", value: Double(after) - Double(before),
               note: "footprint delta in bytes, report and index held")
        for run in 1...3 {
            let duration = await ContinuousClock().measure {
                index = await TranscriptSearchIndex.building(reportValue.documents)
            }
            record("index.build.concurrent run \(run)", duration)
        }

        try await measureSearch(index: index, language: language, corpus: corpus, record: record)

        // Find in the document a linear lookup reaches last.
        if let last = reportValue.documents.last {
            let word = HistoryCorpus.commonWord(language)
            var matches = 0
            let duration = slowest { matches = index.occurrences(of: word, inDocument: last.id).count }
            record("find.commonWord.lastDocument", duration, value: Double(matches))
        }

        index = .empty
        loaded = nil

        try await measureModel(folder: folder, language: language, scale: scale, record: record)
    }

    /// Times each kind of work a load does, one after the other over every
    /// meeting, through the same primitives the service uses.
    ///
    /// The service interleaves them per meeting; summing each kind separately
    /// says which one the time actually goes on.
    private func attributeLoadPhases(
        folder: URL,
        record: (String, Duration?, Double?, String?) -> Void
    ) throws {
        let store = FileManagerHistoryStore()
        let clock = ContinuousClock()
        var directories: [URL] = []
        record("phase.list", try clock.measure { directories = try store.sessionDirectories(in: folder) }, nil, nil)

        var metadata = Duration.zero, info = Duration.zero, read = Duration.zero, decode = Duration.zero
        var seal = Duration.zero, parse = Duration.zero, review = Duration.zero
        for directory in directories {
            let layout = SessionArtifactLayout(directory: directory)
            metadata += try clock.measure {
                if let data = try store.metadataData(at: layout.metadataURL) {
                    _ = try SessionRecoveryMetadata.decoded(from: data)
                }
            }
            info += clock.measure { _ = store.fileInfo(at: layout.transcriptURL) }
            var bytes = Data()
            read += try clock.measure { bytes = try Data(contentsOf: layout.transcriptURL) }
            var text = ""
            decode += clock.measure { text = String(data: bytes, encoding: .utf8) ?? "" }
            seal += clock.measure { _ = TranscriptSeal.sealing(bytes) }
            parse += clock.measure { _ = TranscriptDocument.parse(text) }
            review += clock.measure {
                if let data = store.reviewData(at: layout.reviewURL) {
                    _ = try? SessionReviewMetadata.decoded(from: data)
                }
            }
        }
        record("phase.metadata.readAndDecode", metadata, nil, nil)
        record("phase.transcript.fileInfo", info, nil, nil)
        record("phase.transcript.read", read, nil, nil)
        record("phase.transcript.decodeUTF8", decode, nil, nil)
        record("phase.transcript.sha256", seal, nil, nil)
        record("phase.transcript.parse", parse, nil, nil)
        record("phase.review.readAndDecode", review, nil, nil)
    }

    private func measureSearch(
        index: TranscriptSearchIndex,
        language: HistoryCorpus.Language,
        corpus: HistoryCorpus.Summary,
        record: (String, Duration?, Double?, String?) -> Void
    ) async throws {
        let rare = HistoryCorpus.rarePhrase(language)
        let common = HistoryCorpus.commonWord(language)
        let cases: [(String, String, HistoryCaptureFilter)] = [
            ("rarePhrase", rare, .all),
            ("rarePhrase.microphone", rare, .microphone),
            ("commonWord", common, .all),
            ("commonWord.applications", common, .applications),
            ("titleFragment", "review 1", .all),
            ("noMatch", "xylophone", .all),
            ("nonASCII", language == .english ? "josé" : "été", .all),
            ("emptyQuery.microphone", "", .microphone)
        ]
        for (name, query, filter) in cases {
            var count = 0
            let duration = slowest { count = TranscriptSearch.results(for: query, in: index, filter: filter).count }
            record("search.\(name)", duration, Double(count), nil)
            if name == "rarePhrase" { #expect(count == 1) }
        }

        // The same queries as the History screen now runs them: off the main
        // actor, over several documents at once. Slowest of five after one
        // warm-up, as above.
        for (name, query, filter) in cases {
            var count = 0
            var slowestRun = Duration.zero
            for run in 0...5 {
                let duration = try await ContinuousClock().measure {
                    count = try await TranscriptSearch.concurrentResults(for: query, in: index, filter: filter).count
                }
                if run > 0 { slowestRun = max(slowestRun, duration) }
            }
            record("search.concurrent.\(name)", slowestRun, Double(count), nil)
            if name == "rarePhrase" { #expect(count == 1) }
        }
    }

    /// The screen's own model over the corpus: loading it, and typing into
    /// its search field at a fast typist's pace, with the main actor watched
    /// throughout.
    @MainActor
    private func measureModel(
        folder: URL,
        language: HistoryCorpus.Language,
        scale: Int,
        record: (String, Duration?, Double?, String?) -> Void
    ) async throws {
        let model = HistoryModel(
            service: HistoryService(store: FileManagerHistoryStore(), access: FakeSecurityScopedAccess()),
            saveLocation: BenchmarkSaveLocation(folder),
            chooseExportDestination: { _ in nil }
        )
        let monitor = MainActorStallMonitor()

        monitor.start()
        let loading = await ContinuousClock().measure { await model.load() }
        let loadStall = monitor.stop()
        record("model.load", loading, Double(model.sessionCount), nil)
        record("model.load.longestMainActorStall", loadStall, nil, nil)
        #expect(model.sessionCount == scale)

        // Type the common word one character at a time, 30 ms apart.
        let word = HistoryCorpus.commonWord(language)
        let expected = TranscriptSearch.results(
            for: word,
            in: TranscriptSearchIndex(model.documents),
            filter: .all
        )
        monitor.start()
        let typingStart = ContinuousClock.now
        var keystrokeHeld = Duration.zero
        for length in 1...word.count {
            let prefix = String(word.prefix(length))
            keystrokeHeld = max(keystrokeHeld, ContinuousClock().measure { model.query = prefix })
            try await Task.sleep(for: .milliseconds(30))
        }
        let lastKeystroke = ContinuousClock.now
        let deadline = lastKeystroke + .seconds(30)
        // Settled means the whole answer to the whole word: the same meetings
        // with the same counts and excerpts, not an earlier prefix's results
        // that happen to name the same meetings.
        while model.results != expected, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        let settled = ContinuousClock.now
        let typingStall = monitor.stop()
        #expect(model.results == expected)
        record("model.typing.total", settled - typingStart, Double(word.count), "keystrokes 30 ms apart")
        record("model.typing.settleAfterLastKeystroke", settled - lastKeystroke, nil, nil)
        record("model.typing.longestKeystrokeSetter", keystrokeHeld, nil, "time inside query's setter")
        record("model.typing.longestMainActorStall", typingStall, nil, nil)
        model.query = ""
    }

    // MARK: - Helpers

    private var isOptimised: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    /// The slowest of five runs of `body`, after one warm-up run.
    private func slowest(_ body: () -> Void) -> Duration {
        body()
        return (0..<5).map { _ in ContinuousClock().measure(body) }.max() ?? .zero
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }
}

@Suite("History benchmark configuration")
struct HistoryBenchmarkConfigurationTests {

    @Test("No run is asked for unless the benchmark is switched on")
    func offByDefault() {
        #expect(HistoryBenchmarkConfiguration.resolve([:]) == nil)
        #expect(HistoryBenchmarkConfiguration.resolve([HistoryBenchmarkConfiguration.enableKey: "0"]) == nil)
    }

    @Test("Scales, languages, label and output are read, and nonsense is ignored")
    func readsEveryKey() {
        let configuration = HistoryBenchmarkConfiguration.resolve([
            HistoryBenchmarkConfiguration.enableKey: "1",
            HistoryBenchmarkConfiguration.scalesKey: "50, 2000,zero,-3",
            HistoryBenchmarkConfiguration.languagesKey: "french,klingon",
            HistoryBenchmarkConfiguration.labelKey: "after",
            HistoryBenchmarkConfiguration.outputKey: "/tmp/bench"
        ])
        #expect(configuration?.scales == [50, 2000])
        #expect(configuration?.languages == [.french])
        #expect(configuration?.label == "after")
        #expect(configuration?.output?.path(percentEncoded: false) == "/tmp/bench/")
    }

    @Test("Switched on with nothing else, it measures the default scales in both languages")
    func defaults() {
        let configuration = HistoryBenchmarkConfiguration.resolve([HistoryBenchmarkConfiguration.enableKey: "yes"])
        #expect(configuration?.scales == [200, 1000, 2000])
        #expect(configuration?.languages == [.english, .french])
        #expect(configuration?.label == "unlabelled")
    }
}
