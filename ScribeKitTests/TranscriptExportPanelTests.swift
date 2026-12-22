//
//  TranscriptExportPanelTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

@Suite("Export panel choices")
struct TranscriptExportPanelTests {

    private func request(
        _ initialFormat: TranscriptExportFormat = .markdown,
        subtitles: SubtitleAvailability
    ) -> TranscriptExportRequest {
        TranscriptExportRequest(
            suggestedName: "2026-08-29-standup.md",
            message: "Message",
            initialFormat: initialFormat,
            subtitles: subtitles
        )
    }

    @Test("Every format is offered when the recorded times fit, with nothing to explain")
    func everythingOffered() {
        let offered = request(subtitles: .available)

        #expect(TranscriptExportFormat.allCases.allSatisfy(offered.offers))
        #expect(offered.subtitlesNote == nil)
        #expect(offered.initialFormat == .markdown)
    }

    @Test("Without usable times the subtitle formats are dimmed, and the note gives the reason")
    func subtitlesDimmed() {
        let reasons: [SubtitleUnavailableReason] = [
            .timingNotRecorded,
            .timingDamaged,
            .timingFromNewerVersion(2),
            .transcriptChanged,
            .passageCountMismatch(recorded: 3, inTranscript: 2)
        ]
        for reason in reasons {
            let offered = request(subtitles: .unavailable(reason))

            #expect(offered.offers(.markdown) && offered.offers(.plainText) && offered.offers(.json))
            #expect(!offered.offers(.subRip) && !offered.offers(.webVTT))
            #expect(offered.subtitlesNote?.contains(reason.explanation) == true)
            #expect(offered.subtitlesNote?.hasSuffix("A JSON export leaves the passage times out.") == true)
        }
    }

    @Test("A subtitle format is never chosen for the user when it cannot be made")
    func unavailableInitialFormatFallsBack() {
        #expect(request(.subRip, subtitles: .unavailable(.timingNotRecorded)).initialFormat == .markdown)
        #expect(request(.webVTT, subtitles: .available).initialFormat == .webVTT)
        #expect(request(.json, subtitles: .unavailable(.timingNotRecorded)).initialFormat == .json)
    }

    @Test("Choosing a format replaces only an export extension, so a dotted meeting name survives")
    func namesFollowTheFormat() {
        #expect(TranscriptExportFormatChooser.name("standup.md", as: .json) == "standup.json")
        #expect(TranscriptExportFormatChooser.name("standup.JSON", as: .plainText) == "standup.txt")
        #expect(TranscriptExportFormatChooser.name("2026-08-29 10.30 Standup.srt", as: .webVTT)
            == "2026-08-29 10.30 Standup.vtt")
        #expect(TranscriptExportFormatChooser.name("2026-08-29 10.30 Standup", as: .subRip)
            == "2026-08-29 10.30 Standup.srt")
        #expect(TranscriptExportFormatChooser.name("Café — 東京.md", as: .markdown) == "Café — 東京.md")
        #expect(TranscriptExportFormatChooser.name("", as: .json) == "")
    }
}
