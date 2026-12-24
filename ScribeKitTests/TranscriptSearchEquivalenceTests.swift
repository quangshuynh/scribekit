//
//  TranscriptSearchEquivalenceTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// History's search exactly as Interval 34 shipped it: the answer every later
/// way of matching must give.
///
/// A pure-ASCII query in a pure-ASCII span is matched on folded bytes, and
/// everything else through `String.range(of:options:)`, case-insensitive and
/// with no locale. Ranking, excerpts and order are Interval 34's too. It is a
/// copy on purpose rather than a call into the code it checks, so a change to
/// that code cannot change the answer it is held to.
nonisolated enum ReferenceSearch {

    /// The longest excerpt, in characters.
    private static let excerptLength = 160

    /// A query as it is matched: trimmed, every run of whitespace one space.
    static func normalized(_ query: String) -> String {
        query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Lower-cased ASCII bytes, with tabs and line breaks as spaces, or `nil`
    /// for text with anything outside ASCII.
    static func asciiFolded(_ text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        for byte in text.utf8 {
            guard byte < 0x80 else { return nil }
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): bytes.append(byte + 32)
            case UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"): bytes.append(UInt8(ascii: " "))
            default: bytes.append(byte)
            }
        }
        return bytes
    }

    /// Every match of a normalised query in one span's text, as character
    /// offsets, in order.
    static func matches(of needle: String, in text: String) -> [(offset: Int, length: Int)] {
        var found: [(offset: Int, length: Int)] = []
        if let foldedNeedle = asciiFolded(needle), let folded = asciiFolded(text) {
            var index = 0
            while index + foldedNeedle.count <= folded.count {
                if folded[index..<index + foldedNeedle.count].elementsEqual(foldedNeedle) {
                    found.append((index, foldedNeedle.count))
                    index += max(1, foldedNeedle.count)
                } else {
                    index += 1
                }
            }
            return found
        }
        var searchStart = text.startIndex
        let options: String.CompareOptions = [.caseInsensitive]
        while let range = text.range(of: needle, options: options, range: searchStart..<text.endIndex, locale: nil) {
            found.append((
                text.distance(from: text.startIndex, to: range.lowerBound),
                text.distance(from: range.lowerBound, to: range.upperBound)
            ))
            searchStart = range.upperBound > range.lowerBound
                ? range.upperBound
                : text.index(after: range.lowerBound)
            guard searchStart < text.endIndex else { break }
        }
        return found
    }

    /// Every occurrence of a query in a sequence of spans.
    static func occurrences(of query: String, in spans: [TranscriptSpan]) -> [TranscriptFindMatch] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return [] }
        return spans.flatMap { span in
            matches(of: needle, in: span.text).map {
                TranscriptFindMatch(spanIndex: span.index, offset: $0.offset, length: $0.length)
            }
        }
    }

    /// The results History lists for a query, best match first.
    static func results(for query: String, in documents: [TranscriptSearchDocument]) -> [HistorySearchResult] {
        let needle = normalized(query)
        guard !needle.isEmpty else {
            return documents.map {
                HistorySearchResult(session: $0.session, kind: .unfiltered, transcriptMatchCount: 0, excerpt: nil)
            }
        }
        var scored: [(result: HistorySearchResult, firstSpan: Int)] = []
        for document in documents {
            let titleKind = [document.session.labels.displayName, document.session.title]
                .compactMap { $0.flatMap { Self.titleKind(needle, title: $0) } }
                .min()
            var count = 0
            var excerpt: TranscriptExcerpt?
            var firstSpan = Int.max
            for span in document.spans {
                for match in matches(of: needle, in: span.text) {
                    count += 1
                    if excerpt == nil {
                        firstSpan = span.index
                        excerpt = makeExcerpt(in: span, at: match.offset, length: match.length)
                    }
                }
            }
            let matchesSource = document.session.sourceNames.contains {
                $0.range(of: needle, options: [.caseInsensitive], locale: nil) != nil
            }
            let matchesCaptureMode = document.session.knownCaptureMode.map {
                $0.displayName.range(of: needle, options: [.caseInsensitive], locale: nil) != nil
            } ?? false
            var kinds: [HistoryMatchKind] = []
            if let titleKind { kinds.append(titleKind) }
            if count > 0 { kinds.append(.transcript) }
            if matchesSource { kinds.append(.source) }
            if matchesCaptureMode { kinds.append(.captureMode) }
            guard let kind = kinds.min() else { continue }
            let result = HistorySearchResult(
                session: document.session,
                kind: kind,
                transcriptMatchCount: count,
                excerpt: excerpt
            )
            scored.append((result, firstSpan))
        }
        return scored.sorted { lhs, rhs in
            if lhs.result.kind != rhs.result.kind { return lhs.result.kind < rhs.result.kind }
            if lhs.result.transcriptMatchCount != rhs.result.transcriptMatchCount {
                return lhs.result.transcriptMatchCount > rhs.result.transcriptMatchCount
            }
            if lhs.firstSpan != rhs.firstSpan { return lhs.firstSpan < rhs.firstSpan }
            if lhs.result.session.sortDate != rhs.result.session.sortDate {
                return lhs.result.session.sortDate > rhs.result.session.sortDate
            }
            return lhs.result.session.directory.path < rhs.result.session.directory.path
        }.map(\.result)
    }

    private static func titleKind(_ needle: String, title: String) -> HistoryMatchKind? {
        if title.caseInsensitiveCompare(needle) == .orderedSame { return .titleExact }
        if title.range(of: needle, options: [.caseInsensitive, .anchored], locale: nil) != nil { return .titlePrefix }
        if title.range(of: needle, options: [.caseInsensitive], locale: nil) != nil { return .titleSubstring }
        return nil
    }

    private static func makeExcerpt(
        in span: TranscriptSpan,
        at matchStart: Int,
        length matchLength: Int
    ) -> TranscriptExcerpt {
        let text = span.text
        let total = text.count
        var start = 0
        var end = total
        if total > excerptLength {
            if matchLength >= excerptLength {
                start = matchStart
                end = min(total, matchStart + excerptLength)
            } else {
                let context = (excerptLength - matchLength) / 2
                start = max(0, matchStart - context)
                end = min(total, start + excerptLength)
                start = max(0, end - excerptLength)
            }
        }
        let lower = text.index(text.startIndex, offsetBy: start)
        let upper = text.index(text.startIndex, offsetBy: end)
        return TranscriptExcerpt(
            text: String(text[lower..<upper]),
            matchOffset: matchStart - start,
            matchLength: min(matchLength, end - matchStart),
            clock: span.clock,
            heading: span.heading,
            spanIndex: span.index,
            isTruncatedAtStart: start > 0,
            isTruncatedAtEnd: end < total
        )
    }
}

