//
//  SessionPassageTimingTests.swift
//  ScribeKitTests
//

import Foundation
import Testing
@testable import ScribeKit

@Suite("Session passage timing")
struct SessionPassageTimingTests {

    private let sessionID = UUID(uuidString: "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E")!

    @Test("A record encodes to sorted, deterministic JSON")
    func encodingIsDeterministic() throws {
        let timing = SessionPassageTiming(sessionID: sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: 0.48, endSeconds: 3.12),
            PassageTiming(spanIndex: 1, startSeconds: 12, endSeconds: 14.5)
        ])

        let encoded = try timing.encoded()

        #expect(String(decoding: encoded, as: UTF8.self) == """
        {
          "schemaVersion" : 1,
          "sessionID" : "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E",
          "spans" : [
            {
              "endSeconds" : 3.12,
              "spanIndex" : 0,
              "startSeconds" : 0.48
            },
            {
              "endSeconds" : 14.5,
              "spanIndex" : 1,
              "startSeconds" : 12
            }
          ]
        }
        """)
        #expect(try timing.encoded() == encoded)
    }

    @Test("Times survive the file exactly as they were recorded")
    func timesRoundTripExactly() throws {
        let times: [Double] = [0, 0.1 + 0.2, 59.9995, 3599.9996, 1e-7, 123_456.789_012_345, 360_000.25]
        let timing = SessionPassageTiming(sessionID: sessionID, spans: times.enumerated().map { index, time in
            PassageTiming(spanIndex: index, startSeconds: time, endSeconds: time.nextUp)
        })

        let decoded = try SessionPassageTiming.decoded(from: timing.encoded())

        #expect(decoded == timing)
        #expect(decoded.spans.map(\.startSeconds) == times)
        #expect(decoded.spans.map(\.endSeconds) == times.map(\.nextUp))
    }

    @Test("A record from a newer version is refused by its version alone, whatever else it holds")
    func newerVersionIsRefused() {
        let newer = Data(#"{"schemaVersion": 2, "passages": "an entirely different layout"}"#.utf8)

        #expect(throws: SessionPassageTimingError.unsupportedSchemaVersion(2)) {
            try SessionPassageTiming.decoded(from: newer)
        }
    }

    @Test("Bytes that are not a readable record are refused as malformed", arguments: [
        "",
        "not json",
        "{",
        "[]",
        #"{"sessionID": "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E", "spans": []}"#,
        #"{"schemaVersion": "1", "sessionID": "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E", "spans": []}"#,
        #"{"schemaVersion": 1, "sessionID": "not-a-uuid", "spans": []}"#,
        #"{"schemaVersion": 1, "sessionID": "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E"}"#,
        #"{"schemaVersion": 1, "sessionID": "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E", "spans": [{"spanIndex": 0}]}"#,
        #"{"schemaVersion": 1, "sessionID": "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E", "spans": [{"spanIndex": 0, "startSeconds": "0", "endSeconds": 1}]}"#,
        #"{"schemaVersion": 1, "sessionID": "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E", "spans": [{"spanIndex": 0, "startSeconds": 1e400, "endSeconds": 1}]}"#
    ])
    func malformedBytesAreRefused(text: String) {
        #expect(throws: SessionPassageTimingError.malformed) {
            try SessionPassageTiming.decoded(from: Data(text.utf8))
        }
    }

    @Test("A time that is not a finite number has no JSON form, so the record is not encoded", arguments: [
        Double.nan, .infinity, -.infinity
    ])
    func nonFiniteTimesAreNotEncoded(time: Double) {
        let timing = SessionPassageTiming(sessionID: sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: 0, endSeconds: time)
        ])

        #expect(throws: SessionPassageTimingError.malformed) { try timing.encoded() }
    }

    @Test("The system store writes the sidecar inside the metadata directory, creating it, and nothing else")
    func systemStoreWritesTheSidecar() throws {
        let root = URL.temporaryDirectory.appending(
            path: "scribekit-timing-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = SessionArtifactLayout(directory: root.appending(path: "meeting", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: layout.directory, withIntermediateDirectories: true)
        let timing = SessionPassageTiming(sessionID: sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: 1.5, endSeconds: 2.25)
        ])

        try FileManagerSessionPassageTimingStore().writeTiming(timing, to: layout)

        #expect(layout.timingURL.lastPathComponent == "timing.json")
        #expect(layout.timingURL.deletingLastPathComponent().standardizedFileURL
            == layout.metadataDirectory.standardizedFileURL)
        #expect(try Data(contentsOf: layout.timingURL) == timing.encoded())
        #expect(try FileManager.default.contentsOfDirectory(atPath: layout.metadataDirectory.path(percentEncoded: false))
            == ["timing.json"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: layout.directory.path(percentEncoded: false))
            == [".scribekit"])
    }

    @Test("The system store writes nothing for a record with no JSON form")
    func systemStoreRefusesNonFiniteTimes() throws {
        let root = URL.temporaryDirectory.appending(
            path: "scribekit-timing-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = SessionArtifactLayout(directory: root)
        let timing = SessionPassageTiming(sessionID: sessionID, spans: [
            PassageTiming(spanIndex: 0, startSeconds: .nan, endSeconds: 1)
        ])

        #expect(throws: SessionPassageTimingError.malformed) {
            try FileManagerSessionPassageTimingStore().writeTiming(timing, to: layout)
        }
        #expect(!FileManager.default.fileExists(atPath: layout.timingURL.path(percentEncoded: false)))
    }
}
