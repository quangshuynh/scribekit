//
//  DerivedSessionModel.swift
//  ScribeKit
//

import Foundation

/// Owns one meeting's user-derived state while its detail pane is on screen:
/// the notes being typed and which review candidates have been dealt with.
///
/// Everything the user changes here is written to `.scribekit/derived.json`
/// and nowhere else. The transcript, the recording, the session record and the
/// review sidecar are read-only source material, and this model has no way to
/// reach them — its only collaborator is ``DerivedSessionService``.
///
/// Two save models, deliberately different, because the two actions are
/// different. Marking a passage reviewed is a discrete decision and is written
/// as it is made. Notes are typed, so they are held in memory and written when
/// the user asks, which keeps a keystroke from being a disk write and keeps
/// "saved" a claim ScribeKit only makes after a write succeeded.
@MainActor
@Observable
final class DerivedSessionModel {

    /// Whether this meeting's derived state can be read and written.
    enum State: Equatable {
        /// No meeting is selected.
        case idle

        /// The sidecar is being read.
        case loading

        /// The sidecar was read, or there is none, and the user can write.
        case ready

        /// Something is at the sidecar's location that this build must not
        /// overwrite: damaged bytes, a newer schema, or another meeting's
        /// state. Reading and writing are both refused, and the file is left
        /// exactly as it is.
        case refused(message: String)

        /// The meeting has no recorded identity, so there is nothing to
        /// attach derived state to.
        case unsupported(message: String)
    }

    /// Where the meeting's derived state stands.
    private(set) var state: State = .idle

    /// The notes as the user is typing them, bound to the editor.
    ///
    /// Held verbatim. ScribeKit does not render, reflow, trim or generate any
    /// of it, and nothing writes into it but the user.
    var notesDraft = ""

    /// Whether a write is under way.
    private(set) var isSaving = false

    /// Why the last write did not happen, when it did not.
    private(set) var failureMessage: String?

    /// The state as it is actually on disk, or `nil` when there is no sidecar.
    private(set) var saved: DerivedSessionState?

    private let service: DerivedSessionService
    /// Writes take turns, so that one started while another is still on its
    /// way to the disk starts from what that one wrote.
    private let writeTurns = SerialTurns()
    private var directory: URL?
    private var destination: URL?
    /// The identity of the meeting whose state is loaded, or `nil` when
    /// none is.
    private(set) var sessionID: UUID?

    /// Creates the model.
    ///
    /// - Parameter service: Reads and writes the derived sidecar. The default
    ///   reaches the real filesystem; tests substitute one built on a store
    ///   double.
    init(service: DerivedSessionService = DerivedSessionService()) {
        self.service = service
    }

    /// Whether the editor and the review marks accept input.
    var isEditable: Bool { state == .ready }

    /// Whether the notes in the editor differ from the notes on disk.
    var hasUnsavedNotes: Bool { notesDraft != (saved?.notes ?? "") }

    /// One sentence describing where the notes stand, honest about what has
    /// actually reached the disk.
    var statusDescription: String {
        if let failureMessage { return failureMessage }
        if isSaving { return "Saving…" }
        if hasUnsavedNotes { return "Unsaved changes." }
        if let updatedAt = saved?.updatedAt {
            return "Saved \(updatedAt.formatted(date: .abbreviated, time: .shortened))."
        }
        return "No notes yet."
    }

    /// Forgets whatever meeting was selected.
    func clear() {
        directory = nil
        destination = nil
        sessionID = nil
        saved = nil
        notesDraft = ""
        failureMessage = nil
        labelWriteFailure = nil
        isSaving = false
        state = .idle
    }

    /// Reads the derived state of one meeting.
    ///
    /// Unsaved notes are not carried across a selection change: choosing
    /// another meeting reloads the editor from disk, so what it shows is
    /// always what was actually written.
    ///
    /// Re-reading the same meeting is not that. History rebuilds its listing
    /// for reasons the user did not ask for — returning to the tab, a meeting
    /// finishing elsewhere — and text typed into the editor survives one,
    /// because losing it would be data loss without an action to blame it on.
    /// It is carried only when the sidecar on disk is still the version the
    /// editor was working from; a file that changed underneath is shown as it
    /// now is rather than being silently outranked by a draft.
    ///
    /// - Parameters:
    ///   - session: The meeting whose detail pane is open.
    ///   - destination: The save folder it sits in, for sandbox access.
    func load(_ session: HistorySession, destination: URL?) async {
        let previousSessionID = sessionID
        let previousRevision = saved?.revision
        let carriedDraft = session.sessionID != nil
            && session.sessionID == previousSessionID
            && hasUnsavedNotes
            ? notesDraft
            : nil

        clear()
        directory = session.directory
        self.destination = destination

        guard let id = session.sessionID else {
            state = .unsupported(
                message: "This meeting has no ScribeKit session record, so there is no identity to attach "
                    + "notes or review marks to. Its transcript is unaffected."
            )
            return
        }
        sessionID = id
        state = .loading

        do {
            let loaded = try await service.load(sessionID: id, in: session.directory, destination: destination)
            saved = loaded
            if let carriedDraft, loaded?.revision == previousRevision {
                notesDraft = carriedDraft
            } else {
                notesDraft = loaded?.notes ?? ""
            }
            state = .ready
        } catch {
            state = .refused(message: Self.message(for: error))
        }
    }

