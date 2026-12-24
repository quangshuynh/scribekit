//
//  HistoryCorpus.swift
//  ScribeKitTests
//

import Foundation
@testable import ScribeKit

/// A deterministic save folder of synthetic meetings, written to disk exactly
/// as ScribeKit writes real ones.
///
/// Every transcript is produced by ``TranscriptMarkdownFormatter`` — header,
/// minute headings, clock lines, gap markers and footer — so History reads
/// the bytes it would read from a real meeting, not a second author's idea of
/// them. Every meeting has a `session.json` carrying the SHA-256 seal of its
/// transcript, so a load verifies it the way it verifies a meeting closed by
/// this build, and every tenth one has a review sidecar.
///
/// The words come from a fixed vocabulary through a fixed-seed generator, so
/// span lengths and word frequencies look like speech rather than one
/// sentence repeated, and the same options always write the same bytes. One
/// meeting carries a rare phrase so a search has exactly one right answer.
///
/// Nothing here is a real recording or a real person's words.
nonisolated struct HistoryCorpus {

    /// Which language the synthetic speech is in.
    enum Language: String, Sendable, CaseIterable {
        /// English words, almost all ASCII; about one span in twenty-five
        /// names someone with an accented name, as real English meetings do.
        case english

        /// French words, so most spans hold accented characters and are
        /// matched on the keys of their characters rather than on folded
        /// ASCII bytes.
        case french
    }

    /// What to write.
    struct Options: Sendable {
        /// How many meetings.
        var meetings: Int

        /// How many finalised spans each one has. 240 spans of 15 seconds is
        /// an hour, the shape Interval 10 and Interval 31 measured.
        var spansPerMeeting: Int = 240

        /// The language of the synthetic speech.
        var language: Language = .english

        /// Every how many meetings a review sidecar is written, or `nil` for
        /// none.
        var reviewEvery: Int? = 10
    }

    /// What was written.
    struct Summary: Sendable {
        /// How many meetings.
        let meetings: Int

        /// How many spans across all of them.
        let spans: Int

        /// The total size of every transcript, in bytes.
        let transcriptBytes: Int

        /// The title of the one meeting that holds ``rarePhrase``.
        let rarePhraseTitle: String
    }

    /// A phrase that occurs in exactly one meeting.
    static func rarePhrase(_ language: Language) -> String {
        switch language {
        case .english: "zephyr migration checklist"
        case .french: "migration zéphyr"
        }
    }

    /// A common word, present in most meetings.
    static func commonWord(_ language: Language) -> String {
        switch language {
        case .english: "deployment"
        case .french: "déploiement"
        }
    }

    /// The zone every transcript is written in.
    static let zone = TimeZone(identifier: "America/New_York")!

    /// The newest meeting's start. Each earlier one starts eight hours before
    /// the next, so a few thousand meetings span a few years.
    static let newestStart = Date(timeIntervalSince1970: 1_788_012_060)

    private static let english = """
        the a we should think about this that release deployment schedule review team customer meeting \
        next week today tomorrow already maybe probably really just going to need have been will can \
        could would want make sure check with them us you I it is was are were be on in at for from \
        with about into over after before during budget roadmap design build test ship feature bug fix \
        server client database query index cache latency memory battery audio microphone transcript \
        question answer point idea plan problem issue risk estimate timeline quarter launch demo
        """.split(separator: " ").map(String.init)

    private static let englishNames = ["José", "Zoë", "Renée", "Søren", "Chloé", "Björn"]

    private static let french = """
        le la les un une des du de et ou mais donc pour avec sans sur sous dans entre après avant \
        pendant nous vous ils elle être avoir faire réunion équipe déploiement été très déjà prêt \
        problème idée planifié sécurité qualité données requête mémoire batterie client serveur à côté \
        où ça budget feuille route conception construire tester livrer fonctionnalité bogue corriger \
        latence cache index question réponse point plan risque estimation calendrier trimestre lancement \
        démo semaine prochaine aujourd’hui demain peut-être vraiment besoin vérifier
        """.split(separator: " ").map(String.init)

    private static let titles = [
        "Weekly Sync", "Design Review", "Customer Call", "Planning", "Retrospective",
        "Architecture Discussion", "Release Readiness", "One-on-One", "Incident Review", "Roadmap"
    ]

    /// A small linear congruential generator: deterministic, and more than
    /// random enough to vary sentence shape.
    private struct Generator {
        var state: UInt64

        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    /// Writes a corpus into a folder, which must exist and be empty.
    ///
    /// - Parameters:
    ///   - options: What to write.
    ///   - folder: The save folder.
    /// - Returns: What was written.
    /// - Throws: Whatever the filesystem throws.
    @discardableResult
    static func write(_ options: Options, into folder: URL) throws -> Summary {
        var taken = Set<String>()
        var spans = 0
        var bytes = 0
        let rareMeeting = min(137, options.meetings / 2)
        var rareTitle = ""

        for meeting in 0..<options.meetings {
            let title = "\(titles[meeting % titles.count]) \(meeting)"
            if meeting == rareMeeting { rareTitle = title }
            let started = newestStart.addingTimeInterval(-Double(meeting) * 28_800)
            let name = SessionDirectoryName.make(date: started, title: title, timeZone: zone) { taken.contains($0) }
            taken.insert(name)

            let layout = SessionArtifactLayout(destination: folder, directoryName: name)
            try FileManager.default.createDirectory(at: layout.metadataDirectory, withIntermediateDirectories: true)

            let mode: CaptureMode = meeting.isMultiple(of: 2) ? .applications : .microphone
            let sources = mode == .microphone ? ["MacBook Air Microphone"] : ["Zoom"]
            let localeIdentifier = options.language == .english ? "en-US" : "fr-FR"
            let texts = spanTexts(meeting: meeting, count: options.spansPerMeeting, options: options,
                                  includesRarePhrase: meeting == rareMeeting)
            let markdown = transcript(title: title, sources: sources, locale: localeIdentifier, started: started,
                                      texts: texts)
            let data = Data(markdown.utf8)
            try data.write(to: layout.transcriptURL)

            let sessionID = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", meeting))!
            let duration = Double(options.spansPerMeeting) * 15
            try SessionRecoveryMetadata(
                sessionID: sessionID,
                title: title,
                startedAt: started,
                sourceNames: sources,
                localeIdentifier: localeIdentifier,
                captureMode: mode,
                audioRetention: AudioRetentionMode.none,
                status: .completed,
                endedAt: started.addingTimeInterval(duration),
                capturedDuration: duration,
                transcriptSeal: TranscriptSeal.sealing(data)
            ).encoded().write(to: layout.metadataURL)

            if let every = options.reviewEvery, meeting.isMultiple(of: every), !texts.isEmpty {
                try SessionReviewMetadata(
                    sessionID: sessionID,
                    recognizerConfidenceAvailable: true,
                    candidates: [TranscriptReviewCandidate(
                        spanIndex: texts.count / 3,
                        startTime: Double(texts.count / 3) * 15,
                        endTime: Double(texts.count / 3) * 15 + 6,
                        confidence: 0.31,
                        reasons: [.lowConfidence]
                    )]
                ).encoded().write(to: layout.reviewURL)
            }

            spans += texts.count
            bytes += data.count
        }
        return Summary(meetings: options.meetings, spans: spans, transcriptBytes: bytes, rarePhraseTitle: rareTitle)
    }

    /// One meeting's recognised spans.
    ///
    /// - Parameters:
    ///   - meeting: Which meeting, which seeds its words.
    ///   - count: How many spans.
    ///   - options: The corpus options.
    ///   - includesRarePhrase: Whether the rare phrase is said halfway through.
    /// - Returns: The span texts.
    static func spanTexts(meeting: Int, count: Int, options: Options, includesRarePhrase: Bool) -> [String] {
        var generator = Generator(state: UInt64(meeting) &* 2_654_435_761 &+ 97)
        let vocabulary = options.language == .english ? english : french
        return (0..<count).map { index in
            var words = (0..<(18 + generator.next(14))).map { _ in vocabulary[generator.next(vocabulary.count)] }
            if options.language == .english, generator.next(25) == 0 {
                words.insert(englishNames[generator.next(englishNames.count)], at: generator.next(words.count))
            }
            words[0] = words[0].prefix(1).uppercased() + words[0].dropFirst()
            if includesRarePhrase, index == count / 2 {
                words += rarePhrase(options.language).split(separator: " ").map(String.init)
            }
            return words.joined(separator: " ") + "."
        }
    }

    /// A whole transcript, as the writer produces it over a meeting.
    ///
    /// A gap is reported every 97 spans, as recognition falling behind would.
    private static func transcript(
        title: String,
        sources: [String],
        locale: String,
        started: Date,
        texts: [String]
    ) -> String {
        var formatter = TranscriptMarkdownFormatter(startedAt: started, timeZone: zone)
        var markdown = formatter.header(title: title, sourceNames: sources, localeIdentifier: locale)
        for (index, text) in texts.enumerated() {
            let start = Double(index) * 15
            markdown += formatter.finalSegment(TranscriptSegment(
                text: text,
                startTime: start,
                endTime: start + 4 + Double(index % 9),
                state: .final,
                localeIdentifier: locale
            ))
            if index > 0, index.isMultiple(of: 97) {
                markdown += formatter.gap(TranscriptGap(
                    startTime: start + 14,
                    endTime: start + 15,
                    duration: 0.6,
                    reason: .audioDropped
                ))
            }
        }
        markdown += formatter.footer(endedAt: started.addingTimeInterval(Double(texts.count) * 15))
        return markdown
    }
}
