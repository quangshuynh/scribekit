//
//  TranscriptRenditionTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

/// A small finished meeting whose every byte is known, for golden outputs.
///
/// Three passages: Unicode of every kind the formats must carry untouched —
/// a ZWJ sequence, a flag, a skin-tone modifier, CJK, a decomposed accent,
/// Hebrew and Arabic — the markup characters WebVTT must escape, a passage on
/// two lines with leading spaces, a gap remark between the first two, and the
/// closing block.
nonisolated enum RenditionFixture {

    static let sessionID = UUID(uuidString: "0A1B2C3D-4E5F-4061-8293-A4B5C6D7E8F9")!

    static let directory = URL(filePath: "/Users/example/Meetings/2026-08-29-reunion-tokyo", directoryHint: .isDirectory)

    static let markdown = """
    # Réunion — 東京 🚀

    **Date:** 2026-08-29
    **Started:** 10:01 AM
    **Sources:** QuickTime Player, Microsoft Teams
    **Language:** en-US
    **Captured by:** ScribeKit

    ## Transcript

    ### 10:01 AM

    **10:01:00 AM**

    Good morning & welcome, 👩‍💻 and 🇯🇵.

    > **Transcription gap:** about 1 second of audio was not transcribed.

    **10:01:20 AM**

    Fish <b>bold</b> --> next &amp; then
      Second line, cafe\u{301}, 東京

    ### 10:02 AM

    **10:02:05 AM**

    שלום עולם, مرحبا 👋🏽

    ---

    **Ended:** 10:03 AM
    **Duration:** 2 min 0 s

    """

    static var bytes: Data { Data(markdown.utf8) }

    static var document: TranscriptDocument { TranscriptDocument.parse(markdown) }

    /// The times recorded for the three passages.
    static let timing = SessionPassageTiming(sessionID: sessionID, spans: [
        PassageTiming(spanIndex: 0, startSeconds: 0, endSeconds: 2.5),
        PassageTiming(spanIndex: 1, startSeconds: 20.25, endSeconds: 24),
        PassageTiming(spanIndex: 2, startSeconds: 65, endSeconds: 69.875)
    ])

    /// The meeting as History lists it.
    static func session(
        status: HistorySessionStatus = .completed,
        sessionID: UUID? = sessionID,
        captureMode: CaptureMode? = nil,
        integrity: TranscriptIntegrity? = nil
    ) -> HistorySession {
        HistorySession(
            directory: directory,
            sessionID: sessionID,
            title: "Réunion — 東京 🚀",
            status: status,
            startedAt: TranscriptFixture.startedAt,
            endedAt: status == .inProgress ? nil : TranscriptFixture.startedAt.addingTimeInterval(120),
            sourceNames: ["QuickTime Player", "Microsoft Teams"],
            localeIdentifier: "en-US",
            transcriptURL: SessionArtifactLayout(directory: directory).transcriptURL,
            transcript: SessionFileInfo(byteCount: bytes.count, modifiedAt: nil),
            audioRetention: nil,
            audio: nil,
            captureMode: captureMode,
            transcriptSeal: .sealing(bytes),
            integrity: integrity
        )
    }

    /// The fixture's SubRip rendition.
    static let subRip = [
        "1",
        "00:00:00,000 --> 00:00:02,500",
        "Good morning & welcome, 👩‍💻 and 🇯🇵.",
        "",
        "2",
        "00:00:20,250 --> 00:00:24,000",
        "Fish <b>bold</b> --> next &amp; then",
        "  Second line, cafe\u{301}, 東京",
        "",
        "3",
        "00:01:05,000 --> 00:01:09,875",
        "שלום עולם, مرحبا 👋🏽",
        ""
    ].joined(separator: "\n") + "\n"

    /// The fixture's WebVTT rendition.
    static let webVTT = [
        "WEBVTT",
        "",
        "1",
        "00:00:00.000 --> 00:00:02.500",
        "Good morning &amp; welcome, 👩‍💻 and 🇯🇵.",
        "",
        "2",
        "00:00:20.250 --> 00:00:24.000",
        "Fish &lt;b&gt;bold&lt;/b&gt; --&gt; next &amp;amp; then",
        "  Second line, cafe\u{301}, 東京",
        "",
        "3",
        "00:01:05.000 --> 00:01:09.875",
        "שלום עולם, مرحبا 👋🏽",
        ""
    ].joined(separator: "\n") + "\n"

    /// The fixture's plain-text rendition, with a display name.
    static let plainText = [
        "Réunion — 東京 🚀",
        "Display name (set by the user): Tokyo weekly sync",
        "Date: 2026-08-29",
        "Started: 10:01 AM",
        "Sources: QuickTime Player, Microsoft Teams",
        "Language: en-US",
        "Captured by: ScribeKit",
        "",
        "10:01:00 AM",
        "Good morning & welcome, 👩‍💻 and 🇯🇵.",
        "",
        "10:01:20 AM",
        "Fish <b>bold</b> --> next &amp; then",
        "  Second line, cafe\u{301}, 東京",
        "",
        "10:02:05 AM",
        "שלום עולם, مرحبا 👋🏽"
    ].joined(separator: "\n") + "\n"

    /// The fixture's JSON rendition, with times and a display name.
    static let json = """
    {
      "captureMode" : "applications",
      "endedAt" : "2026-08-29T14:03:00Z",
      "format" : "scribekit.transcript",
      "formatVersion" : 1,
      "integrity" : {
        "status" : "verified"
      },
      "language" : "en-US",
      "passages" : [
        {
          "clock" : "10:01:00 AM",
          "endSeconds" : 2.5,
          "heading" : "10:01 AM",
          "index" : 0,
          "startSeconds" : 0,
          "text" : "Good morning & welcome, 👩‍💻 and 🇯🇵."
        },
        {
          "clock" : "10:01:20 AM",
          "endSeconds" : 24,
          "heading" : "10:01 AM",
          "index" : 1,
          "startSeconds" : 20.25,
          "text" : "Fish <b>bold</b> --> next &amp; then\\n  Second line, cafe\u{301}, 東京"
        },
        {
          "clock" : "10:02:05 AM",
          "endSeconds" : 69.875,
          "heading" : "10:02 AM",
          "index" : 2,
          "startSeconds" : 65,
          "text" : "שלום עולם, مرحبا 👋🏽"
        }
      ],
      "sessionID" : "0A1B2C3D-4E5F-4061-8293-A4B5C6D7E8F9",
      "sources" : [
        "QuickTime Player",
        "Microsoft Teams"
      ],
      "startedAt" : "2026-08-29T14:01:00Z",
      "timings" : {
        "explanation" : "startSeconds and endSeconds are seconds of captured audio from the meeting's first captured frame, as the recogniser reported them. Time the meeting spent paused is not counted.",
        "included" : true
      },
      "title" : "Réunion — 東京 🚀",
      "userDisplayName" : "Tokyo weekly sync"
    }

    """
}