    /// Writes the notes in the editor.
    ///
    /// The reviewed marks already on disk are carried through unchanged, so
    /// saving notes never revises a decision the user made about a passage.
    func saveNotes() async {
        await writeReportingFailure { $0.settingNotes(notesDraft) }
    }

    /// Names the meeting, or removes the name it was given.
    ///
    /// Only `derived.json` is written. The recorded title in `session.json`,
    /// the transcript's heading and the folder name stay as they are. The
    /// notes already on disk and the reviewed marks are carried through, and
    /// a draft in the editor stays a draft.
    ///
    /// A failure is not reported under the notes editor, which is about the
    /// notes: it is kept in ``labelFailureMessage`` for whoever asked.
    ///
    /// - Parameter name: The new name, or `nil` (or only whitespace) to show
    ///   the recorded title again.
    /// - Returns: Whether the name on disk is now the one asked for.
    @discardableResult
    func setDisplayName(_ name: String?) async -> Bool {
        let wanted = name.flatMap(DerivedSessionState.normalizedDisplayName)
        return await writeLabel(unchanged: { wanted == saved?.displayName }) { $0.settingDisplayName(wanted) }
    }

    /// Pins the meeting to the top of History, or unpins it.
    ///
    /// Written as a name is: `derived.json` only, everything else in it
    /// carried through.
    ///
    /// - Parameter pinned: Whether the meeting is pinned.
    /// - Returns: Whether the pin on disk is now the one asked for.
    @discardableResult
    func setPinned(_ pinned: Bool) async -> Bool {
        await writeLabel(unchanged: { pinned == isPinned }) { $0.settingPinned(pinned) }
    }

    /// The name the user gave the meeting, as last saved.
    var displayName: String? { saved?.displayName }

    /// Whether the meeting is pinned, as last saved.
    var isPinned: Bool { saved?.isPinned ?? false }

    /// Why a name or pin cannot be written, for an alert: the refusal that
    /// disabled this meeting's derived state, or the failure of the write
    /// that was just tried.
    var labelFailureMessage: String {
        switch state {
        case let .refused(message), let .unsupported(message):
            message
        case .idle, .loading:
            "This meeting's notes are still being read. Nothing was changed — try again in a moment."
        case .ready:
            labelWriteFailure ?? Self.labelWriteFailedMessage
        }
    }

    /// A separate editor sharing this one's service, for changing a meeting
    /// other than the one this model has loaded without disturbing it.
    ///
    /// - Returns: An empty model.
    func detachedEditor() -> DerivedSessionModel {
        DerivedSessionModel(service: service)
    }

    /// Records the user's disposition for one review candidate, writing it
    /// immediately.
    ///
    /// Notes being typed are not written by this: the notes already on disk
    /// are carried through, and unsaved text stays unsaved until the user
    /// saves it.
    ///
    /// - Parameters:
    ///   - reviewed: Whether the passage has been dealt with.
    ///   - spanIndex: The candidate's span index, as `review.json` numbers it.
    func setReviewed(_ reviewed: Bool, spanIndex: Int) async {
        let current = saved?.reviewedSpanIndexes ?? []
        var indexes = Set(current)
        if reviewed { indexes.insert(spanIndex) } else { indexes.remove(spanIndex) }
        guard Set(current) != indexes else { return }
        await writeReportingFailure { $0.settingReviewed(reviewed, spanIndex: spanIndex) }
    }

    /// Whether the user has marked one candidate as dealt with.
    ///
    /// A mark whose span index no longer names a candidate resolves to
    /// nothing: it is never shown against another passage, and it stays in the
    /// file rather than being quietly discarded.
    ///
    /// - Parameter spanIndex: The candidate's span index.
    /// - Returns: Whether it is marked reviewed.
    func isReviewed(spanIndex: Int) -> Bool {
        saved?.isReviewed(spanIndex: spanIndex) ?? false
    }