/// History's search held to ``ReferenceSearch``: the same results, counts,
/// excerpts and order for every query, and the same occurrence at the same
/// offset and length in every span, over the synthetic corpora, over random
/// Unicode text, and over every scalar whose case or composition can change.
@Suite("Transcript search equivalence")
struct TranscriptSearchEquivalenceTests {

    /// Queries over the English corpus: its words, the accented names in it,
    /// and text whose case folding is not one character.
    static let englishQueries = [
        "zephyr migration checklist", "ZEPHYR MIGRATION CHECKLIST", "deployment", "Deployment",
        "  deployment   schedule ", "the", "e", "é", "josé", "JOSÉ", "jose\u{301}", "Zoë", "zoe\u{308}",
        "renée", "søren", "SØREN", "chloé", "björn", "bjo\u{308}rn", "ß", "ss", "ﬁ", "fi", "k", "\u{212A}",
        "ı", "i", "review 1", "weekly sync", "microphone", "app audio", "xylophone", ".", "I it is",
    ]

    /// Queries over the French corpus: its words in every case, composed and
    /// decomposed, its apostrophe and hyphen, and text whose case folding is
    /// not one character.
    static let frenchQueries = [
        "migration zéphyr", "MIGRATION ZÉPHYR", "migration ze\u{301}phyr", "MIGRATION ZE\u{301}PHYR",
        "déploiement", "Déploiement", "DÉPLOIEMENT", "deploiement", "été", "ÉTÉ", "e\u{301}te\u{301}", "é",
        "É", "e", "à côté", "À CÔTÉ", "où", "ça", "ÇA", "aujourd’hui", "AUJOURD’HUI", "aujourd'hui",
        "peut-être", "problème", "réunion", "Réunion", "ÉQUIPE", "la réunion", "  nous   vous  ", "être.",
        "œ", "Œ", "ß", "ss", "ﬁ", "fi", "İ", "ı", "i", "\u{212A}", "review 1", "microphone", "zoom",
        "app audio", "xylophone",
    ]

    /// Writes a small corpus to a temporary save folder and loads it as
    /// History does, so the spans are the ones the parser produces.
    ///
    /// - Parameter language: The corpus language.
    /// - Returns: The loaded documents.
    private static func loadCorpus(_ language: HistoryCorpus.Language) async throws -> [TranscriptSearchDocument] {
        let folder = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
            .appending(path: "scribekit-equivalence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try HistoryCorpus.write(
            HistoryCorpus.Options(meetings: 4, spansPerMeeting: 240, language: language, reviewEvery: nil),
            into: folder
        )
        let service = HistoryService(store: FileManagerHistoryStore(), access: FakeSecurityScopedAccess())
        let report = try await service.load(folder)
        #expect(report.documents.count == 4)
        #expect(report.problems.isEmpty)
        return report.documents
    }

