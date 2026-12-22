//
//  TranscriptSearch.swift
//  ScribeKit
//

import Foundation

/// Why a session matched a query.
///
/// The order of the cases is the order results appear in, so ranking is a
/// property of the model rather than a comparison function's private opinion.
///
/// A meeting the user renamed has two titles, the name they gave it and the
/// title it was recorded under, and matches on whichever of the two matches
/// more strongly. A meeting with no name has one, exactly as before.
nonisolated enum HistoryMatchKind: Int, Comparable, Equatable, Sendable {
    /// No query was entered, so every session is shown.
    case unfiltered

    /// The whole title is the query.
    case titleExact

    /// The title begins with the query.
    case titlePrefix

    /// The title contains the query.
    case titleSubstring

    /// Recognised speech in the transcript contains the query.
    case transcript

    /// One of the captured application names contains the query.
    case source

    /// The name of the meeting's capture mode — App Audio or Microphone —
    /// contains the query.
    case captureMode

    static func < (lhs: HistoryMatchKind, rhs: HistoryMatchKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// A short piece of a transcript around a match.
///
/// The text is a verbatim substring of what the recogniser finalised: nothing
/// is re-wrapped, re-punctuated, corrected or elided inside it. Where it was
/// cut is reported as a flag rather than by putting an ellipsis into the
/// words, and the match is reported as a range rather than by wrapping it in
/// markup, so the interface can highlight it without the excerpt ever ceasing
/// to be the user's own text.
nonisolated struct TranscriptExcerpt: Equatable, Sendable {

    /// The excerpt, verbatim.
    let text: String

    /// Where the match begins, in characters from the start of ``text``.
    let matchOffset: Int

    /// How long the match is, in characters.
    let matchLength: Int

    /// The clock time the span carries, such as `10:01:33`.
    let clock: String

    /// The minute heading the span sat under, such as `10:01 AM`.
    let heading: String?

    /// The span's position in the transcript.
    let spanIndex: Int

    /// Whether text was cut from the beginning of the span.
    let isTruncatedAtStart: Bool

    /// Whether text was cut from the end of the span.
    let isTruncatedAtEnd: Bool

    /// The span's time as the transcript states it.
    var timestampDescription: String {
        TranscriptClock.description(clock: clock, heading: heading)
    }

    /// Creates an excerpt.
    ///
    /// - Parameters:
    ///   - text: The excerpt, verbatim.
    ///   - matchOffset: Where the match begins within it.
    ///   - matchLength: How long the match is.
    ///   - clock: The span's clock time.
    ///   - heading: The minute heading the span sat under.
    ///   - spanIndex: The span's position in the transcript.
    ///   - isTruncatedAtStart: Whether text was cut from the beginning.
    ///   - isTruncatedAtEnd: Whether text was cut from the end.
    init(
        text: String,
        matchOffset: Int,
        matchLength: Int,
        clock: String,
        heading: String?,
        spanIndex: Int,
        isTruncatedAtStart: Bool,
        isTruncatedAtEnd: Bool
    ) {
        self.text = text
        self.matchOffset = matchOffset
        self.matchLength = matchLength
        self.clock = clock
        self.heading = heading
        self.spanIndex = spanIndex
        self.isTruncatedAtStart = isTruncatedAtStart
        self.isTruncatedAtEnd = isTruncatedAtEnd
    }
}

/// Which meetings History lists, by where their audio came from.
///
/// A filter narrows the list before a query is matched, and the two are
/// independent: clearing the query keeps the filter, and changing the filter
/// keeps the query.
nonisolated enum HistoryCaptureFilter: String, CaseIterable, Identifiable, Sendable {
    /// Every meeting, including those whose capture mode is not known.
    case all

    /// Meetings that captured application audio.
    case applications

    /// Meetings that listened to a microphone.
    case microphone

    var id: String { rawValue }

    /// The name the filter control uses.
    var displayName: String {
        switch self {
        case .all: "All"
        case .applications: CaptureMode.applications.displayName
        case .microphone: CaptureMode.microphone.displayName
        }
    }

    /// Whether a meeting belongs in the filtered list.
    ///
    /// A meeting whose capture mode is not known — one with no session record
    /// — is listed under All and under neither mode, rather than being guessed
    /// into one.
    ///
    /// - Parameter session: The meeting.
    func includes(_ session: HistorySession) -> Bool {
        switch self {
        case .all: true
        case .applications: session.knownCaptureMode == .applications
        case .microphone: session.knownCaptureMode == .microphone
        }
    }
}

/// One session a query matched.
nonisolated struct HistorySearchResult: Identifiable, Equatable, Sendable {

    /// The session that matched.
    let session: HistorySession

    /// Why it matched, at its strongest.
    let kind: HistoryMatchKind

    /// How many times the query occurs in recognised speech.
    let transcriptMatchCount: Int

    /// The first match in recognised speech, with the timestamp of the span it
    /// came from. `nil` when the session matched on its title or a source name
    /// alone, and when no query was entered.
    let excerpt: TranscriptExcerpt?

    /// The session's directory.
    var id: URL { session.id }

    /// Creates a result.
    ///
    /// - Parameters:
    ///   - session: The session that matched.
    ///   - kind: Why it matched.
    ///   - transcriptMatchCount: How many times the query occurs in speech.
    ///   - excerpt: The first match in speech, when there is one.
    init(
        session: HistorySession,
        kind: HistoryMatchKind,
        transcriptMatchCount: Int,
        excerpt: TranscriptExcerpt?
    ) {
        self.session = session
        self.kind = kind
        self.transcriptMatchCount = transcriptMatchCount
        self.excerpt = excerpt
    }

    /// What assistive technology reads for this result's row.
    ///
    /// One sentence per fact, in the order the row shows them: the name the
    /// meeting is listed under, the title it was recorded under when the user
    /// renamed it, whether it is pinned, the status as a word, the date, the capture mode when it is known, and for
    /// a match in speech, where it is, the excerpt verbatim and how many
    /// matches there are. The excerpt's highlight and the ellipses the row
    /// draws are presentation and are not read out.
    ///
    /// - Parameter date: The row's date, as the row shows it.
    /// - Returns: The description.
    func accessibilityDescription(date: String) -> String {
        var parts = ["\(session.displayTitle)."]
        if session.isRenamed { parts.append("Recorded as \(session.title).") }
        if session.labels.isPinned { parts.append("Pinned.") }
        parts += ["\(session.status.displayName).", "\(date)."]
        if let mode = session.knownCaptureMode { parts.append("\(mode.displayName).") }
        if let excerpt {
            parts.append("Match at \(excerpt.timestampDescription): \(excerpt.text)")
            if transcriptMatchCount > 1 { parts.append("\(transcriptMatchCount) matches in the transcript.") }
        }
        return parts.joined(separator: " ")
    }
}

/// The transcripts History has loaded, prepared for matching.
///
/// This is a disposable index, not a database. It holds nothing that is not
/// already in the documents it was built from, it is never written to disk,
/// and it is rebuilt from the Markdown on every refresh — so it can be thrown
/// away at any moment without losing anything, and the user's files remain the
/// only authority on what a meeting contains.
///
/// What it precomputes is one thing: each span's text as bytes that can be
/// compared directly. Case-insensitive comparison through
/// `String.range(of:options:)` was measured at roughly 140 ms per megabyte of
/// transcript in a debug build, which a search field cannot afford on every
/// keystroke. Matching folded bytes is about fifteen times faster.
///
/// A pure-ASCII span keeps its lower-cased bytes, where a byte offset is a
/// character offset. A span outside ASCII keeps the key of each character, as
/// ``TranscriptSearchFolding`` defines it: one scalar per character, so a
/// position becomes a character offset by counting the scalars before it.
/// The few spans with a character that has no key keep no folded form and are
/// matched through `String.range(of:options:)` instead, which is the answer
/// the keys reproduce everywhere else.
nonisolated struct TranscriptSearchIndex: Sendable {

    /// A span's text as search compares it on bytes.
    enum FoldedSpan: Sendable {
        /// A pure-ASCII span: its bytes with `A`–`Z` lowered and tabs and line
        /// breaks made spaces, one byte per character.
        case ascii([UInt8])

        /// A span outside ASCII whose every character has a key: the UTF-8
        /// of each key, one scalar per character.
        case keys([UInt8])
    }

    /// One document with its spans prepared for matching.
    fileprivate struct Entry: Sendable {
        let document: TranscriptSearchDocument

        /// Each span's folded form, in span order, or `nil` for a span that
        /// is matched through `String.range(of:options:)`.
        let folded: [FoldedSpan?]
    }

    private let entries: [Entry]

    /// The sessions and their text, as the load produced them.
    let documents: [TranscriptSearchDocument]

    /// Prepares a set of documents for searching.
    ///
    /// - Parameter documents: The sessions and their text, from
    ///   ``HistoryService``.
    init(_ documents: [TranscriptSearchDocument]) {
        var folding = TranscriptSearchFolding()
        self.init(documents: documents, entries: documents.map { Self.entry(for: $0, folding: &folding) })
    }

    private init(documents: [TranscriptSearchDocument], entries: [Entry]) {
        self.documents = documents
        self.entries = entries
    }

    /// Prepares a set of documents for searching off the main actor, several
    /// documents at once.
    ///
    /// The index is the one ``init(_:)`` builds; only where and how quickly
    /// it is built differ.
    ///
    /// - Parameter documents: The sessions and their text, from
    ///   ``HistoryService``.
    /// - Returns: The index.
    @concurrent
    static func building(_ documents: [TranscriptSearchDocument]) async -> TranscriptSearchIndex {
        let runs = BoundedConcurrency.chunks(of: documents, count: BoundedConcurrency.defaultWidth * 4)
        let entries = await BoundedConcurrency.map(runs) { run in
            var folding = TranscriptSearchFolding()
            return run.map { entry(for: $0, folding: &folding) }
        }
        return TranscriptSearchIndex(documents: documents, entries: Array(entries.joined()))
    }

    /// One document with the folded form of each of its spans.
    private static func entry(for document: TranscriptSearchDocument, folding: inout TranscriptSearchFolding) -> Entry {
        Entry(document: document, folded: document.spans.map { foldedSpan($0.text, folding: &folding) })
    }

    /// A span's text in the form search compares on bytes.
    ///
    /// - Parameters:
    ///   - text: The span's text.
    ///   - folding: What is known about the scalars met so far.
    /// - Returns: Its lower-cased bytes when it is pure ASCII, its keys when
    ///   every character has one, and `nil` otherwise.
    static func foldedSpan(_ text: String, folding: inout TranscriptSearchFolding) -> FoldedSpan? {
        if let ascii = folded(text) { return .ascii(ascii) }
        return folding.keys(of: text).map(FoldedSpan.keys)
    }

    /// An empty index, for a screen that has not loaded anything.
    static let empty = TranscriptSearchIndex([])

    /// Whether there is nothing to search.
    var isEmpty: Bool { entries.isEmpty }

    /// Every occurrence of a query in one loaded document, in transcript
    /// order.
    ///
    /// Uses the folded spans the index already holds, so finding within an
    /// open transcript costs a walk over text already in memory.
    ///
    /// - Parameters:
    ///   - query: What the user typed.
    ///   - id: The session's directory.
    /// - Returns: The matches, or none when the query is empty or the session
    ///   is not in the index.
    func occurrences(of query: String, inDocument id: URL) -> [TranscriptFindMatch] {
        guard let entry = entries.first(where: { $0.document.id == id }) else { return [] }
        return TranscriptSearch.occurrences(of: query, in: entry.document.spans, folded: entry.folded)
    }

    /// The same index with one meeting's labels replaced.
    ///
    /// A rename or a pin changes what a meeting is called and where it is
    /// listed, never its words, so the folded spans are kept and nothing is
    /// prepared again.
    ///
    /// - Parameters:
    ///   - id: The meeting's directory.
    ///   - labels: Its new name and pin.
    /// - Returns: The index, unchanged when the meeting is not in it.
    func relabelling(_ id: URL, as labels: HistoryMeetingLabels) -> TranscriptSearchIndex {
        TranscriptSearchIndex(
            documents: documents.map { $0.id == id ? $0.labelled(labels) : $0 },
            entries: entries.map { entry in
                guard entry.document.id == id else { return entry }
                return Entry(document: entry.document.labelled(labels), folded: entry.folded)
            }
        )
    }

    /// Runs `body` over each document and the folded form of its spans.
    ///
    /// - Parameter body: Called once per document.
    fileprivate func forEachEntry(_ body: (TranscriptSearchDocument, [FoldedSpan?]) -> Void) {
        for entry in entries { body(entry.document, entry.folded) }
    }

    /// The documents in contiguous runs, in index order, for searching
    /// several at once.
    ///
    /// - Parameter count: How many runs to aim for.
    fileprivate func runs(count: Int) -> [ArraySlice<Entry>] {
        BoundedConcurrency.chunks(of: entries, count: count)
    }

    /// The lower-cased ASCII bytes of a string.
    ///
    /// A tab, line feed or carriage return folds to a space, byte for byte, so
    /// a phrase that a transcript happened to wrap still matches a query typed
    /// on one line, and every offset still names the same character.
    ///
    /// - Parameter text: The string to fold.
    /// - Returns: Its bytes with `A`–`Z` lowered and line breaks and tabs made
    ///   spaces, or `nil` when the string holds anything outside ASCII.
    static func folded(_ text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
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

    /// Finds the first occurrence of one byte sequence in another.
    ///
    /// Byte for byte the answer a position-by-position comparison gives:
    /// `memchr` finds each place the needle's first byte occurs among the
    /// positions a match could start at, and `memcmp` compares the rest.
    ///
    /// - Parameters:
    ///   - needle: The bytes to look for, already folded.
    ///   - haystack: The bytes to look in, already folded.
    ///   - start: Where to begin looking.
    /// - Returns: The offset of the match, or `nil` when there is none.
    static func firstOccurrence(of needle: [UInt8], in haystack: [UInt8], from start: Int) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let limit = haystack.count - needle.count
        var index = max(0, start)
        guard index <= limit else { return nil }
        return haystack.withUnsafeBytes { hay in
            needle.withUnsafeBytes { pin in
                guard let base = hay.baseAddress, let pattern = pin.baseAddress else { return nil }
                let first = Int32(pin[0])
                let rest = pin.count - 1
                while index <= limit {
                    guard let found = memchr(base + index, first, limit - index + 1) else { return nil }
                    let position = base.distance(to: UnsafeRawPointer(found))
                    if rest == 0 || memcmp(base + position + 1, pattern + 1, rest) == 0 { return position }
                    index = position + 1
                }
                return nil
            }
        }
    }
}

/// Deterministic text search over the transcripts History has loaded.
///
/// Plain substring matching, case-insensitive and locale-independent. There is
/// no fuzzy matching, no stemming, no embedding, no ranking model and no
/// network: a query either occurs in the text or it does not, and the same
/// query over the same folder always produces the same list in the same order.
///
/// Search runs against the in-memory documents a load produced. It reads no
/// files, so typing a character costs a walk over text that is already in
/// memory rather than a trip to disk.
///
/// What is searched is deliberately narrow. Recognised speech, the meeting's
/// own title and source names, and the name of its capture mode are
/// searchable; the header block,
/// minute headings, gap blockquotes, the interruption notice and the footer
/// are things ScribeKit wrote *about* the meeting, and matching them would
/// mean every transcript answering to `ScribeKit`, `Transcription gap` or
/// `Duration`.
nonisolated enum TranscriptSearch {

    /// The longest excerpt returned for a match, in characters.
    static let excerptLength = 160

    /// Matching options: case-insensitive, and independent of the user's
    /// locale so the same query behaves the same on any Mac.
    private static let matchOptions: String.CompareOptions = [.caseInsensitive]

    /// A query prepared once for matching every span.
    private struct PreparedQuery: Sendable {
        /// The trimmed query, as ``normalized(_:)`` gives it.
        let needle: String

        /// Its folded ASCII bytes, when it is pure ASCII.
        let ascii: [UInt8]?

        /// Its keys, when every character has one.
        let keys: [UInt8]?

        /// How many characters it has, which is how many a match spans.
        let length: Int

        /// Whether a key falls outside ASCII, so that no pure-ASCII span can
        /// hold a match.
        let needsMoreThanASCII: Bool

        /// Prepares a query.
        ///
        /// - Parameter needle: The trimmed query.
        init(_ needle: String) {
            self.needle = needle
            ascii = TranscriptSearchIndex.folded(needle)
            var folding = TranscriptSearchFolding()
            keys = folding.keys(of: needle)
            length = needle.count
            needsMoreThanASCII = keys?.contains { $0 >= 0x80 } ?? false
        }
    }

    /// Runs a query over the loaded transcripts.
    ///
    /// An empty query is not a failed search; it is the absence of one, so
    /// every session the filter admits is returned in the order the load
    /// produced — newest first.
    ///
    /// - Parameters:
    ///   - query: What the user typed. Surrounding whitespace is ignored and
    ///     runs of whitespace inside it match as one space.
    ///   - index: The loaded transcripts, prepared for matching.
    ///   - filter: Which meetings to consider at all. Defaults to every one.
    /// - Returns: The matching sessions, best match first.
    static func results(
        for query: String,
        in index: TranscriptSearchIndex,
        filter: HistoryCaptureFilter = .all
    ) -> [HistorySearchResult] {
        let needle = normalized(query)
        guard !needle.isEmpty else {
            return index.documents.filter { filter.includes($0.session) }.map {
                HistorySearchResult(
                    session: $0.session,
                    kind: .unfiltered,
                    transcriptMatchCount: 0,
                    excerpt: nil
                )
            }
        }

        let query = PreparedQuery(needle)
        var matches: [(result: HistorySearchResult, firstSpan: Int)] = []
        index.forEachEntry { document, folded in
            guard filter.includes(document.session) else { return }
            guard let match = evaluate(query, against: document, folded: folded) else { return }
            matches.append(match)
        }
        return matches.sorted(by: isOrderedBefore).map(\.result)
    }

    /// Runs a query exactly as ``results(for:in:filter:)`` does — the same
    /// matches, ranked in the same order — off the main actor and over several
    /// documents at once, and stops as soon as the task running it is
    /// cancelled.
    ///
    /// A search field starts one of these for each keystroke and cancels the
    /// one before, so a query the user has already typed past is abandoned
    /// rather than finished, and typing never waits for matching.
    ///
    /// - Parameters:
    ///   - query: What the user typed.
    ///   - index: The loaded transcripts, prepared for matching.
    ///   - filter: Which meetings to consider at all.
    /// - Returns: The matching sessions, best match first.
    /// - Throws: `CancellationError` when the task was cancelled before the
    ///   search finished. A cancelled search returns nothing partial.
    @concurrent
    static func concurrentResults(
        for query: String,
        in index: TranscriptSearchIndex,
        filter: HistoryCaptureFilter = .all
    ) async throws -> [HistorySearchResult] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return results(for: query, in: index, filter: filter) }

        let query = PreparedQuery(needle)
        let runs = index.runs(count: BoundedConcurrency.defaultWidth * 4)
        let scored = await BoundedConcurrency.map(runs) { run in
            var found: [(result: HistorySearchResult, firstSpan: Int)] = []
            for entry in run {
                if Task.isCancelled { break }
                guard filter.includes(entry.document.session),
                      let match = evaluate(query, against: entry.document, folded: entry.folded)
                else { continue }
                found.append(match)
            }
            return found
        }
        try Task.checkCancellation()
        return scored.joined().sorted(by: isOrderedBefore).map(\.result)
    }

    /// Runs a query over documents that have not been prepared yet.
    ///
    /// Building the index is part of the call, so this is for a one-off search
    /// rather than for a search field: a screen that searches as the user types
    /// builds the index once, when it loads.
    ///
    /// - Parameters:
    ///   - query: What the user typed.
    ///   - documents: The sessions and their text.
    /// - Returns: The matching sessions, best match first.
    static func results(
        for query: String,
        in documents: [TranscriptSearchDocument],
        filter: HistoryCaptureFilter = .all
    ) -> [HistorySearchResult] {
        results(for: query, in: TranscriptSearchIndex(documents), filter: filter)
    }

    /// A query as it is matched: trimmed, with every run of whitespace inside
    /// it made one space.
    ///
    /// Punctuation is left exactly as typed. A query of `deploy` still finds
    /// `deployment,` because matching is by substring, and a query that
    /// includes punctuation is asking for it.
    ///
    /// - Parameter query: What the user typed.
    /// - Returns: The query to match, empty when nothing but whitespace was
    ///   typed.
    static func normalized(_ query: String) -> String {
        query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Every occurrence of a query in a sequence of spans, in transcript
    /// order, by the same rules History's search matches by.
    ///
    /// - Parameters:
    ///   - query: What the user typed; normalised as ``normalized(_:)`` says.
    ///   - spans: The spans to look in.
    ///   - folded: Their folded form from an index, or `nil` to fold them now.
    /// - Returns: The matches.
    static func occurrences(
        of query: String,
        in spans: [TranscriptSpan],
        folded: [TranscriptSearchIndex.FoldedSpan?]? = nil
    ) -> [TranscriptFindMatch] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return [] }
        let prepared = PreparedQuery(needle)
        var folding = TranscriptSearchFolding()
        var found: [TranscriptFindMatch] = []
        for (position, span) in spans.enumerated() {
            let foldedSpan = folded.map { $0[position] }
                ?? TranscriptSearchIndex.foldedSpan(span.text, folding: &folding)
            for match in matches(of: prepared, in: span, folded: foldedSpan) {
                found.append(TranscriptFindMatch(spanIndex: span.index, offset: match.offset, length: match.length))
            }
        }
        return found
    }

    /// Scores one document against a query.
    ///
    /// - Parameters:
    ///   - query: The prepared query.
    ///   - document: The session and its text.
    ///   - folded: The folded form of each span, from the index.
    /// - Returns: The result and the index of the first matching span, or
    ///   `nil` when nothing matched.
    private static func evaluate(
        _ query: PreparedQuery,
        against document: TranscriptSearchDocument,
        folded: [TranscriptSearchIndex.FoldedSpan?]
    ) -> (result: HistorySearchResult, firstSpan: Int)? {
        let needle = query.needle
        let titleKind = [document.session.labels.displayName, document.session.title]
            .compactMap { $0.flatMap { Self.titleKind(needle, title: $0) } }
            .min()

        var count = 0
        var excerpt: TranscriptExcerpt?
        var firstSpan = Int.max
        for (position, span) in document.spans.enumerated() {
            for match in matches(of: query, in: span, folded: folded[position]) {
                count += 1
                if excerpt == nil {
                    firstSpan = span.index
                    excerpt = makeExcerpt(in: span, at: match.offset, length: match.length)
                }
            }
        }

        let matchesSource = document.session.sourceNames.contains {
            $0.range(of: needle, options: matchOptions, locale: nil) != nil
        }
        let matchesCaptureMode = document.session.knownCaptureMode.map {
            $0.displayName.range(of: needle, options: matchOptions, locale: nil) != nil
        } ?? false

        var kinds: [HistoryMatchKind] = []
        if let titleKind { kinds.append(titleKind) }
        if count > 0 { kinds.append(.transcript) }
        if matchesSource { kinds.append(.source) }
        if matchesCaptureMode { kinds.append(.captureMode) }
        guard let kind = kinds.min() else { return nil }

        let result = HistorySearchResult(
            session: document.session,
            kind: kind,
            transcriptMatchCount: count,
            excerpt: excerpt
        )
        return (result, firstSpan)
    }

    /// Every occurrence of a query in one span, as character offsets.
    ///
    /// A pure-ASCII query in a pure-ASCII span is matched on folded ASCII
    /// bytes, where a byte offset is a character offset. A span outside ASCII
    /// is matched on keys when the query and the span both have them, where
    /// the scalars before a match are the characters before it. A query that
    /// needs a key outside ASCII has no match in a pure-ASCII span. Anything
    /// else — a span or a query with a character that has no key — is
    /// matched through `String.range(of:options:)`, which is the answer the
    /// keys reproduce.
    ///
    /// - Parameters:
    ///   - query: The prepared query.
    ///   - span: The span to search.
    ///   - folded: The span's folded form, when it has one.
    /// - Returns: The offset and length of each match, in characters, in the
    ///   order they occur.
    private static func matches(
        of query: PreparedQuery,
        in span: TranscriptSpan,
        folded: TranscriptSearchIndex.FoldedSpan?
    ) -> [(offset: Int, length: Int)] {
        switch folded {
        case .ascii(let bytes)?:
            if let ascii = query.ascii {
                return byteMatches(of: ascii, in: bytes, length: ascii.count, countingScalars: false)
            }
            if query.needsMoreThanASCII { return [] }
        case .keys(let bytes)?:
            if let keys = query.keys {
                return byteMatches(of: keys, in: bytes, length: query.length, countingScalars: true)
            }
        case nil:
            break
        }

        var found: [(offset: Int, length: Int)] = []
        let text = span.text
        let needle = query.needle
        var searchStart = text.startIndex
        while let range = text.range(of: needle, options: matchOptions, range: searchStart..<text.endIndex, locale: nil) {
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

    /// Every occurrence of folded bytes in a folded span, as character
    /// offsets, without overlapping.
    ///
    /// - Parameters:
    ///   - needle: The query's folded bytes.
    ///   - haystack: The span's folded bytes.
    ///   - length: How many characters a match spans.
    ///   - countingScalars: Whether the characters before a position are the
    ///     scalars before it, for keys, rather than the bytes, for ASCII.
    /// - Returns: The offset and length of each match, in characters.
    private static func byteMatches(
        of needle: [UInt8],
        in haystack: [UInt8],
        length: Int,
        countingScalars: Bool
    ) -> [(offset: Int, length: Int)] {
        var found: [(offset: Int, length: Int)] = []
        var from = 0
        var characters = 0
        while let position = TranscriptSearchIndex.firstOccurrence(of: needle, in: haystack, from: from) {
            characters += countingScalars ? scalarCount(in: haystack, from: from, to: position) : position - from
            found.append((characters, length))
            characters += length
            from = position + needle.count
        }
        return found
    }

    /// How many UTF-8 scalars begin in a range of bytes.
    ///
    /// - Parameters:
    ///   - bytes: Well-formed UTF-8.
    ///   - start: The first byte counted.
    ///   - end: The byte after the last.
    private static func scalarCount(in bytes: [UInt8], from start: Int, to end: Int) -> Int {
        var count = 0
        for index in start..<end where bytes[index] & 0xC0 != 0x80 { count += 1 }
        return count
    }

    /// How strongly a query matches a title.
    ///
    /// - Parameters:
    ///   - needle: The trimmed query.
    ///   - title: The meeting's title.
    /// - Returns: The strongest title match, or `nil` when there is none.
    private static func titleKind(_ needle: String, title: String) -> HistoryMatchKind? {
        if title.caseInsensitiveCompare(needle) == .orderedSame { return .titleExact }
        if title.range(of: needle, options: [.caseInsensitive, .anchored], locale: nil) != nil {
            return .titlePrefix
        }
        if title.range(of: needle, options: matchOptions, locale: nil) != nil { return .titleSubstring }
        return nil
    }

    /// Cuts a bounded excerpt around a match, keeping the wording intact.
    ///
    /// - Parameters:
    ///   - span: The span the match was found in.
    ///   - matchStart: Where the match begins, in characters.
    ///   - matchLength: How long the match is, in characters.
    /// - Returns: The excerpt.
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

    /// Orders two results.
    ///
    /// Strongest match kind first; within one kind, the transcript the query
    /// occurs in most often, then the one where it occurs earliest, then the
    /// newer session, and finally the directory path so the order never
    /// depends on how the folder happened to be listed.
    ///
    /// - Parameters:
    ///   - lhs: One scored result.
    ///   - rhs: Another.
    /// - Returns: Whether `lhs` sorts before `rhs`.
    private static func isOrderedBefore(
        _ lhs: (result: HistorySearchResult, firstSpan: Int),
        _ rhs: (result: HistorySearchResult, firstSpan: Int)
    ) -> Bool {
        if lhs.result.kind != rhs.result.kind { return lhs.result.kind < rhs.result.kind }
        if lhs.result.transcriptMatchCount != rhs.result.transcriptMatchCount {
            return lhs.result.transcriptMatchCount > rhs.result.transcriptMatchCount
        }
        if lhs.firstSpan != rhs.firstSpan { return lhs.firstSpan < rhs.firstSpan }
        if lhs.result.session.sortDate != rhs.result.session.sortDate {
            return lhs.result.session.sortDate > rhs.result.session.sortDate
        }
        return lhs.result.session.directory.path < rhs.result.session.directory.path
    }
}