    /// How many of a meeting's candidates the user has dealt with.
    ///
    /// - Parameter spanIndexes: The span indexes the meeting actually has
    ///   candidates for.
    /// - Returns: How many of them are marked reviewed.
    func reviewedCount(among spanIndexes: [Int]) -> Int {
        spanIndexes.count { isReviewed(spanIndex: $0) }
    }

    /// What became of one write.
    private enum WriteOutcome {
        /// It reached the disk, and ``saved`` is what was written.
        case written

        /// Nothing was tried: this meeting's derived state is not editable.
        case notEditable

        /// It was tried and refused or failed; nothing was written.
        case failed(Error)
    }

    /// Writes notes or a mark, saying under the editor if it failed.
    ///
    /// Waits for any write already under way, and writes nothing if the
    /// editor has moved to another meeting in the meantime.
    ///
    /// - Parameter change: What this write changes.
    private func writeReportingFailure(_ change: (DerivedSessionState) -> DerivedSessionState) async {
        guard state == .ready, let meeting = sessionID else { return }
        await writeTurns.run {
            guard state == .ready, sessionID == meeting else { return }
            failureMessage = nil
            if case let .failed(error) = await write(change) {
                failureMessage = Self.message(for: error)
            }
        }
    }

    /// Writes a name or a pin, keeping a failure for the caller to report.
    ///
    /// Waits for any write already under way, then judges whether there is
    /// anything to write against what that write left on disk.
    ///
    /// - Parameters:
    ///   - unchanged: Whether the state on disk already says what was asked,
    ///     so there is nothing to write; asked once the write's turn comes.
    ///   - change: What this write changes.
    /// - Returns: Whether the state on disk now says what was asked.
    private func writeLabel(
        unchanged: () -> Bool,
        _ change: (DerivedSessionState) -> DerivedSessionState
    ) async -> Bool {
        labelWriteFailure = nil
        guard state == .ready, let meeting = sessionID else { return false }
        return await writeTurns.run {
            guard state == .ready, sessionID == meeting else { return false }
            guard !unchanged() else { return true }
            switch await write(change) {
            case .written:
                return true
            case .notEditable:
                return false
            case let .failed(error):
                labelWriteFailure = (error as? DerivedSessionError) == .writeFailed
                    ? Self.labelWriteFailedMessage
                    : Self.message(for: error)
                return false
            }
        }
    }

    /// Writes one version of the derived state and adopts it only if the write
    /// succeeded.
    ///
    /// A failure leaves ``saved`` alone and ``notesDraft`` untouched, so the
    /// screen keeps showing what the user typed and never claims a write that
    /// did not happen.
    ///
    /// Every write starts from the state last saved — or an empty one for a
    /// meeting with no sidecar yet — and changes only what it is for, so
    /// saving notes keeps the meeting's name, pin and marks, and naming it
    /// keeps the notes on disk rather than a draft. Callers hold a turn of
    /// ``writeTurns``, so no other write of this model's is under way.
    ///
    /// A write that reaches the disk after the editor has moved to another
    /// meeting is not adopted: what is on screen belongs to the meeting
    /// shown.
    ///
    /// - Parameter change: What this write changes.
    /// - Returns: What became of the write.
    private func write(_ change: (DerivedSessionState) -> DerivedSessionState) async -> WriteOutcome {
        guard state == .ready, let directory, let sessionID else { return .notEditable }
        isSaving = true
        defer { isSaving = false }

        let base = saved ?? DerivedSessionState(sessionID: sessionID)
        do {
            let written = try await service.save(
                change(base),
                in: directory,
                destination: destination,
                expectedRevision: saved?.revision
            )
            if self.sessionID == sessionID, self.directory == directory {
                saved = written
            }
            return .written
        } catch {
            return .failed(error)
        }
    }

    /// Why the last name or pin was not written, when it was tried and
    /// failed.
    private var labelWriteFailure: String? = nil

    /// What a failed name or pin write says: the notes' own message speaks
    /// of the text in the editor, which a rename did not touch.
    private static let labelWriteFailedMessage =
        "ScribeKit could not save this change. The transcript, recording, session record and notes "
        + "were not touched."

    /// Converts an error into a message for the screen.
    ///
    /// - Parameter error: What the service reported.
    /// - Returns: A user-facing description; raw OS codes are never the whole
    ///   explanation.
    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
