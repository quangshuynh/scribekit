//
//  PassageCopyTests.swift
//  ScribeKitTests
//

import Testing
@testable import ScribeKit

/// Copying a passage from the transcript preview hands over the recognised
/// words exactly as the transcript has them.
@Suite("Passage copying")
struct PassageCopyTests {

    @Test("A copied passage is its words verbatim, optionally after its time")
    func copiedPassage() {
        let span = TranscriptSpan(index: 0, clock: "10:42:13 AM", heading: nil, text: "Ship it — *Friday* <ok>\nline two")
        #expect(HistoryModel.copiedText(of: span, includingTime: false) == "Ship it — *Friday* <ok>\nline two")
        #expect(HistoryModel.copiedText(of: span, includingTime: true)
                == "10:42:13 AM — Ship it — *Friday* <ok>\nline two")
    }
}
