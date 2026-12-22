//
//  TranscriptRendition.swift
//  ScribeKit
//

import Foundation

// MARK: - Why passage times cannot be used

/// Why a meeting's recorded passage times cannot be used, so it is not offered
/// as subtitles and its JSON carries no times.
///
/// Subtitles need a start and an end for every passage, measured rather than
/// derived. Each case names something ScribeKit found that means the times it
/// has are absent, unusable, or might belong to other words — and in every
/// case the answer is to refuse, never to fill the hole. No time is ever
/// derived from the transcript's wall-clock headings, interpolated between
/// neighbouring passages, padded out or guessed.
///
/// Cases that concern one passage carry its span index, so a test or a
/// diagnostic can say which; the explanation shown to the user does not,
/// because nothing in the interface numbers passages.
nonisolated enum SubtitleUnavailableReason: Error, Equatable, Sendable {

    /// The meeting is still open, so nothing has been recorded yet.
    case meetingStillOpen

    /// There is no `timing.json`: the meeting was recorded before ScribeKit
    /// kept one, never closed in ScribeKit, or its sidecar could not be
    /// written when it did.
    case timingNotRecorded

    /// `timing.json` is there and could not be read.
    case timingUnreadable

    /// `timing.json` is not a record this build can interpret.
    case timingDamaged

    /// `timing.json` announces a schema version this build does not know.
    case timingFromNewerVersion(Int)

    /// `timing.json` names a different meeting, or the meeting has no
    /// recorded identity to compare it with.
    case timingForAnotherMeeting

    /// The transcript's bytes differ from the ones ScribeKit sealed, so its
    /// passages may no longer be the ones the times were recorded for.
    case transcriptChanged

    /// There is no seal to check the transcript against, so ScribeKit cannot
    /// confirm its passages are the ones the times were recorded for.
    case transcriptUnverified(TranscriptIntegrity.UnverifiedReason)

    /// The transcript had to be read to count its passages, and could not
    /// be.
    case transcriptUnreadable

    /// The record holds times for a different number of passages than the
    /// transcript has.
    case passageCountMismatch(recorded: Int, inTranscript: Int)

    /// The record times one passage more than once.
    case duplicatePassageTiming(spanIndex: Int)

    /// A passage in the transcript has no recorded time.
    case missingPassageTiming(spanIndex: Int)

    /// The transcript has no passages, so there is nothing to time.
    case noPassages

    /// A recorded time is negative, not a number, infinite, or too large to
    /// write.
    case invalidPassageTime(spanIndex: Int)

    /// A passage's end is not later than its start once both are rounded to
    /// the millisecond a subtitle states.
    case passageWithoutDuration(spanIndex: Int)

    /// A passage starts earlier than the passage before it.
    case passagesOutOfOrder(spanIndex: Int)

    /// A stable name for the reason, for a JSON export and the log. It
    /// carries no time, no text and no path.
    var code: String {
        switch self {
        case .meetingStillOpen: "meetingStillOpen"
        case .timingNotRecorded: "timingNotRecorded"
        case .timingUnreadable: "timingUnreadable"
        case .timingDamaged: "timingDamaged"
        case .timingFromNewerVersion: "timingFromNewerVersion"
        case .timingForAnotherMeeting: "timingForAnotherMeeting"
        case .transcriptChanged: "transcriptChanged"
        case .transcriptUnverified: "transcriptUnverified"
        case .transcriptUnreadable: "transcriptUnreadable"
        case .passageCountMismatch: "passageCountMismatch"
        case .duplicatePassageTiming: "duplicatePassageTiming"
        case .missingPassageTiming: "missingPassageTiming"
        case .noPassages: "noPassages"
        case .invalidPassageTime: "invalidPassageTime"
        case .passageWithoutDuration: "passageWithoutDuration"
        case .passagesOutOfOrder: "passagesOutOfOrder"
        }
    }

    /// One or two sentences saying what ScribeKit found, without quoting the
    /// transcript and without naming a path. Written to stand on its own: it
    /// explains a disabled subtitle choice, a refused export and a JSON file
    /// without times alike.
    var explanation: String {
        switch self {
        case .meetingStillOpen:
            "This meeting is still open, so the times its passages were spoken have not been recorded yet."
        case .timingNotRecorded:
            "No passage times were recorded for this meeting. Meetings recorded before ScribeKit kept them "
            + "have none, and neither does a meeting that did not close normally."
        case .timingUnreadable:
            "This meeting's recorded passage times could not be read."
        case .timingDamaged:
            "This meeting's recorded passage times are damaged, so ScribeKit does not rely on them."
        case let .timingFromNewerVersion(version):
            "This meeting's passage times were recorded by a newer version of ScribeKit (format \(version)), "
            + "which this version cannot read."
        case .timingForAnotherMeeting:
            "The passage times in this meeting's folder were recorded for a different meeting."
        case .transcriptChanged:
            "The transcript has changed since ScribeKit closed it, so its passages may no longer match the "
            + "times recorded for them."
        case .transcriptUnverified:
            "ScribeKit cannot confirm the transcript is the file it closed, so its passages might not match "
            + "the times recorded for them."
        case .transcriptUnreadable:
            "The transcript could not be read, so its passages cannot be matched to the times recorded for them."
        case let .passageCountMismatch(recorded, inTranscript):
            "Times were recorded for \(Self.passages(recorded)), and the transcript has "
            + "\(Self.passages(inTranscript)), so the two cannot be matched up."
        case .duplicatePassageTiming:
            "The recorded passage times name one passage more than once, so they cannot be matched to the "
            + "transcript."
        case .missingPassageTiming:
            "A passage in the transcript has no recorded time."
        case .noPassages:
            "This meeting has no transcribed passages, so there is nothing to time."
        case .invalidPassageTime:
            "A recorded passage time is negative, not a number, or too large to use."
        case .passageWithoutDuration:
            "A passage's recorded end is not later than its start, to the millisecond."
        case .passagesOutOfOrder:
            "A passage's recorded start is earlier than the start of the passage before it."
        }
    }

    /// A count of passages, in words.
    private static func passages(_ count: Int) -> String {
        count == 1 ? "1 passage" : "\(count) passages"
    }
}

