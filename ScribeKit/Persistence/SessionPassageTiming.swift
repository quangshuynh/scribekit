//
//  SessionPassageTiming.swift
//  ScribeKit
//

import Foundation

/// A reason passage timing could not be written or read.
nonisolated enum SessionPassageTimingError: Error, Equatable, Sendable {
    /// The sidecar is there but is not a record this build can interpret.
    case malformed

    /// The sidecar announces a schema version this build does not know.
    case unsupportedSchemaVersion(Int)

    /// The sidecar could not be written.
    case writeFailed
}

/// When one written passage began and ended, as the recogniser reported it.
///
/// Both times are seconds of captured audio from the meeting's first captured
/// frame — the timeline the retained recording starts on, so offset *t* is
/// second *t* of the recording however often the meeting was paused. They are
/// the segment's own offsets, copied as they were reported: never rounded,
/// never derived from the transcript's wall-clock times, and never adjusted
/// to make one passage meet the next.
nonisolated struct PassageTiming: Codable, Equatable, Sendable {

    /// The span's position in the transcript, counting finalised spans from
    /// zero — the same index ``TranscriptSpan/index`` carries.
    let spanIndex: Int

    /// Seconds of captured audio from the first captured frame to the start
    /// of the span.
    let startSeconds: Double

    /// Seconds of captured audio from the first captured frame to the end of
    /// the span.
    let endSeconds: Double

    /// Creates a timing.
    ///
    /// - Parameters:
    ///   - spanIndex: The span's position in the transcript.
    ///   - startSeconds: Where the span starts in the captured audio.
    ///   - endSeconds: Where the span ends in the captured audio.
    init(spanIndex: Int, startSeconds: Double, endSeconds: Double) {
        self.spanIndex = spanIndex
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

/// When each passage of a meeting was spoken, kept beside the transcript in
/// `.scribekit/timing.json`.
///
/// The transcript states a wall-clock time to the second above every passage,
/// and states no end at all. That is a rendering of a moment for a reader, not
/// a position in the audio, and a subtitle built from it would claim a
/// precision nothing measured. This record keeps what was measured instead:
/// each passage's start and end on the captured-media timeline, exactly as the
/// recogniser reported them.
///
/// It is source material, like `review.json`: what the meeting observed, not
/// anything the user decided. It is written once, when the meeting closes,
/// and never rewritten — reading a meeting back, exporting it or failing to
/// use the record leaves it byte-identical.
///
/// It duplicates nothing. A passage is named by its index and the words stay
/// in `transcript.md`, so the record holds no transcript text, and losing it
/// costs the passage times and nothing else: a session without one behaves
/// exactly like every session recorded before this file existed.
///
/// The record is versioned from its first release, and ``schemaVersion`` is
/// read on its own before anything else is interpreted, so a file written by a
/// later ScribeKit is refused rather than misread as this one.
nonisolated struct SessionPassageTiming: Codable, Equatable, Sendable {

    /// The schema version this build writes and is able to read.
    static let currentSchemaVersion = 1

    /// The version of the record's layout.
    let schemaVersion: Int

    /// The session's stable identity, matching ``MeetingSession/id`` and the
    /// identity `session.json` carries.
    ///
    /// Checked before the record is used, so timings found in one meeting's
    /// folder are never applied to another meeting's passages.
    let sessionID: UUID

    /// One entry per span written to the transcript, in the order they were
    /// written, which is span order.
    let spans: [PassageTiming]

    /// Creates a record.
    ///
    /// - Parameters:
    ///   - schemaVersion: The layout version. Defaults to
    ///     ``currentSchemaVersion``; a test passes another to prove an unknown
    ///     version is refused.
    ///   - sessionID: The session's stable identity.
    ///   - spans: One entry per written span, in span order.
    init(
        schemaVersion: Int = SessionPassageTiming.currentSchemaVersion,
        sessionID: UUID,
        spans: [PassageTiming]
    ) {
        self.schemaVersion = schemaVersion
        self.sessionID = sessionID
        self.spans = spans
    }
}

// MARK: - Encoding

nonisolated extension SessionPassageTiming {

    /// Only the version, read before anything else is interpreted.
    private struct SchemaProbe: Decodable {
        let schemaVersion: Int
    }

    /// The encoder used for every timing sidecar ScribeKit writes.
    ///
    /// Sorted keys, so the same record always produces the same bytes. A
    /// `Double` is written in the shortest form that reads back as the same
    /// value, so a time survives the file exactly as it was recorded.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Renders the record as the bytes of `timing.json`.
    ///
    /// - Returns: UTF-8 JSON.
    /// - Throws: ``SessionPassageTimingError/malformed`` when the record
    ///   cannot be encoded — a time that is not a finite number has no JSON
    ///   form, so such a record is not written rather than written wrongly.
    func encoded() throws -> Data {
        do {
            return try Self.encoder.encode(self)
        } catch {
            throw SessionPassageTimingError.malformed
        }
    }

    /// Reads a sidecar, refusing anything this build cannot interpret.
    ///
    /// Decoding says nothing about whether the times are usable: that depends
    /// on the transcript they are applied to, and is decided where they are
    /// applied.
    ///
    /// - Parameter data: The contents of `timing.json`.
    /// - Returns: The decoded record.
    /// - Throws: ``SessionPassageTimingError/malformed`` when the bytes are
    ///   not a readable record, or
    ///   ``SessionPassageTimingError/unsupportedSchemaVersion(_:)`` when they
    ///   announce a version this build does not know.
    static func decoded(from data: Data) throws -> SessionPassageTiming {
        let decoder = JSONDecoder()
        guard let probe = try? decoder.decode(SchemaProbe.self, from: data) else {
            throw SessionPassageTimingError.malformed
        }
        guard probe.schemaVersion == currentSchemaVersion else {
            throw SessionPassageTimingError.unsupportedSchemaVersion(probe.schemaVersion)
        }
        guard let timing = try? decoder.decode(SessionPassageTiming.self, from: data) else {
            throw SessionPassageTimingError.malformed
        }
        return timing
    }
}

/// Writes the passage-timing sidecar beside a transcript.
///
/// A boundary of its own, like ``SessionReviewStoring``, narrow enough that the
/// production implementation has no logic and a double can fail on demand.
/// It writes and never reads: whoever uses the times reads them through its
/// own read-only boundary.
nonisolated protocol SessionPassageTimingStoring: Sendable {

    /// Writes a session's passage timing.
    ///
    /// - Parameters:
    ///   - timing: When each written span began and ended.
    ///   - layout: Where the session's artifacts live.
    /// - Throws: ``SessionPassageTimingError/writeFailed`` when the sidecar
    ///   could not be written, or ``SessionPassageTimingError/malformed`` when
    ///   the record has no JSON form. Nothing else in the session directory is
    ///   touched.
    func writeTiming(_ timing: SessionPassageTiming, to layout: SessionArtifactLayout) throws
}

/// The passage-timing sidecar as `FileManager` writes it.
nonisolated struct FileManagerSessionPassageTimingStore: SessionPassageTimingStoring {

    /// Creates the system-backed store.
    init() {}

    func writeTiming(_ timing: SessionPassageTiming, to layout: SessionArtifactLayout) throws {
        let data = try timing.encoded()
        do {
            try FileManager.default.createDirectory(
                at: layout.metadataDirectory,
                withIntermediateDirectories: true
            )
            try data.write(to: layout.timingURL, options: [.atomic])
        } catch {
            throw SessionPassageTimingError.writeFailed
        }
    }
}