/// Byte-for-byte comparison, so a change of normalisation — a decomposed
/// accent recomposed, say — fails even where `String` equality would not.
private func expectSameBytes(
    _ actual: String,
    _ expected: String,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(Array(actual.utf8) == Array(expected.utf8), sourceLocation: sourceLocation)
}

@Suite("Transcript renditions")
struct TranscriptRenditionTests {

    private let document = RenditionFixture.document

    private func cues(
        _ timing: SessionPassageTiming = RenditionFixture.timing
    ) throws -> [SubtitleCue] {
        try PassageTimingValidation.cues(
            for: document,
            evidence: .recorded(timing.encoded()),
            session: RenditionFixture.session(),
            integrity: .verified
        ).get()
    }

    /// One cue holding a text, for cue-text tests.
    private func cue(_ text: String, from start: Int = 0, to end: Int = 1_000) -> SubtitleCue {
        SubtitleCue(spanIndex: 0, startMilliseconds: start, endMilliseconds: end, text: text)
    }

    @Test("The fixture reads back as three passages, exactly as written")
    func fixtureIsAScribeKitTranscript() {
        #expect(document.isScribeKitTranscript)
        #expect(document.spans.map(\.index) == [0, 1, 2])
        #expect(document.spans.map(\.clock) == ["10:01:00 AM", "10:01:20 AM", "10:02:05 AM"])
        #expect(document.spans[1].text.unicodeScalars.elementsEqual(
            "Fish <b>bold</b> --> next &amp; then\n  Second line, cafe\u{301}, 東京".unicodeScalars
        ))
    }

    // MARK: - Golden outputs

    @Test("SubRip: numbered cues, comma milliseconds, text verbatim")
    func subRipGolden() throws {
        expectSameBytes(TranscriptRendition.subRip(try cues()), RenditionFixture.subRip)
    }

    @Test("WebVTT: the header, numbered cues, dot milliseconds, markup escaped and nothing else changed")
    func webVTTGolden() throws {
        expectSameBytes(TranscriptRendition.webVTT(try cues()), RenditionFixture.webVTT)
    }

    @Test("Plain text: the title, the user's name labelled as theirs, the header's facts, then each passage")
    func plainTextGolden() {
        let text = TranscriptRendition.plainText(
            of: document,
            session: RenditionFixture.session(),
            displayName: "Tokyo weekly sync"
        )

        expectSameBytes(text, RenditionFixture.plainText)
        #expect(!text.unicodeScalars.contains("\r"))
        #expect(text.utf8.first == UInt8(ascii: "R"), "no byte-order mark")
    }

    @Test("JSON: sorted keys, recorded facts, the verdict, and times only when validated")
    func jsonGolden() throws {
        let timings = PassageTimingValidation.validate(
            .recorded(try RenditionFixture.timing.encoded()),
            for: RenditionFixture.session(),
            integrity: .verified,
            spanCount: document.spans.count
        )

        let json = try TranscriptRendition.json(
            of: document,
            session: RenditionFixture.session(),
            displayName: "Tokyo weekly sync",
            integrity: .verified,
            timings: timings
        )

        expectSameBytes(json, RenditionFixture.json)
    }

    // MARK: - Plain text

    @Test("Plain text without a display name has no label line, and a blank name is no name", arguments: [
        nil, "", "   ", "\n\t"
    ] as [String?])
    func plainTextWithoutDisplayName(displayName: String?) {
        let text = TranscriptRendition.plainText(of: document, session: RenditionFixture.session(), displayName: displayName)

        #expect(!text.contains("Display name"))
        #expect(text.hasPrefix("Réunion — 東京 🚀\nDate: 2026-08-29\n"))
    }

    @Test("Plain text never puts the user's name in place of the recorded title")
    func displayNameNeverReplacesTheTitle() {
        let text = TranscriptRendition.plainText(of: document, session: RenditionFixture.session(), displayName: "Renamed")

        #expect(text.hasPrefix("Réunion — 東京 🚀\nDisplay name (set by the user): Renamed\n"))
    }

    @Test("A transcript from before every time carried its period shows the minute heading's")
    func legacyClockTakesTheHeadingsPeriod() {
        let legacy = """
        # Standup

        **Date:** 2025-11-03
        **Captured by:** ScribeKit

        ## Transcript

        ### 2:15 PM

        **2:15:07**

        Legacy span.

        """
        let document = TranscriptDocument.parse(legacy)

        let text = TranscriptRendition.plainText(of: document, session: RenditionFixture.session(), displayName: nil)

        #expect(document.spans.first?.clock == "2:15:07")
        expectSameBytes(text, "Standup\nDate: 2025-11-03\nCaptured by: ScribeKit\n\n2:15:07 PM\nLegacy span.\n")
    }

    @Test("Gap remarks, minute headings and the closing block are not passages, and are left in the Markdown")
    func plainTextCarriesOnlyPassages() {
        let text = TranscriptRendition.plainText(of: document, session: RenditionFixture.session(), displayName: nil)

        #expect(!text.contains("Transcription gap"))
        #expect(!text.contains("###"))
        #expect(!text.contains("Ended:"))
        #expect(!text.contains("**"))
    }

    // MARK: - JSON

    @Test("JSON is deterministic, and reads back as the same facts and the same words")
    func jsonRoundTrips() throws {
        let render = {
            try TranscriptRendition.json(
                of: document,
                session: RenditionFixture.session(),
                displayName: nil,
                integrity: .verified,
                timings: .failure(.timingNotRecorded)
            )
        }
        let first = try render()
        #expect(try render() == first)

        let object = try #require(try JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: Any])
        #expect(object["format"] as? String == "scribekit.transcript")
        #expect(object["formatVersion"] as? Int == 1)
        #expect(object["title"] as? String == "Réunion — 東京 🚀")
        #expect(object["userDisplayName"] == nil)
        #expect(object["sessionID"] as? String == RenditionFixture.sessionID.uuidString)
        #expect(object["startedAt"] as? String == "2026-08-29T14:01:00Z")
        #expect(object["endedAt"] as? String == "2026-08-29T14:03:00Z")
        #expect(object["sources"] as? [String] == ["QuickTime Player", "Microsoft Teams"])
        let timings = try #require(object["timings"] as? [String: Any])
        #expect(timings["included"] as? Bool == false)
        #expect(timings["reason"] as? String == "timingNotRecorded")
        #expect(timings["explanation"] as? String == SubtitleUnavailableReason.timingNotRecorded.explanation)
        let passages = try #require(object["passages"] as? [[String: Any]])
        #expect(passages.count == 3)
        for (passage, span) in zip(passages, document.spans) {
            #expect(passage["index"] as? Int == span.index)
            #expect(passage["clock"] as? String == span.clock)
            #expect(passage["heading"] as? String == span.heading)
            let text = try #require(passage["text"] as? String)
            #expect(text.unicodeScalars.elementsEqual(span.text.unicodeScalars))
            #expect(passage["startSeconds"] == nil)
            #expect(passage["endSeconds"] == nil)
        }
    }

    @Test("JSON carries the recorded times exactly, not the rounded milliseconds")
    func jsonTimesAreTheRecordedSeconds() throws {
        let timing = SessionPassageTiming(sessionID: RenditionFixture.sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: 0.1 + 0.2, endSeconds: 2.000_4),
            PassageTiming(spanIndex: 1, startSeconds: 20.25, endSeconds: 24),
            PassageTiming(spanIndex: 2, startSeconds: 65, endSeconds: 69.875)
        ])
        let timings = PassageTimingValidation.validate(
            .recorded(try timing.encoded()),
            for: RenditionFixture.session(),
            integrity: .verified,
            spanCount: 3
        )

        let json = try TranscriptRendition.json(
            of: document,
            session: RenditionFixture.session(),
            displayName: nil,
            integrity: .verified,
            timings: timings
        )

        struct Passage: Decodable { let startSeconds: Double?; let endSeconds: Double? }
        struct Rendition: Decodable { let passages: [Passage] }
        let decoded = try JSONDecoder().decode(Rendition.self, from: Data(json.utf8))
        #expect(decoded.passages.map(\.startSeconds) == [0.1 + 0.2, 20.25, 65])
        #expect(decoded.passages.map(\.endSeconds) == [2.000_4, 24, 69.875])
    }

    @Test("JSON states the integrity verdict in machine-readable fields", arguments: [
        (TranscriptIntegrity.verified, #"{"status":"verified"}"#),
        (.changed(expectedByteCount: 120, observedByteCount: 135),
         #"{"expectedByteCount":120,"observedByteCount":135,"status":"changed"}"#),
        (.unverified(.noRecord), #"{"reason":"noRecord","status":"unverified"}"#),
        (.unverified(.notRecorded), #"{"reason":"notRecorded","status":"unverified"}"#),
        (.unverified(.interruptedBeforeSealing), #"{"reason":"interruptedBeforeSealing","status":"unverified"}"#),
        (.unverified(.unsupportedAlgorithm("md5")),
         #"{"algorithm":"md5","reason":"unsupportedAlgorithm","status":"unverified"}"#)
    ])
    func jsonIntegrity(integrity: TranscriptIntegrity, expected: String) throws {
        let json = try TranscriptRendition.json(
            of: document,
            session: RenditionFixture.session(),
            displayName: nil,
            integrity: integrity,
            timings: .failure(.transcriptChanged)
        )

        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let verdict = try JSONSerialization.data(withJSONObject: object["integrity"] as Any, options: [.sortedKeys])
        #expect(String(decoding: verdict, as: UTF8.self) == expected)
    }

    @Test("JSON leaves out what was never recorded rather than inventing it")
    func jsonOmitsUnrecordedFacts() throws {
        let legacy = HistorySession(
            directory: RenditionFixture.directory,
            sessionID: nil,
            title: "Réunion — 東京 🚀",
            status: .unrecorded,
            startedAt: nil,
            endedAt: nil,
            sourceNames: [],
            localeIdentifier: nil,
            transcriptURL: SessionArtifactLayout(directory: RenditionFixture.directory).transcriptURL,
            transcript: SessionFileInfo(byteCount: 0, modifiedAt: nil),
            audioRetention: nil,
            audio: nil
        )

        let json = try TranscriptRendition.json(
            of: document,
            session: legacy,
            displayName: nil,
            integrity: legacy.integrity,
            timings: .failure(.timingNotRecorded)
        )

        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["format", "formatVersion", "title", "sources", "integrity", "timings", "passages"])
        #expect(object["sources"] as? [String] == [])
    }

    @Test("JSON states a microphone meeting's capture mode as recorded")
    func jsonCaptureMode() throws {
        let json = try TranscriptRendition.json(
            of: document,
            session: RenditionFixture.session(captureMode: .microphone),
            displayName: nil,
            integrity: .verified,
            timings: .failure(.timingNotRecorded)
        )

        #expect(json.contains(#""captureMode" : "microphone""#))
    }

    // MARK: - Subtitle times

    @Test("Times are rounded to the nearest millisecond, a half away from zero", arguments: [
        (0.0, 0), (-0.0, 0), (0.000_4999, 0), (0.0005, 1), (0.0015, 2), (1.0005, 1_001), (2.0005, 2_001),
        (59.9994, 59_999), (59.9995, 60_000), (3_599.9996, 3_600_000), (12.0, 12_000), (0.1, 100)
    ])
    func millisecondRounding(seconds: Double, milliseconds: Int) {
        #expect(PassageTimingValidation.milliseconds(seconds) == milliseconds)
    }

    @Test("A time that is negative, not a number, infinite or too large has no milliseconds", arguments: [
        -0.001, -1, .nan, .infinity, -.infinity, 1e300, Double.greatestFiniteMagnitude
    ])
    func unusableTimes(seconds: Double) {
        #expect(PassageTimingValidation.milliseconds(seconds) == nil)
    }

    @Test("Subtitle times have at least two hour digits, and as many more as they need", arguments: [
        (0, "00:00:00,000"), (1, "00:00:00,001"), (999, "00:00:00,999"), (1_000, "00:00:01,000"),
        (59_999, "00:00:59,999"), (60_000, "00:01:00,000"), (3_599_999, "00:59:59,999"),
        (3_600_000, "01:00:00,000"), (35_999_999, "09:59:59,999"), (36_000_000, "10:00:00,000"),
        (45_296_789, "12:34:56,789"), (359_999_999, "99:59:59,999"), (360_000_000, "100:00:00,000"),
        (362_439_005, "100:40:39,005"), (3_600_000_000, "1000:00:00,000")
    ])
    func timestamps(milliseconds: Int, expected: String) {
        #expect(TranscriptRendition.timestamp(milliseconds: milliseconds, fractionSeparator: ",") == expected)
        #expect(TranscriptRendition.timestamp(milliseconds: milliseconds, fractionSeparator: ".")
            == expected.replacingOccurrences(of: ",", with: "."))
    }

    @Test("Boundary times reach the file as their rounded milliseconds")
    func boundaryTimesInCues() throws {
        let timing = SessionPassageTiming(sessionID: RenditionFixture.sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: 0, endSeconds: 59.9995),
            PassageTiming(spanIndex: 1, startSeconds: 3_599.9996, endSeconds: 36_000.000_4),
            PassageTiming(spanIndex: 2, startSeconds: 360_000, endSeconds: 362_439.005)
        ])

        let subRip = TranscriptRendition.subRip(try cues(timing))
        let webVTT = TranscriptRendition.webVTT(try cues(timing))

        #expect(subRip.contains("1\n00:00:00,000 --> 00:01:00,000\n"))
        #expect(subRip.contains("2\n01:00:00,000 --> 10:00:00,000\n"))
        #expect(subRip.contains("3\n100:00:00,000 --> 100:40:39,005\n"))
        #expect(webVTT.contains("1\n00:00:00.000 --> 00:01:00.000\n"))
        #expect(webVTT.contains("2\n01:00:00.000 --> 10:00:00.000\n"))
        #expect(webVTT.contains("3\n100:00:00.000 --> 100:40:39.005\n"))
    }

    @Test("Overlapping passages are written as recorded, not trimmed to meet")
    func overlapsAreKept() throws {
        let timing = SessionPassageTiming(sessionID: RenditionFixture.sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: 0, endSeconds: 30),
            PassageTiming(spanIndex: 1, startSeconds: 20.25, endSeconds: 24),
            PassageTiming(spanIndex: 2, startSeconds: 20.25, endSeconds: 21)
        ])

        let subRip = TranscriptRendition.subRip(try cues(timing))

        #expect(subRip.contains("00:00:00,000 --> 00:00:30,000"))
        #expect(subRip.contains("00:00:20,250 --> 00:00:24,000"))
        #expect(subRip.contains("00:00:20,250 --> 00:00:21,000"))
    }

    @Test("Entries recorded out of order are matched to passages by index")
    func entriesArePairedByIndex() throws {
        let shuffled = SessionPassageTiming(sessionID: RenditionFixture.sessionID, spans: [
            RenditionFixture.timing.spans[2], RenditionFixture.timing.spans[0], RenditionFixture.timing.spans[1]
        ])

        expectSameBytes(TranscriptRendition.subRip(try cues(shuffled)), RenditionFixture.subRip)
    }

    // MARK: - Cue text

    @Test("Line breaks become line feeds and blank lines are dropped, and nothing else changes", arguments: [
        ("one\r\ntwo", ["one", "two"]),
        ("one\rtwo", ["one", "two"]),
        ("one\ntwo", ["one", "two"]),
        ("one\n\ntwo", ["one", "two"]),
        ("one\r\n\r\ntwo", ["one", "two"]),
        ("one\r\rtwo", ["one", "two"]),
        ("one\n \t\ntwo", ["one", "two"]),
        ("\n\none\n\n", ["one"]),
        ("  spaced  out  ", ["  spaced  out  "]),
        ("one\u{2028}two", ["one\u{2028}two"]),
        ("", []),
        ("\r\n\n\r", [])
    ])
    func cueLines(text: String, expected: [String]) {
        let lines = TranscriptRendition.cueLines(of: text)

        #expect(lines.count == expected.count)
        for (line, wanted) in zip(lines, expected) {
            #expect(Array(line.utf8) == Array(wanted.utf8))
        }
    }

    @Test("A multiline passage with CRLF and blank lines is one cue in both formats")
    func multilineCue() {
        let text = "First line\r\n\r\nSecond line\rThird line\n\n"

        expectSameBytes(
            TranscriptRendition.subRip([cue(text)]),
            "1\n00:00:00,000 --> 00:00:01,000\nFirst line\nSecond line\nThird line\n\n"
        )
        expectSameBytes(
            TranscriptRendition.webVTT([cue(text)]),
            "WEBVTT\n\n1\n00:00:00.000 --> 00:00:01.000\nFirst line\nSecond line\nThird line\n\n"
        )
    }

    @Test("WebVTT escapes ampersands and angle brackets, which makes a cue-ending arrow impossible")
    func webVTTEscaping() {
        let vtt = TranscriptRendition.webVTT([cue("a --> b & <c> &amp; -->")])

        expectSameBytes(vtt, "WEBVTT\n\n1\n00:00:00.000 --> 00:00:01.000\na --&gt; b &amp; &lt;c&gt; &amp;amp; --&gt;\n\n")
        let cueText = vtt.components(separatedBy: "\n")[4]
        #expect(!cueText.contains("-->"))
        #expect(!cueText.contains("<"))
    }

    @Test("SubRip has no escapes, so its text is verbatim")
    func subRipIsVerbatim() {
        expectSameBytes(
            TranscriptRendition.subRip([cue("a --> b & <c> &amp;")]),
            "1\n00:00:00,000 --> 00:00:01,000\na --> b & <c> &amp;\n\n"
        )
    }

    @Test("Unicode reaches cue text unchanged, scalar for scalar")
    func unicodeIsUnchanged() {
        let text = "cafe\u{301} 東京 🚀 👩‍💻 🇯🇵 👋🏽 שלום مرحبا \u{200F}x"

        let subRip = TranscriptRendition.subRip([cue(text)])
        let webVTT = TranscriptRendition.webVTT([cue(text)])

        expectSameBytes(subRip, "1\n00:00:00,000 --> 00:00:01,000\n" + text + "\n\n")
        expectSameBytes(webVTT, "WEBVTT\n\n1\n00:00:00.000 --> 00:00:01.000\n" + text + "\n\n")
    }

    @Test("A cue with nothing left to show is not written, and the numbering stays consecutive")
    func emptyCuesAreSkipped() {
        let cues = [cue("First", from: 0, to: 1_000), cue("\n \n", from: 1_000, to: 2_000), cue("Second", from: 2_000, to: 3_000)]

        expectSameBytes(
            TranscriptRendition.subRip(cues),
            "1\n00:00:00,000 --> 00:00:01,000\nFirst\n\n2\n00:00:02,000 --> 00:00:03,000\nSecond\n\n"
        )
    }

    @Test("The formats agree with real formatter output")
    func cuesFromTheRealFormatter() throws {
        let markdown = TranscriptFixture.transcript(
            texts: ["Today, we are learning about closures.", "A closure captures values.", "Questions?"],
            includesGap: true
        )
        let document = TranscriptDocument.parse(markdown)
        let timing = SessionPassageTiming(sessionID: RenditionFixture.sessionID, spans: (0..<3).map {
            PassageTiming(spanIndex: $0, startSeconds: Double($0) * 20, endSeconds: Double($0) * 20 + 4)
        })

        let cues = try PassageTimingValidation.cues(
            for: document,
            evidence: .recorded(timing.encoded()),
            session: RenditionFixture.session(),
            integrity: .verified
        ).get()

        expectSameBytes(TranscriptRendition.subRip(cues), """
        1
        00:00:00,000 --> 00:00:04,000
        Today, we are learning about closures.

        2
        00:00:20,000 --> 00:00:24,000
        A closure captures values.

        3
        00:00:40,000 --> 00:00:44,000
        Questions?


        """)
    }
}