/// Whether a meeting can be exported as subtitles.
nonisolated enum SubtitleAvailability: Equatable, Sendable {

    /// Every passage has a usable recorded start and end.
    case available

    /// Subtitles are not offered, for this reason.
    case unavailable(SubtitleUnavailableReason)

    /// Whether subtitles are offered.
    var isAvailable: Bool { self == .available }
}

// MARK: - Validated times

/// What one read found where a meeting's passage-timing sidecar would be.
nonisolated enum PassageTimingEvidence: Equatable, Sendable {

    /// Nothing is there.
    case absent

    /// Something is there and could not be read.
    case unreadable

    /// The sidecar's bytes, not yet interpreted.
    case recorded(Data)
}

/// One passage's recorded times, checked, with the whole milliseconds a
/// subtitle states.
nonisolated struct ValidatedPassageTiming: Equatable, Sendable {

    /// The span's position in the transcript.
    let spanIndex: Int

    /// The start exactly as it was recorded, in seconds of captured audio.
    let startSeconds: Double

    /// The end exactly as it was recorded, in seconds of captured audio.
    let endSeconds: Double

    /// The start rounded to the nearest millisecond.
    let startMilliseconds: Int

    /// The end rounded to the nearest millisecond, always later than
    /// ``startMilliseconds``.
    let endMilliseconds: Int
}

/// Recorded times for every passage of one transcript, each checked.
nonisolated struct ValidatedPassageTimings: Equatable, Sendable {

    /// One entry per passage, in passage order: entry *i* is span *i*.
    let passages: [ValidatedPassageTiming]
}

/// One subtitle: a passage's text and its checked times.
nonisolated struct SubtitleCue: Equatable, Sendable {

    /// The span's position in the transcript.
    let spanIndex: Int

    /// When the passage starts, in whole milliseconds of captured audio.
    let startMilliseconds: Int

    /// When the passage ends, in whole milliseconds of captured audio.
    let endMilliseconds: Int

    /// The passage's text, exactly as the transcript holds it.
    let text: String
}