    @Test("Over each corpus, search lists exactly what the reference lists, in the same order",
          arguments: HistoryCorpus.Language.allCases)
    func corpusResultsAreTheReference(language: HistoryCorpus.Language) async throws {
        let documents = try await Self.loadCorpus(language)
        let index = await TranscriptSearchIndex.building(documents)
        var matched = 0
        for query in language == .english ? Self.englishQueries : Self.frenchQueries {
            let reference = ReferenceSearch.results(for: query, in: documents)
            for filter in HistoryCaptureFilter.allCases {
                let expected = reference.filter { filter.includes($0.session) }
                #expect(TranscriptSearch.results(for: query, in: index, filter: filter) == expected,
                        "query \(query.debugDescription), filter \(filter)")
                let concurrent = try await TranscriptSearch.concurrentResults(for: query, in: index, filter: filter)
                #expect(concurrent == expected, "query \(query.debugDescription), filter \(filter), concurrent")
            }
            matched += reference.reduce(0) { $0 + $1.transcriptMatchCount }
        }
        #expect(matched > 500, "the queries matched enough speech to compare")
    }

    @Test("Over each corpus, every occurrence in every transcript is where the reference finds it",
          arguments: HistoryCorpus.Language.allCases)
    func corpusOccurrencesAreTheReference(language: HistoryCorpus.Language) async throws {
        let documents = try await Self.loadCorpus(language)
        let index = TranscriptSearchIndex(documents)
        let queries = language == .english
            ? ["deployment", "e", "josé", "jose\u{301}", "SØREN", "ß", "the a"]
            : ["déploiement", "e", "été", "e\u{301}te\u{301}", "ÉQUIPE", "aujourd’hui", "ß", "à côté"]
        for document in documents {
            for query in queries {
                #expect(index.occurrences(of: query, inDocument: document.id)
                        == ReferenceSearch.occurrences(of: query, in: document.spans),
                        "query \(query.debugDescription) in \(document.session.title)")
            }
        }
    }

    @Test("In random Unicode text, every query matches exactly where the reference matches it")
    func randomTextMatchesTheReference() {
        var generator = RandomText(seed: 0x5EED_0035)
        var compared = 0
        var matched = 0
        for _ in 0..<12_000 {
            let text = generator.text(elements: generator.next(16))
            let query = generator.query(from: text)
            let span = TranscriptSpan(index: 0, clock: "10:00:00 AM", heading: "10:00 AM", text: text)
            let expected = ReferenceSearch.occurrences(of: query, in: [span])
            let actual = TranscriptSearch.occurrences(of: query, in: [span])
            if actual != expected {
                let sample = "text \(RandomText.scalars(text)), query \(RandomText.scalars(query))"
                Issue.record("\(sample): \(actual) != \(expected)")
            }
            compared += 1
            matched += expected.isEmpty ? 0 : 1
        }
        #expect(compared == 12_000)
        #expect(matched > 4_000, "enough of the queries matched to compare where")
    }

    @Test("Every scalar whose case or composition can change matches exactly the scalars the reference matches it with")
    func everyChangeableScalarMatchesTheReference() {
        var checked = 0
        for value in UInt32(0x80)...0x10FFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let properties = scalar.properties
            guard properties.generalCategory != .unassigned, properties.generalCategory != .privateUse else {
                continue
            }
            let text = String(scalar)
            let decomposed = text.decomposedStringWithCanonicalMapping
            guard properties.changesWhenCaseMapped || properties.changesWhenCaseFolded
                || properties.isFullCompositionExclusion
                || !decomposed.unicodeScalars.elementsEqual(text.unicodeScalars)
            else { continue }
            let folded = text.folding(options: [.caseInsensitive], locale: nil)
            for other in [text.uppercased(), text.lowercased(), decomposed, folded] {
                for (query, spanText) in [(other, text), (text, other)] {
                    let span = TranscriptSpan(index: 0, clock: "10:00:00 AM", heading: nil, text: spanText)
                    if TranscriptSearch.occurrences(of: query, in: [span])
                        != ReferenceSearch.occurrences(of: query, in: [span]) {
                        Issue.record("\(RandomText.scalars(query)) in \(RandomText.scalars(spanText))")
                    }
                }
            }
            checked += 1
        }
        #expect(checked > 4_000)
    }
}