@Suite("Passage timing validation")
struct PassageTimingValidationTests {

    private let session = RenditionFixture.session()

    private func validate(
        _ timing: SessionPassageTiming,
        session: HistorySession? = nil,
        integrity: TranscriptIntegrity = .verified,
        spanCount: Int = 3
    ) -> Result<ValidatedPassageTimings, SubtitleUnavailableReason> {
        PassageTimingValidation.validate(timing, for: session ?? self.session, integrity: integrity, spanCount: spanCount)
    }

    private func timing(_ entries: [(Int, Double, Double)], sessionID: UUID = RenditionFixture.sessionID) -> SessionPassageTiming {
        SessionPassageTiming(sessionID: sessionID, spans: entries.map {
            PassageTiming(spanIndex: $0.0, startSeconds: $0.1, endSeconds: $0.2)
        })
    }

    private func reason(_ result: Result<ValidatedPassageTimings, SubtitleUnavailableReason>) -> SubtitleUnavailableReason? {
        if case let .failure(reason) = result { return reason }
        return nil
    }

    @Test("Usable times pass, each with its rounded milliseconds")
    func usableTimesPass() throws {
        let validated = try validate(RenditionFixture.timing).get()

        #expect(validated.passages.map(\.spanIndex) == [0, 1, 2])
        #expect(validated.passages.map(\.startMilliseconds) == [0, 20_250, 65_000])
        #expect(validated.passages.map(\.endMilliseconds) == [2_500, 24_000, 69_875])
        #expect(validated.passages.map(\.startSeconds) == [0, 20.25, 65])
    }