/// Decides whether recorded passage times can be put beside a transcript's
/// passages.
///
/// Pure: bytes and values in, a verdict out, nothing read or written. Every
/// check refuses rather than repairs, and the first one that fails is the
/// reason given. A time that survives all of them is one the recogniser
/// reported for exactly that passage of exactly this transcript, and the only
/// change ever made to it is the rounding to whole milliseconds a subtitle
/// format requires.
nonisolated enum PassageTimingValidation {

    /// Checks what was found where the sidecar would be.
    ///
    /// The checks, in order: the meeting has closed; the sidecar is there,
    /// readable, a record and a version this build knows; the transcript's
    /// integrity verdict is ``TranscriptIntegrity/verified``; the record names
    /// this meeting; it times exactly the passages `0..<spanCount`, each once;
    /// there is at least one; and every passage's times are usable.
    ///
    /// - Parameters:
    ///   - evidence: What one read found where `timing.json` would be.
    ///   - session: The meeting, for its status and identity.
    ///   - integrity: The verdict on the transcript the times would be used
    ///     with, taken from the same bytes.
    ///   - spanCount: How many passages that transcript has.
    /// - Returns: The checked times, or the reason they cannot be used.
    static func validate(
        _ evidence: PassageTimingEvidence,
        for session: HistorySession,
        integrity: TranscriptIntegrity,
        spanCount: Int
    ) -> Result<ValidatedPassageTimings, SubtitleUnavailableReason> {
        guard session.status != .inProgress else { return .failure(.meetingStillOpen) }

        let data: Data
        switch evidence {
        case .absent: return .failure(.timingNotRecorded)
        case .unreadable: return .failure(.timingUnreadable)
        case let .recorded(bytes): data = bytes
        }

        let timing: SessionPassageTiming
        do {
            timing = try SessionPassageTiming.decoded(from: data)
        } catch SessionPassageTimingError.unsupportedSchemaVersion(let version) {
            return .failure(.timingFromNewerVersion(version))
        } catch {
            return .failure(.timingDamaged)
        }
        return validate(timing, for: session, integrity: integrity, spanCount: spanCount)
    }

    /// Checks a decoded record against one transcript.
    ///
    /// - Parameters:
    ///   - timing: The decoded sidecar.
    ///   - session: The meeting, for its identity.
    ///   - integrity: The verdict on the transcript the times would be used
    ///     with.
    ///   - spanCount: How many passages that transcript has.
    /// - Returns: The checked times, or the reason they cannot be used.
    static func validate(
        _ timing: SessionPassageTiming,
        for session: HistorySession,
        integrity: TranscriptIntegrity,
        spanCount: Int
    ) -> Result<ValidatedPassageTimings, SubtitleUnavailableReason> {
        // The times were recorded for the passages ScribeKit wrote. Only a
        // transcript proved to be that file can be trusted to still have
        // them, in that order.
        switch integrity {
        case .verified: break
        case .changed: return .failure(.transcriptChanged)
        case let .unverified(reason): return .failure(.transcriptUnverified(reason))
        }
        guard let sessionID = session.sessionID, sessionID == timing.sessionID else {
            return .failure(.timingForAnotherMeeting)
        }
        guard timing.spans.count == spanCount else {
            return .failure(.passageCountMismatch(recorded: timing.spans.count, inTranscript: spanCount))
        }

        // With the counts equal, a duplicate or an index the transcript does
        // not have leaves some passage untimed.
        var slots = [PassageTiming?](repeating: nil, count: spanCount)
        for entry in timing.spans where slots.indices.contains(entry.spanIndex) {
            guard slots[entry.spanIndex] == nil else {
                return .failure(.duplicatePassageTiming(spanIndex: entry.spanIndex))
            }
            slots[entry.spanIndex] = entry
        }
        if let untimed = slots.firstIndex(where: { $0 == nil }) {
            return .failure(.missingPassageTiming(spanIndex: untimed))
        }
        guard spanCount > 0 else { return .failure(.noPassages) }

        var passages: [ValidatedPassageTiming] = []
        passages.reserveCapacity(spanCount)
        var previousStart: Double?
        for case let entry? in slots {
            guard let start = milliseconds(entry.startSeconds), let end = milliseconds(entry.endSeconds) else {
                return .failure(.invalidPassageTime(spanIndex: entry.spanIndex))
            }
            guard end > start else { return .failure(.passageWithoutDuration(spanIndex: entry.spanIndex)) }
            // Compared as recorded rather than as rounded, so a start that
            // went backwards is refused even when rounding would hide it.
            if let previousStart, entry.startSeconds < previousStart {
                return .failure(.passagesOutOfOrder(spanIndex: entry.spanIndex))
            }
            previousStart = entry.startSeconds
            passages.append(ValidatedPassageTiming(
                spanIndex: entry.spanIndex,
                startSeconds: entry.startSeconds,
                endSeconds: entry.endSeconds,
                startMilliseconds: start,
                endMilliseconds: end
            ))
        }
        return .success(ValidatedPassageTimings(passages: passages))
    }

    /// Checks recorded times against a transcript and pairs each passage with
    /// its own.
    ///
    /// - Parameters:
    ///   - document: The transcript, parsed from the bytes `integrity` was
    ///     taken from. Its spans are numbered by position, which is what the
    ///     record's indexes name.
    ///   - evidence: What the same read found where `timing.json` would be.
    ///   - session: The meeting.
    ///   - integrity: The verdict on the transcript's bytes.
    /// - Returns: One cue per passage, in passage order, or the reason there
    ///   can be none.
    static func cues(
        for document: TranscriptDocument,
        evidence: PassageTimingEvidence,
        session: HistorySession,
        integrity: TranscriptIntegrity
    ) -> Result<[SubtitleCue], SubtitleUnavailableReason> {
        validate(evidence, for: session, integrity: integrity, spanCount: document.spans.count).map { timings in
            zip(document.spans, timings.passages).map { span, timing in
                SubtitleCue(
                    spanIndex: span.index,
                    startMilliseconds: timing.startMilliseconds,
                    endMilliseconds: timing.endMilliseconds,
                    text: span.text
                )
            }
        }
    }

    /// A recorded time in whole milliseconds.
    ///
    /// Rounded to the nearest millisecond, a half rounding away from zero, in
    /// double precision: `59.9995` is `60000`. That is the only change a time
    /// undergoes, and only because the subtitle formats state milliseconds.
    ///
    /// - Parameter seconds: The time as recorded.
    /// - Returns: The milliseconds, or `nil` for a time that is negative, not
    ///   a number, infinite, or too large for a whole number of milliseconds.
    static func milliseconds(_ seconds: Double) -> Int? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return Int(exactly: (seconds * 1_000).rounded(.toNearestOrAwayFromZero))
    }
}