/// Random text drawn from the characters that make Unicode-aware matching
/// hard: combining marks alone, stacked and out of order; characters whose
/// case mapping changes length; characters Foundation folds or composes
/// differently from the standard library; emoji sequences; CJK, Hangul,
/// Thai, Devanagari; line breaks and tabs; and ordinary accented Latin.
nonisolated struct RandomText {

    /// Fixed pieces, each one or more characters.
    private static let pieces: [String] = [
        // ASCII, with line breaks and tabs.
        "a", "e", "E", "i", "I", "s", "S", "k", "K", "t", " ", " ", ".", "-", "'", "\t", "\n", "\r", "\r\n",
        // Accented Latin, composed, decomposed, and with marks stacked in either order.
        "é", "É", "è", "à", "À", "ç", "Ç", "ê", "ô", "œ", "Œ", "ÿ", "Ÿ", "’", "e\u{301}", "E\u{301}",
        "o\u{308}", "a\u{323}\u{301}", "a\u{301}\u{323}", "\u{1EA1}\u{301}", "q\u{303}", "i\u{307}",
        // Case mappings that change length, and look-alikes.
        "ß", "ẞ", "ss", "SS", "ſ", "ﬁ", "ﬀ", "ŉ", "ǰ", "ΐ", "İ", "ı", "\u{212A}", "\u{2126}", "Ω", "ω",
        "µ", "μ", "Σ", "σ", "ς", "α", "ι", "ᾳ", "ᾼ", "\u{37E}", ";",
        // Letters Foundation folds or composes differently from the standard library.
        "\u{1C80}", "в", "В", "\u{13A0}", "\u{AB70}", "\u{1C90}", "ა", "\u{10400}", "\u{10428}",
        "\u{10435}\u{300}", "\u{1040D}\u{300}", "\u{1E900}", "\u{1E922}",
        // CJK, compatibility ideographs, Hangul syllables and jamo, Thai, Devanagari.
        "日", "本", "語", "\u{F900}", "\u{2F800}", "한", "\u{1112}\u{1161}\u{11AB}", "\u{1112}", "\u{1161}",
        "\u{11AB}", "\u{E01}\u{E34}", "\u{915}\u{94D}\u{937}", "\u{915}\u{93F}",
        // Emoji, alone and in sequences.
        "😀", "👍", "👍🏽", "🏽", "🇫🇷", "🇫", "👨‍👩‍👧", "❤️", "1️⃣",
        // Marks and joiners on their own.
        "\u{300}", "\u{301}", "\u{308}", "\u{323}", "\u{327}", "\u{345}", "\u{307}", "\u{20DD}", "\u{FE0F}",
        "\u{200D}", "\u{600}",
    ]

    /// Blocks a random scalar is sometimes drawn from.
    private static let blocks: [ClosedRange<UInt32>] = [
        0x80...0x24F, 0x370...0x3FF, 0x400...0x52F, 0x531...0x58F, 0x1E00...0x1FFF, 0x2100...0x218F,
        0x2C00...0x2C7F, 0xA640...0xA69F, 0xA720...0xA7FF, 0xAB30...0xABBF, 0xFB00...0xFB4F, 0xFF00...0xFFEF,
        0x10400...0x1044F, 0x1E900...0x1E95F, 0x1F300...0x1F6FF, 0xAC00...0xACFF, 0x300...0x36F,
    ]

    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// A number below `bound`, from a linear congruential generator.
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }

    /// One piece: usually a fixed one, sometimes a random assigned scalar.
    mutating func piece() -> String {
        if next(3) == 0 {
            let block = Self.blocks[next(Self.blocks.count)]
            let value = block.lowerBound + UInt32(next(Int(block.upperBound - block.lowerBound) + 1))
            if let scalar = Unicode.Scalar(value), scalar.properties.generalCategory != .unassigned {
                return String(scalar)
            }
        }
        return Self.pieces[next(Self.pieces.count)]
    }

    /// Text of a number of pieces.
    mutating func text(elements: Int) -> String {
        (0..<elements).map { _ in piece() }.joined()
    }

    /// A query: half the time a stretch of the text in another case or
    /// normalisation, so that many queries match; otherwise random pieces.
    mutating func query(from text: String) -> String {
        let characters = Array(text)
        guard next(2) == 0, !characters.isEmpty else { return self.text(elements: 1 + next(3)) }
        let start = next(characters.count)
        let stretch = String(characters[start..<min(characters.count, start + 1 + next(4))])
        switch next(6) {
        case 0: return stretch.uppercased()
        case 1: return stretch.lowercased()
        case 2: return stretch.decomposedStringWithCanonicalMapping
        case 3: return stretch.precomposedStringWithCanonicalMapping
        case 4: return stretch.folding(options: [.caseInsensitive], locale: nil)
        default: return stretch
        }
    }

    /// A string's scalars, for a failure message.
    static func scalars(_ text: String) -> String {
        text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
    }
}