    @Test("Equal starts are allowed: starts need only never go backwards")
    func equalStartsPass() {
        #expect(reason(validate(timing([(0, 5, 6), (1, 5, 7), (2, 5, 5.5)]))) == nil)
    }

    @Test("Evidence that is missing, unreadable, damaged or newer is refused for what it is", arguments: [
        (PassageTimingEvidence.absent, SubtitleUnavailableReason.timingNotRecorded),
        (.unreadable, .timingUnreadable),
        (.recorded(Data()), .timingDamaged),
        (.recorded(Data("not json".utf8)), .timingDamaged),
        (.recorded(Data(#"{"schemaVersion": 1, "sessionID": "nope", "spans": []}"#.utf8)), .timingDamaged),
        (.recorded(Data(#"{"schemaVersion": 2}"#.utf8)), .timingFromNewerVersion(2)),
        (.recorded(Data(#"{"schemaVersion": 7, "spans": "anything"}"#.utf8)), .timingFromNewerVersion(7))
    ])
    func evidenceIsChecked(evidence: PassageTimingEvidence, expected: SubtitleUnavailableReason) {
        let result = PassageTimingValidation.validate(evidence, for: session, integrity: .verified, spanCount: 3)

        #expect(reason(result) == expected)
    }

    @Test("A meeting still open is refused before anything is read")
    func openMeetingIsRefused() throws {
        let result = PassageTimingValidation.validate(
            .recorded(try RenditionFixture.timing.encoded()),
            for: RenditionFixture.session(status: .inProgress),
            integrity: .verified,
            spanCount: 3
        )

        #expect(reason(result) == .meetingStillOpen)
    }

    @Test("A transcript that changed, or cannot be verified, is refused however good the times are", arguments: [
        (TranscriptIntegrity.changed(expectedByteCount: 10, observedByteCount: 12), SubtitleUnavailableReason.transcriptChanged),
        (.unverified(.noRecord), .transcriptUnverified(.noRecord)),
        (.unverified(.notRecorded), .transcriptUnverified(.notRecorded)),
        (.unverified(.stillOpen), .transcriptUnverified(.stillOpen)),
        (.unverified(.interruptedBeforeSealing), .transcriptUnverified(.interruptedBeforeSealing)),
        (.unverified(.unsupportedAlgorithm("md5")), .transcriptUnverified(.unsupportedAlgorithm("md5")))
    ])
    func integrityIsRequired(integrity: TranscriptIntegrity, expected: SubtitleUnavailableReason) {
        #expect(reason(validate(RenditionFixture.timing, integrity: integrity)) == expected)
    }

    @Test("Times recorded for another meeting, or for a meeting with no identity, are refused")
    func identityMustMatch() {
        #expect(reason(validate(timing([(0, 0, 1), (1, 2, 3), (2, 4, 5)], sessionID: UUID()))) == .timingForAnotherMeeting)
        #expect(reason(validate(RenditionFixture.timing, session: RenditionFixture.session(sessionID: nil)))
            == .timingForAnotherMeeting)
    }

    @Test("A record that times a different number of passages is refused", arguments: [0, 2, 4])
    func countMustMatch(recorded: Int) {
        let entries = (0..<recorded).map { ($0, Double($0), Double($0) + 0.5) }

        #expect(reason(validate(timing(entries))) == .passageCountMismatch(recorded: recorded, inTranscript: 3))
    }

    @Test("A passage timed twice is refused")
    func duplicateIndexIsRefused() {
        #expect(reason(validate(timing([(0, 0, 1), (0, 2, 3), (2, 4, 5)]))) == .duplicatePassageTiming(spanIndex: 0))
    }

    @Test("A passage left untimed is refused, however the count was made up", arguments: [
        [(0, 0.0, 1.0), (1, 2.0, 3.0), (3, 4.0, 5.0)],
        [(-1, 0.0, 1.0), (0, 2.0, 3.0), (1, 4.0, 5.0)]
    ])
    func missingIndexIsRefused(entries: [(Int, Double, Double)]) {
        #expect(reason(validate(timing(entries))) == .missingPassageTiming(spanIndex: 2))
    }

    @Test("A transcript with no passages has nothing to time")
    func noPassagesIsRefused() {
        #expect(reason(validate(timing([]), spanCount: 0)) == .noPassages)
    }

    @Test("A time that is negative, not a number, infinite or too large is refused", arguments: [
        (-0.001, 1.0), (-5.0, -4.0), (Double.nan, 1.0), (0.0, .nan), (.infinity, .infinity), (0.0, .infinity),
        (-.infinity, 1.0), (0.0, 1e300)
    ])
    func invalidTimesAreRefused(start: Double, end: Double) {
        let result = validate(timing([(0, 0, 1), (1, start, end), (2, 4, 5)]))

        #expect(reason(result) == .invalidPassageTime(spanIndex: 1))
    }

    @Test("A negative time read from the file is refused like any other")
    func negativeTimeFromBytes() {
        let bytes = Data("""
        {"schemaVersion": 1, "sessionID": "\(RenditionFixture.sessionID.uuidString)", "spans": [
          {"spanIndex": 0, "startSeconds": 0, "endSeconds": 1},
          {"spanIndex": 1, "startSeconds": -2, "endSeconds": 3},
          {"spanIndex": 2, "startSeconds": 4, "endSeconds": 5}
        ]}
        """.utf8)

        let result = PassageTimingValidation.validate(.recorded(bytes), for: session, integrity: .verified, spanCount: 3)

        #expect(reason(result) == .invalidPassageTime(spanIndex: 1))
    }

    @Test("A passage whose end is not later than its start, to the millisecond, is refused", arguments: [
        (5.0, 5.0), (5.0, 4.0), (5.0, 5.000_4), (59.9995, 60.0), (3_599.9996, 3_600.0001)
    ])
    func passageWithoutDurationIsRefused(start: Double, end: Double) {
        let result = validate(timing([(0, 0, 1), (1, start, end), (2, 3_700, 3_701)]))

        #expect(reason(result) == .passageWithoutDuration(spanIndex: 1))
    }

    @Test("A start earlier than the one before is refused, even where rounding would hide it", arguments: [
        (10.0, 9.0), (10.0, 9.999_9), (1.000_1, 1.0)
    ])
    func decreasingStartsAreRefused(previous: Double, next: Double) {
        let result = validate(timing([(0, 0, 0.5), (1, previous, previous + 1), (2, next, next + 1)]))

        #expect(reason(result) == .passagesOutOfOrder(spanIndex: 2))
    }

    @Test("Every reason explains itself without naming a path or a passage's words")
    func explanations() {
        let reasons: [SubtitleUnavailableReason] = [
            .meetingStillOpen, .timingNotRecorded, .timingUnreadable, .timingDamaged, .timingFromNewerVersion(2),
            .timingForAnotherMeeting, .transcriptChanged, .transcriptUnverified(.notRecorded), .transcriptUnreadable,
            .passageCountMismatch(recorded: 1, inTranscript: 3), .duplicatePassageTiming(spanIndex: 4),
            .missingPassageTiming(spanIndex: 4), .noPassages, .invalidPassageTime(spanIndex: 4),
            .passageWithoutDuration(spanIndex: 4), .passagesOutOfOrder(spanIndex: 4)
        ]

        #expect(Set(reasons.map(\.code)).count == reasons.count)
        for reason in reasons {
            #expect(!reason.explanation.isEmpty)
            #expect(!reason.explanation.contains("/"))
            #expect(reason.explanation.hasSuffix("."))
        }
        #expect(SubtitleUnavailableReason.passageCountMismatch(recorded: 1, inTranscript: 3).explanation
            == "Times were recorded for 1 passage, and the transcript has 3 passages, so the two cannot be matched up.")
    }
}