// MARK: - Renditions

/// A meeting's transcript rendered as plain text, JSON or subtitles.
///
/// Every rendition is a pure function of what was read: the parsed transcript,
/// the meeting as History listed it, the integrity verdict of the same bytes,
/// and — for formats that carry times — passage times that passed
/// ``PassageTimingValidation``. Nothing is read or written here, and the same
/// inputs always produce the same bytes.
///
/// A passage's words are never reflowed, trimmed, corrected or summarised.
/// The only changes made to them are the ones a format makes unavoidable, and
/// each is named where it happens. Plain text and JSON carry the transcript's
/// header and its passages; the structural remarks ScribeKit writes between
/// passages — transcription gaps, pauses, interruptions — and the closing
/// block stay in the Markdown, which is what an exact copy is for.
nonisolated enum TranscriptRendition {

    /// What a JSON export identifies itself as.
    static let jsonFormatIdentifier = "scribekit.transcript"

    /// The version of the JSON layout this build writes.
    static let jsonFormatVersion = 1

    /// The label a user-given display name is written under in plain text,
    /// so it is never mistaken for the recorded title.
    static let displayNameLabel = "Display name (set by the user)"

    // MARK: Plain text

    /// The transcript as plain text.
    ///
    /// The title, the user's display name when one is given and labelled as
    /// theirs, the header's facts as `Key: Value` lines, then each passage as
    /// its time and its text, with one blank line before each passage. The
    /// time is the one the transcript states: the clock line exactly as
    /// written, with the minute heading's `AM` or `PM` only for a transcript
    /// written before every time carried its own. Lines end in `\n`; the text
    /// is UTF-8 with no byte-order mark once encoded.
    ///
    /// - Parameters:
    ///   - document: The parsed transcript.
    ///   - session: The meeting, whose recorded title stands in only when the
    ///     transcript states none.
    ///   - displayName: The user's own name for the meeting, or `nil`.
    /// - Returns: The rendition.
    static func plainText(
        of document: TranscriptDocument,
        session: HistorySession,
        displayName: String?
    ) -> String {
        var lines = [document.title ?? session.title]
        if let name = given(displayName) {
            lines.append("\(displayNameLabel): \(name)")
        }
        lines += document.headerFields.map { "\($0.key): \($0.value)" }
        for span in document.spans {
            lines.append("")
            lines.append(span.timestampDescription)
            lines.append(span.text)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: JSON

    /// The meeting and its transcript as structured JSON.
    ///
    /// The recorded facts come from the session as History listed it; the
    /// passages and their wording from the transcript, verbatim. The integrity
    /// verdict is the one taken from the bytes the passages were parsed from.
    /// Passage times appear only when every one of them passed validation, as
    /// the seconds that were recorded rather than rounded ones; the top-level
    /// `timings` object says whether they are included, and why not when they
    /// are not. Keys are sorted, so the same inputs give the same bytes.
    ///
    /// - Parameters:
    ///   - document: The parsed transcript.
    ///   - session: The meeting as History listed it.
    ///   - displayName: The user's own name for the meeting, or `nil`. Written
    ///     under its own key, never in place of the recorded title.
    ///   - integrity: The verdict on the bytes `document` was parsed from.
    ///   - timings: The validated times, or why there are none.
    /// - Returns: The rendition, ending in a newline.
    /// - Throws: An encoding error, which every value here being a string, a
    ///   whole number or a finite time makes unreachable in practice.
    static func json(
        of document: TranscriptDocument,
        session: HistorySession,
        displayName: String?,
        integrity: TranscriptIntegrity,
        timings: Result<ValidatedPassageTimings, SubtitleUnavailableReason>
    ) throws -> String {
        var included: ValidatedPassageTimings?
        var omitted: SubtitleUnavailableReason?
        switch timings {
        case let .success(validated) where validated.passages.count == document.spans.count:
            included = validated
        case let .success(validated):
            omitted = .passageCountMismatch(recorded: validated.passages.count, inTranscript: document.spans.count)
        case let .failure(reason):
            omitted = reason
        }

        let passages = document.spans.enumerated().map { position, span in
            let timing = included?.passages[position]
            return JSONPassage(
                index: span.index,
                clock: span.clock,
                heading: span.heading,
                text: span.text,
                startSeconds: timing?.startSeconds,
                endSeconds: timing?.endSeconds
            )
        }
        let value = JSONTranscript(
            format: jsonFormatIdentifier,
            formatVersion: jsonFormatVersion,
            title: session.title,
            userDisplayName: given(displayName),
            sessionID: session.sessionID,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            captureMode: session.knownCaptureMode?.rawValue,
            sources: session.sourceNames,
            language: session.localeIdentifier,
            integrity: JSONIntegrity(integrity),
            timings: omitted.map(JSONTimings.init(omitted:)) ?? .included,
            passages: passages
        )
        let data = try jsonEncoder.encode(value)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// The encoder every JSON rendition is written with: sorted keys, no
    /// escaped slashes and ISO-8601 dates, so output is deterministic and
    /// locale-independent.
    private static var jsonEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    // MARK: Subtitles

    /// The passages as SubRip subtitles.
    ///
    /// Cues are numbered from 1 and each is followed by a blank line. Times
    /// are `HH:MM:SS,mmm`. SubRip has no escape mechanism, so a passage's text
    /// is written as it is, apart from the two changes ``cueLines(of:)``
    /// describes.
    ///
    /// - Parameter cues: The passages and their validated times.
    /// - Returns: The rendition.
    static func subRip(_ cues: [SubtitleCue]) -> String {
        subtitles(cues, header: "", fractionSeparator: ",") { $0 }
    }

    /// The passages as WebVTT subtitles.
    ///
    /// The file opens with `WEBVTT` and a blank line; cues are numbered from 1
    /// and each is followed by a blank line. Times are `HH:MM:SS.mmm`. Besides
    /// the two changes ``cueLines(of:)`` describes, `&`, `<` and `>` are
    /// written as `&amp;`, `&lt;` and `&gt;`, which WebVTT reads back as the
    /// characters themselves — and which also makes `-->`, the one sequence
    /// that would end a cue early, impossible in cue text.
    ///
    /// - Parameter cues: The passages and their validated times.
    /// - Returns: The rendition.
    static func webVTT(_ cues: [SubtitleCue]) -> String {
        subtitles(cues, header: "WEBVTT\n\n", fractionSeparator: ".", escaping: escapedForWebVTT)
    }

    /// Writes numbered cues in the layout SubRip and WebVTT share.
    ///
    /// A passage with no line left to show — which a parsed transcript never
    /// has — is not written as an empty cue; the numbering counts the cues
    /// actually written.
    ///
    /// - Parameters:
    ///   - cues: The passages and their validated times.
    ///   - header: What the file opens with.
    ///   - fractionSeparator: The character between seconds and milliseconds.
    ///   - escaping: How one line of cue text is written.
    /// - Returns: The rendition.
    private static func subtitles(
        _ cues: [SubtitleCue],
        header: String,
        fractionSeparator: Character,
        escaping: (String) -> String
    ) -> String {
        var output = header
        var number = 0
        for cue in cues {
            let lines = cueLines(of: cue.text)
            guard !lines.isEmpty else { continue }
            number += 1
            output += "\(number)\n"
            output += timestamp(milliseconds: cue.startMilliseconds, fractionSeparator: fractionSeparator)
            output += " --> "
            output += timestamp(milliseconds: cue.endMilliseconds, fractionSeparator: fractionSeparator)
            output += "\n"
            for line in lines { output += escaping(line) + "\n" }
            output += "\n"
        }
        return output
    }

    /// A passage's text as the lines of a cue.
    ///
    /// Two changes, both forced by the formats and nothing else. A carriage
    /// return, alone or before a line feed, is a line break in both formats,
    /// so each becomes the line feed the rest of the file uses. And a blank
    /// line — empty, or holding nothing but whitespace — ends a cue in both,
    /// so it is left out rather than allowed to cut the passage short. Every
    /// other character, line and space is kept exactly.
    ///
    /// - Parameter text: The passage's text.
    /// - Returns: Its non-blank lines, in order.
    static func cueLines(of text: String) -> [String] {
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        var afterCarriageReturn = false
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\r":
                lines.append(String(line))
                line = String.UnicodeScalarView()
                afterCarriageReturn = true
            case "\n":
                // The line feed of a CRLF pair; the carriage return already
                // ended the line.
                if !afterCarriageReturn {
                    lines.append(String(line))
                    line = String.UnicodeScalarView()
                }
                afterCarriageReturn = false
            default:
                line.append(scalar)
                afterCarriageReturn = false
            }
        }
        lines.append(String(line))
        return lines.filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// One line of WebVTT cue text, with the three characters WebVTT treats
    /// as markup written as the character references it reads back as text.
    ///
    /// - Parameter line: The line.
    /// - Returns: The line, escaped.
    static func escapedForWebVTT(_ line: String) -> String {
        var escaped = String.UnicodeScalarView()
        for scalar in line.unicodeScalars {
            switch scalar {
            case "&": escaped.append(contentsOf: "&amp;".unicodeScalars)
            case "<": escaped.append(contentsOf: "&lt;".unicodeScalars)
            case ">": escaped.append(contentsOf: "&gt;".unicodeScalars)
            default: escaped.append(scalar)
            }
        }
        return String(escaped)
    }

    /// A subtitle time: hours of at least two digits, then minutes, seconds
    /// and milliseconds.
    ///
    /// - Parameters:
    ///   - milliseconds: The time in whole milliseconds, never negative.
    ///   - fractionSeparator: `,` for SubRip, `.` for WebVTT.
    /// - Returns: A string such as `01:02:03,004`, or `123:00:00.000` past
    ///   ninety-nine hours.
    static func timestamp(milliseconds: Int, fractionSeparator: Character) -> String {
        let hours = milliseconds / 3_600_000
        let minutes = milliseconds / 60_000 % 60
        let seconds = milliseconds / 1_000 % 60
        let fraction = milliseconds % 1_000
        return padded(hours, to: 2) + ":" + padded(minutes, to: 2) + ":" + padded(seconds, to: 2)
            + String(fractionSeparator) + padded(fraction, to: 3)
    }

    /// A number in decimal with leading zeros up to a width, and as many
    /// digits as it needs beyond it.
    private static func padded(_ value: Int, to width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    /// A display name that was actually given: `nil`, empty or blank is not
    /// one. A given name is kept exactly as the user wrote it.
    private static func given(_ displayName: String?) -> String? {
        guard let displayName, !displayName.allSatisfy(\.isWhitespace) else { return nil }
        return displayName
    }
}

// MARK: - JSON layout

/// The top level of a JSON rendition.
private nonisolated struct JSONTranscript: Encodable {
    let format: String
    let formatVersion: Int
    let title: String
    let userDisplayName: String?
    let sessionID: UUID?
    let startedAt: Date?
    let endedAt: Date?
    let captureMode: String?
    let sources: [String]
    let language: String?
    let integrity: JSONIntegrity
    let timings: JSONTimings
    let passages: [JSONPassage]
}

/// One passage of a JSON rendition.
private nonisolated struct JSONPassage: Encodable {
    let index: Int
    let clock: String
    let heading: String?
    let text: String
    let startSeconds: Double?
    let endSeconds: Double?
}

/// The integrity verdict as JSON: machine-readable fields only, so nothing in
/// it depends on the locale of the Mac that wrote it.
private nonisolated struct JSONIntegrity: Encodable {
    let status: String
    let reason: String?
    let algorithm: String?
    let expectedByteCount: Int?
    let observedByteCount: Int?

    init(_ integrity: TranscriptIntegrity) {
        var reason: String?
        var algorithm: String?
        var expected: Int?
        var observed: Int?
        switch integrity {
        case .verified:
            status = "verified"
        case let .changed(expectedByteCount, observedByteCount):
            status = "changed"
            expected = expectedByteCount
            observed = observedByteCount
        case let .unverified(unverified):
            status = "unverified"
            switch unverified {
            case .noRecord: reason = "noRecord"
            case .notRecorded: reason = "notRecorded"
            case .stillOpen: reason = "stillOpen"
            case .interruptedBeforeSealing: reason = "interruptedBeforeSealing"
            case let .unsupportedAlgorithm(name):
                reason = "unsupportedAlgorithm"
                algorithm = name
            }
        }
        self.reason = reason
        self.algorithm = algorithm
        expectedByteCount = expected
        observedByteCount = observed
    }
}

/// Whether a JSON rendition carries passage times, and why not when it does
/// not.
private nonisolated struct JSONTimings: Encodable {
    let included: Bool
    let reason: String?
    let explanation: String

    /// Times are included; what they measure.
    static let included = JSONTimings(
        included: true,
        reason: nil,
        explanation: "startSeconds and endSeconds are seconds of captured audio from the meeting's first "
            + "captured frame, as the recogniser reported them. Time the meeting spent paused is not counted."
    )

    private init(included: Bool, reason: String?, explanation: String) {
        self.included = included
        self.reason = reason
        self.explanation = explanation
    }

    /// Times are left out, for this reason.
    init(omitted reason: SubtitleUnavailableReason) {
        self.init(included: false, reason: reason.code, explanation: reason.explanation)
    }
}
