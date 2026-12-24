//
//  HistoryModel.swift
//  ScribeKit
//

import AppKit
import Foundation

/// Owns the History screen: what was found in the save folder, what the user
/// typed into the search field, and what matched it.
///
/// The model holds state and delegates every filesystem decision to
/// ``HistoryService``, so the screen displays history rather than implementing
/// it. It owns no meeting: it never creates a ``MeetingRuntime``, never starts
/// or stops capture, and never attaches a transcription consumer, so opening,
/// searching or refreshing History cannot reach a meeting that is running.
///
/// Nothing here is a singleton, nothing polls and nothing watches the
/// filesystem. A load happens when History appears, when the user asks for
/// one, and when a meeting finishes; each load replaces the previous one
/// wholesale, so a session whose folder has since been removed does not linger
/// as a stale row.
@MainActor
@Observable
final class HistoryModel {

    /// What the screen has to say about the save folder.
    ///
    /// One value describes the whole situation, so "not loaded yet" cannot be
    /// confused with "loaded and empty", and a folder that could not be opened
    /// is never silently the same as a folder with no meetings in it.
    enum State: Equatable {
        /// The folder has not been read yet.
        case unloaded

        /// The folder is being read.
        case loading

        /// The folder was read; the report says what was in it.
        case loaded(HistoryReport)

        /// The folder could not be opened, so nothing is known about it.
        case unavailable(message: String)
    }

    /// Where the last transcript export stands.
    ///
    /// One value, attached to the meeting it was for, so feedback about one
    /// meeting is never shown against another and an export in flight cannot
    /// be started twice.
    enum ExportState: Equatable {
        /// Nothing has been exported for the meeting on screen.
        case idle

        /// A copy of a meeting's transcript is being written.
        case exporting(sessionID: URL)

        /// A copy was written and confirmed.
        case exported(sessionID: URL, result: TranscriptExportResult)

        /// An export was refused or failed; the message says why.
        case failed(sessionID: URL, message: String)

        /// The meeting the state is about, or `nil` when idle.
        var sessionID: URL? {
            switch self {
            case .idle: nil
            case let .exporting(id), let .exported(id, _), let .failed(id, _): id
            }
        }
    }

    /// What the screen shows.
    private(set) var state: State = .unloaded

    /// Where the last transcript export stands.
    private(set) var exportState: ExportState = .idle

    /// The file name and format of the last failed export, when choosing a
    /// location again could succeed.
    private var exportRetry: TranscriptExportChoice?

    /// Whether an export's save panel is being prepared or is open, so a
    /// second click cannot open another one over it.
    private var isChoosingExportDestination = false

    /// The save folder the current listing came from.
    private(set) var destination: URL?

    /// What the user typed into the search field.
    ///
    /// Setting it starts a search over the documents already in memory, off
    /// the main actor, and abandons the one before it. No file is read, and
    /// typing never waits for matching: ``results`` keeps answering the
    /// previous query until the new search finishes.
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            refreshResults()
        }
    }

    /// Which meetings are listed, by where their audio came from.
    ///
    /// Independent of ``query``: clearing the search keeps the filter, and
    /// changing the filter keeps the search.
    var filter: HistoryCaptureFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            refreshResults()
        }
    }

    /// How meetings are ordered while nothing is being searched for.
    ///
    /// Pinned meetings come first in every order. A search lists its results
    /// by how well they match and ignores this, so changing it while a query
    /// is on screen changes nothing until the query is cleared.
    var sortOrder: HistorySortOrder = .newestFirst {
        didSet {
            guard sortOrder != oldValue, TranscriptSearch.normalized(query).isEmpty else { return }
            refreshResults()
        }
    }

    /// Why the last rename or pin could not be saved, while the screen is
    /// still saying so.
    private(set) var labelFailure: LabelFailure?

    /// A rename or pin that did not happen, and why.
    struct LabelFailure: Equatable {
        /// What the user asked for, as a title for the alert.
        let title: String

        /// What ScribeKit found, and that it changed nothing.
        let message: String
    }

    /// The sessions ``listedFilter`` admits that match ``listedQuery``, best
    /// match first, or every one it admits when nothing has been typed.
    ///
    /// The same as ``query`` and ``filter`` except while ``isSearching``.
    private(set) var results: [HistorySearchResult] = []

    /// The query ``results`` answers, as it was matched: trimmed, with runs of
    /// whitespace made one space.
    private(set) var listedQuery = ""

    /// The filter ``results`` answers.
    private(set) var listedFilter = HistoryCaptureFilter.all

    /// Whether a search for the current query and filter is still running,
    /// so ``results`` still answers earlier ones.
    private(set) var isSearching = false

    /// Whether that search has run long enough to say so on screen.
    ///
    /// Set a moment after a search starts rather than at once, so a search
    /// that finishes within a frame or two never flashes a progress indicator.
    private(set) var showsSearchProgress = false

    /// How long a search runs before the screen says it is searching.
    static let searchProgressDelay: Duration = .milliseconds(250)

    /// What the user typed into the selected transcript's find field.
    ///
    /// Kept when another meeting is selected, as a Find field is, and matched
    /// again in that meeting.
    var findQuery = "" {
        didSet {
            guard findQuery != oldValue else { return }
            refreshFind()
        }
    }

    /// Where ``findQuery`` occurs in the selected transcript, and which
    /// occurrence is current.
    private(set) var find = TranscriptFind.inactive

    /// A passage the user asked to see in the transcript preview — a flagged
    /// passage from Review — or `nil`.
    ///
    /// Cleared by a new find, so the preview follows whichever the user did
    /// last.
    private(set) var revealedSpanIndex: Int?

    /// The loaded transcripts, prepared for matching.
    ///
    /// Built once per load and replaced by the next one. It is derived
    /// entirely from the Markdown on disk and is never written anywhere, so
    /// dropping it costs nothing but the work of reading the folder again.
    private var index = TranscriptSearchIndex.empty

    /// Plays retained audio for review.
    ///
    /// Owned here rather than by a view, so a claim on the user's folder
    /// cannot outlive the screen that opened it: leaving History, refreshing
    /// it or selecting another meeting stops playback and releases the lease.
    let player: RetainedAudioPlayer

    /// The selected meeting's notes and review marks.
    ///
    /// The only thing on the History screen that writes. It reaches
    /// `.scribekit/derived.json` and nothing else; the transcript, the
    /// recording, the session record and the review sidecar stay on the
    /// read-only side ``HistoryStoring`` defines.
    let derived: DerivedSessionModel

    private let service: HistoryService
    private let saveLocation: SaveLocationPersisting
    private let exporter: TranscriptExporter

    /// Asks the user where to save an export and in which format, given what
    /// the panel should offer, and answers `nil` when they cancel.
    private let chooseExportDestination: @MainActor (TranscriptExportRequest) -> TranscriptExportChoice?

    /// The meeting whose derived state is currently attached.
    ///
    /// Remembered because a reload replaces the listing wholesale and the
    /// selection lives in the view. Without it, a reload would leave the
    /// notes editor and the reviewed marks detached from a meeting that is
    /// still on screen.
    private var selectedSessionID: URL?

    /// The search in flight, cancelled when another replaces it.
    private var searchTask: Task<Void, Never>?

    /// Waits to mark the search in flight as slow.
    private var searchProgressTask: Task<Void, Never>?

    /// Counts searches, so only the latest one's results are ever shown.
    private var searchGeneration = 0

    /// Counts loads, so a load that finishes after a later one started
    /// cannot replace the later one's listing with an older one.
    private var loadGeneration = 0

    /// The read of the save folder under way, cancelled when a later load
    /// replaces it so that two reads never share the processor.
    private var folderRead: Task<Bool, Never>?

    /// Names and pins written while the folder was being read, which that
    /// read may have missed; applied to its listing once it is in.
    private var labelsWrittenDuringLoad: [URL: HistoryMeetingLabels] = [:]

    /// Changes to names and pins take turns, so that one asked for while
    /// another is still being written starts from what that one wrote.
    private let labelTurns = SerialTurns()

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - service: Reads the save folder. The default reaches the real
    ///     filesystem; tests substitute one built on a store double.
    ///   - saveLocation: Where the chosen folder is remembered. History reads
    ///     the same bookmark the meeting screen does and never looks anywhere
    ///     the user did not choose.
    ///   - player: Plays retained audio for review. Holds a security-scoped
    ///     lease for exactly as long as a recording is being read. A fresh one
    ///     by default; a test substitutes one built on an access double.
    ///   - derived: Owns the selected meeting's notes and review marks. A
    ///     fresh one by default; a test substitutes one built on a store
    ///     double.
    ///   - exporter: Copies a transcript to a location the user chose. The
    ///     default reaches the real filesystem; tests substitute one built on
    ///     a double.
    ///   - chooseExportDestination: Asks the user where to save an export and
    ///     in which format. The default runs a system save panel with a
    ///     Format menu; tests substitute a decision.
    init(
        service: HistoryService = HistoryService(),
        saveLocation: SaveLocationPersisting = SecurityScopedSaveLocationStore(),
        player: RetainedAudioPlayer? = nil,
        derived: DerivedSessionModel? = nil,
        exporter: TranscriptExporter = TranscriptExporter(),
        chooseExportDestination: @escaping @MainActor (TranscriptExportRequest) -> TranscriptExportChoice?
            = TranscriptExportPanel.run
    ) {
        self.service = service
        self.saveLocation = saveLocation
        self.exporter = exporter
        self.chooseExportDestination = chooseExportDestination
        self.player = player ?? RetainedAudioPlayer()
        self.derived = derived ?? DerivedSessionModel()
    }

    /// The sessions and their text, as the last load produced them.
    var documents: [TranscriptSearchDocument] {
        guard case let .loaded(report) = state else { return [] }
        return report.documents
    }

    /// Session directories that could not be interpreted.
    var problems: [HistoryProblem] {
        guard case let .loaded(report) = state else { return [] }
        return report.problems
    }

    /// How many meetings the last load found.
    var sessionCount: Int { documents.count }

    /// Whether a load is under way.
    var isLoading: Bool { state == .loading }

    /// Why the folder could not be read, when it could not be.
    var unavailableMessage: String? {
        guard case let .unavailable(message) = state else { return nil }
        return message
    }

    /// Whether the folder was read and held no meetings at all.
    var isEmpty: Bool {
        guard case let .loaded(report) = state else { return false }
        return report.isEmpty
    }

    /// Reads the save folder and rebuilds the search documents from it.
    ///
    /// The folder comes from the bookmark the user's choice was stored under.
    /// When it cannot be restored or opened, the screen says so rather than
    /// listing meetings from somewhere the user did not choose.
    /// The meeting still on screen keeps its notes and its reviewed marks: a
    /// reload re-attaches derived state to whichever session is selected, and
    /// detaches it only when that session is no longer in the folder. A
    /// listing being rebuilt is not the user leaving a meeting.
    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        folderRead?.cancel()
        labelsWrittenDuringLoad = [:]
        player.stop()
        cancelSearch()
        state = .loading
        index = .empty
        results = []

        let read = Task { await readFolder(generation: generation) }
        folderRead = read
        guard await read.value else { return }
        folderRead = nil
        reapplyLabelsWrittenDuringLoad()
        refreshResults()
        await selectSession(selectedSessionID)
    }

    /// Reads the save folder into ``state`` and ``index``.
    ///
    /// Split out so that every outcome — a bookmark that will not restore, no
    /// folder at all, a folder that will not list, or a successful read —
    /// leaves ``load()`` free to re-attach the selection afterwards.
    ///
    /// The index is built off the main actor, after the folder is read.
    ///
    /// - Parameter generation: The load this read belongs to.
    /// - Returns: `false` when a later load started while this one was
    ///   reading, in which case nothing was changed and the later load owns
    ///   the screen. That load cancels this read, which stops reading
    ///   meeting folders it has not reached yet.
    private func readFolder(generation: Int) async -> Bool {
        let folder: URL?
        do {
            folder = try saveLocation.restore()
        } catch {
            destination = nil
            state = .unavailable(message: Self.message(for: error))
            return true
        }
        guard let folder else {
            destination = nil
            state = .unavailable(message: Self.message(for: HistoryError.noDestination))
            return true
        }

        destination = folder
        do {
            let report = try await service.load(folder)
            let built = await TranscriptSearchIndex.building(report.documents)
            guard generation == loadGeneration else { return false }
            index = built
            state = .loaded(report)
        } catch {
            guard generation == loadGeneration else { return false }
            state = .unavailable(message: Self.message(for: error))
        }
        return true
    }

    /// The text of one session, for the detail pane's preview.
    ///
    /// - Parameter id: The session's directory.
    /// - Returns: Its document, or `nil` when the session is not in the
    ///   current listing.
    func document(for id: URL) -> TranscriptSearchDocument? {
        documents.first { $0.id == id }
    }

    /// Reads the derived state of whichever meeting is selected.
    ///
    /// Called when the selection changes. A meeting that is no longer in the
    /// listing, or no selection at all, leaves the derived model empty rather
    /// than showing the previous meeting's notes.
    ///
    /// - Parameter id: The selected session's directory, or `nil`.
    func selectSession(_ id: URL?) async {
        selectedSessionID = id
        // Feedback belongs to the meeting it was about. A reload re-selects
        // the same meeting and keeps it; choosing another clears it, unless
        // an export is still being written, whose outcome is still owed.
        if exportState.sessionID != id, !isExporting { exportState = .idle }
        refreshFind()
        guard let id, let document = document(for: id) else {
            derived.clear()
            return
        }
        await derived.load(document.session, destination: destination)
    }

    /// Reveals a file in the Finder.
    ///
    /// Access to the save folder is taken for the length of the call and
    /// released again, the same narrow claim a load takes.
    ///
    /// - Parameter url: The file to reveal.
    func showInFinder(_ url: URL) {
        withDestinationAccess { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    /// Opens a transcript in whichever application the user has set for
    /// Markdown.
    ///
    /// ScribeKit has no transcript editor and this is not one: the file is
    /// handed to another application exactly as it is on disk.
    ///
    /// - Parameter url: The transcript to open.
    func openTranscript(_ url: URL) {
        withDestinationAccess { NSWorkspace.shared.open(url) }
    }

    // MARK: - Names and pins

    /// Whether a meeting can be renamed or pinned.
    ///
    /// Only a meeting with a recorded identity can: the derived sidecar that
    /// holds a name and a pin is checked against that identity on every
    /// read, and a legacy meeting has none to check it against.
    ///
    /// - Parameter session: The meeting.
    /// - Returns: `true` when Rename and Pin are offered.
    func canLabel(_ session: HistorySession) -> Bool {
        session.sessionID != nil
    }

    /// Gives a meeting a name of the user's choosing, or takes its name away.
    ///
    /// Only the meeting's derived sidecar is written. The title in
    /// `session.json`, the transcript's heading and the folder's name are
    /// left exactly as they are, and the list and the detail pane go on
    /// showing the recorded title beside the new name.
    ///
    /// - Parameters:
    ///   - session: The meeting.
    ///   - name: The new name, or `nil` (or only whitespace) to list the
    ///     meeting under its recorded title again.
    /// - Returns: Whether the name was saved.
    @discardableResult
    func rename(_ session: HistorySession, to name: String?) async -> Bool {
        await updateLabels(of: session, failureTitle: { "Couldn’t Rename “\(session.displayTitle)”" }) {
            await $0.setDisplayName(name)
        }
    }

    /// Pins a meeting to the top of the list, or unpins it.
    ///
    /// Written as a name is: to the derived sidecar, and nowhere else.
    ///
    /// - Parameters:
    ///   - pinned: Whether the meeting is pinned.
    ///   - session: The meeting.
    /// - Returns: Whether the pin was saved.
    @discardableResult
    func setPinned(_ pinned: Bool, for session: HistorySession) async -> Bool {
        let verb = pinned ? "Pin" : "Unpin"
        return await updateLabels(of: session, failureTitle: { "Couldn’t \(verb) “\(session.displayTitle)”" }) {
            await $0.setPinned(pinned)
        }
    }

    /// Pins a meeting that is not pinned, and unpins one that is.
    ///
    /// Which of the two is decided when the change's turn comes, from what is
    /// on disk then, not from the list as it stood when the command was
    /// chosen: choosing Pin twice in quick succession pins the meeting and
    /// then unpins it, as it would with a pause between.
    ///
    /// - Parameter session: The meeting.
    /// - Returns: Whether the change was saved.
    @discardableResult
    func togglePinned(for session: HistorySession) async -> Bool {
        var verb = session.labels.isPinned ? "Unpin" : "Pin"
        return await updateLabels(of: session, failureTitle: { "Couldn’t \(verb) “\(session.displayTitle)”" }) {
            let pinned = !$0.isPinned
            verb = pinned ? "Pin" : "Unpin"
            return await $0.setPinned(pinned)
        }
    }

    /// Forgets a rename or pin that failed, once the user has read why.
    func dismissLabelFailure() {
        labelFailure = nil
    }

    /// The meeting whose name is being edited, while the rename sheet is up.
    private(set) var renaming: HistorySession?

    /// Opens the rename sheet for a meeting.
    ///
    /// - Parameter session: The meeting to name.
    func beginRenaming(_ session: HistorySession) {
        guard canLabel(session) else { return }
        renaming = session
    }

    /// Closes the rename sheet without changing anything.
    func cancelRenaming() {
        renaming = nil
    }

    /// Closes the rename sheet and saves the name it settled on.
    ///
    /// - Parameter name: The new name, or `nil` for the recorded title.
    func finishRenaming(_ name: String?) async {
        guard let session = renaming else { return }
        renaming = nil
        await rename(session, to: name)
    }

    /// One passage as text to copy: its words verbatim, optionally after the
    /// time the transcript states for it.
    ///
    /// - Parameters:
    ///   - span: The passage.
    ///   - includingTime: Whether to lead with its time.
    /// - Returns: The text.
    nonisolated static func copiedText(of span: TranscriptSpan, includingTime: Bool) -> String {
        includingTime ? "\(span.timestampDescription) — \(span.text)" : span.text
    }

    /// Writes a meeting's name or pin and shows the result everywhere the
    /// meeting is listed.
    ///
    /// The selected meeting is changed through ``derived``, which already
    /// holds its sidecar, so a draft in the notes editor stays a draft and
    /// its next save does not trip over a revision it never saw. Any other
    /// meeting is read into an editor of its own for the length of the
    /// change.
    ///
    /// A failure changes nothing on screen but the alert that explains it.
    ///
    /// Changes take turns: one asked for while another is still being
    /// written waits for it, and then reads the meeting's state afresh, so it
    /// is never refused as though something else had changed the sidecar.
    ///
    /// - Parameters:
    ///   - session: The meeting.
    ///   - failureTitle: What the alert says if the change cannot be saved,
    ///     asked only then.
    ///   - change: The write, which reports whether it succeeded.
    /// - Returns: Whether the change was saved.
    private func updateLabels(
        of session: HistorySession,
        failureTitle: () -> String,
        _ change: (DerivedSessionModel) async -> Bool
    ) async -> Bool {
        guard canLabel(session) else { return false }
        return await labelTurns.run {
            labelFailure = nil
            let editor: DerivedSessionModel
            if session.id == selectedSessionID, derived.sessionID == session.sessionID {
                editor = derived
            } else {
                editor = derived.detachedEditor()
                await editor.load(session, destination: destination)
            }

            guard await change(editor) else {
                labelFailure = LabelFailure(title: failureTitle(), message: editor.labelFailureMessage)
                return false
            }
            applyLabels(HistoryMeetingLabels(displayName: editor.displayName, isPinned: editor.isPinned), to: session.id)
            return true
        }
    }

    /// Shows a meeting's new labels in the listing, the index and the
    /// results, without reading the folder again.
    ///
    /// While the folder is being read there is no listing to change, and the
    /// read under way may have found the sidecar as it was before this
    /// write; the labels are kept and applied to that read's listing once it
    /// is in.
    ///
    /// - Parameters:
    ///   - labels: The name and pin now on disk.
    ///   - id: The meeting's directory.
    private func applyLabels(_ labels: HistoryMeetingLabels, to id: URL) {
        guard case let .loaded(report) = state else {
            if case .loading = state { labelsWrittenDuringLoad[id] = labels }
            return
        }
        state = .loaded(HistoryReport(
            documents: report.documents.map { $0.id == id ? $0.labelled(labels) : $0 },
            problems: report.problems
        ))
        index = index.relabelling(id, as: labels)
        refreshResults()
    }

    /// Applies the names and pins written while the folder was being read to
    /// the listing that read produced.
    private func reapplyLabelsWrittenDuringLoad() {
        let written = labelsWrittenDuringLoad
        labelsWrittenDuringLoad = [:]
        for (id, labels) in written where document(for: id).map({ $0.session.labels != labels }) ?? false {
            applyLabels(labels, to: id)
        }
    }

    // MARK: - Export

    /// Whether an export is being written right now.
    var isExporting: Bool {
        if case .exporting = exportState { return true }
        return false
    }

    /// Where the last export stands for one meeting.
    ///
    /// - Parameter id: The meeting's directory.
    /// - Returns: The state, or ``ExportState/idle`` when the last export was
    ///   about another meeting.
    func exportFeedback(for id: URL) -> ExportState {
        exportState.sessionID == id ? exportState : .idle
    }

    /// Whether a meeting's transcript can be exported.
    ///
    /// A meeting that is still open is not: its transcript is still growing,
    /// and a copy would be a moment's prefix presented as the meeting.
    ///
    /// - Parameter session: The meeting.
    /// - Returns: `true` when Export is offered.
    func canExport(_ session: HistorySession) -> Bool {
        session.status != .inProgress && !isExporting && !isChoosingExportDestination
    }

    /// Asks where to save a meeting's transcript, and in which format, and
    /// writes it there.
    ///
    /// Explicit from end to end. Before the panel opens, only the meeting's
    /// passage-timing sidecar is read, to say whether its Format menu can
    /// offer subtitles; the transcript is read once the user has chosen a
    /// destination and a format, and a cancelled panel leaves no file and no
    /// state. The exact copy, chosen to begin with, is the transcript's bytes
    /// exactly. The meeting folder is only read.
    ///
    /// - Parameters:
    ///   - session: The meeting to export.
    ///   - suggestedName: The file name the panel offers, when not the
    ///     meeting's own; trying again offers the name that failed.
    ///   - format: The format the panel offers first: the exact copy, unless
    ///     trying again, which offers the format that failed.
    func exportTranscript(
        of session: HistorySession,
        suggestedName: String? = nil,
        format: TranscriptExportFormat = .markdown
    ) async {
        guard canExport(session) else { return }
        isChoosingExportDestination = true
        let subtitles = await exporter.subtitleAvailability(
            for: session,
            spanCount: document(for: session.id)?.spans.count,
            from: destination
        )
        let request = TranscriptExportRequest(
            suggestedName: suggestedName ?? TranscriptExporter.suggestedFilename(for: session, format: format),
            message: Self.exportMessage(for: session),
            initialFormat: format,
            subtitles: subtitles
        )
        let choice = chooseExportDestination(request)
        isChoosingExportDestination = false
        guard let choice else { return }

        exportState = .exporting(sessionID: session.id)
        exportRetry = nil
        do {
            let result = try await exporter.export(
                session,
                as: choice.format,
                displayName: session.labels.displayName,
                from: destination,
                to: choice.destination
            )
            exportState = .exported(sessionID: session.id, result: result)
        } catch {
            let canTryAgain = (error as? TranscriptExportError)?.canTryAgain ?? true
            exportRetry = canTryAgain ? choice : nil
            exportState = .failed(
                sessionID: session.id,
                message: (error as? LocalizedError)?.errorDescription
                    ?? TranscriptExportError.writeFailed.errorDescription ?? ""
            )
        }
    }

    /// Whether the failed export shown for a meeting can be tried again.
    ///
    /// - Parameter session: The meeting.
    /// - Returns: `true` when Try Again is offered.
    func canRetryExport(_ session: HistorySession) -> Bool {
        guard case let .failed(id, _) = exportState, id == session.id else { return false }
        return exportRetry != nil && canExport(session)
    }

    /// Asks again where to save an export after one failed, offering the
    /// name and format that failed. The panel opens where it was last used,
    /// so the user can free space, unlock a file or replace one and try the
    /// same place, or choose another. A cancelled panel leaves the failure on
    /// screen.
    ///
    /// - Parameter session: The meeting whose export failed.
    func retryExport(of session: HistorySession) async {
        guard canRetryExport(session), let retry = exportRetry else { return }
        await exportTranscript(
            of: session,
            suggestedName: retry.destination.lastPathComponent,
            format: retry.format
        )
    }

    /// Forgets the last export's feedback.
    func dismissExportFeedback() {
        guard !isExporting else { return }
        exportState = .idle
    }

    /// What the save panel says before anything is written.
    ///
    /// - Parameter session: The meeting being exported.
    /// - Returns: The message.
    nonisolated static func exportMessage(for session: HistorySession) -> String {
        let copy = "Markdown saves an exact copy of this meeting's transcript; the other formats are made "
            + "from it. The meeting's own files are not changed, and nothing is uploaded."
        guard session.integrity.isWarning else { return copy }
        return "This transcript has changed since ScribeKit closed it. The export will be made from the "
            + "file as it is now. " + copy
    }

    /// Plays the retained audio around one review candidate.
    ///
    /// Nothing is written: the recording is opened read-only, and listening to
    /// a passage changes no artifact and no review state.
    ///
    /// - Parameters:
    ///   - candidate: The span to hear.
    ///   - session: The meeting it belongs to, which names the recording.
    func play(_ candidate: TranscriptReviewCandidate, of session: HistorySession) async {
        guard let audio = session.audio else { return }
        await player.play(
            RetainedAudioPlaybackPlan(candidate: candidate, audio: audio),
            in: destination
        )
    }

    /// Stops playback and gives up the claim it held on the user's folder.
    func stopPlayback() {
        player.stop()
    }

    /// Makes the next find match current, wrapping to the first.
    func findNext() {
        find.next()
        revealedSpanIndex = nil
    }

    /// Makes the previous find match current, wrapping to the last.
    func findPrevious() {
        find.previous()
        revealedSpanIndex = nil
    }

    /// Shows one passage of the selected transcript in the preview.
    ///
    /// - Parameter spanIndex: The span's position.
    func reveal(spanIndex: Int) {
        revealedSpanIndex = spanIndex
    }

    /// The span the preview should show, when there is one: the passage last
    /// revealed, or else the current find match.
    var previewAnchor: Int? {
        revealedSpanIndex ?? find.current?.spanIndex
    }

    /// Waits until ``results`` answers the current query and filter.
    ///
    /// For tests and measurement. The screen itself never waits: it keeps
    /// showing the earlier results until the new ones arrive.
    func waitForSearch() async {
        while isSearching, let task = searchTask {
            await task.value
        }
    }

    /// Re-runs the search over the documents in memory.
    ///
    /// Without a query, listing is a filter over documents already in order,
    /// so it happens at once. With one, matching runs off the main actor, and
    /// the search before it is cancelled: only the latest query's results are
    /// ever shown, and a query typed past is not finished.
    private func refreshResults() {
        cancelSearch()
        let query = query
        let filter = filter
        let index = index
        if TranscriptSearch.normalized(query).isEmpty {
            show(
                HistoryListOrder.arranged(TranscriptSearch.results(for: query, in: index, filter: filter), by: sortOrder),
                for: query,
                filter: filter
            )
            return
        }

        let generation = searchGeneration
        isSearching = true
        searchTask = Task { [weak self] in
            guard let found = try? await TranscriptSearch.concurrentResults(for: query, in: index, filter: filter),
                  let self, generation == self.searchGeneration
            else { return }
            self.show(found, for: query, filter: filter)
        }
        searchProgressTask = Task { [weak self] in
            try? await Task.sleep(for: Self.searchProgressDelay)
            guard !Task.isCancelled, let self, generation == self.searchGeneration, self.isSearching else { return }
            self.showsSearchProgress = true
        }
    }

    /// Shows the results of a finished search.
    ///
    /// - Parameters:
    ///   - found: The results.
    ///   - query: The query they answer.
    ///   - filter: The filter they answer.
    private func show(_ found: [HistorySearchResult], for query: String, filter: HistoryCaptureFilter) {
        results = found
        listedQuery = TranscriptSearch.normalized(query)
        listedFilter = filter
        isSearching = false
        showsSearchProgress = false
        searchProgressTask?.cancel()
        searchProgressTask = nil
        searchTask = nil
    }

    /// Abandons the search in flight, if there is one.
    private func cancelSearch() {
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        searchProgressTask?.cancel()
        searchProgressTask = nil
        isSearching = false
        showsSearchProgress = false
    }

    /// Re-runs the find over the selected transcript, already in memory.
    ///
    /// Nothing is read from disk and nothing is written: the matches are
    /// positions in the spans the load produced.
    private func refreshFind() {
        revealedSpanIndex = nil
        guard let selectedSessionID else {
            find = .inactive
            return
        }
        find = TranscriptFind(
            query: TranscriptSearch.normalized(findQuery),
            matches: index.occurrences(of: findQuery, inDocument: selectedSessionID)
        )
    }

    /// Runs work with security-scoped access to the save folder held open for
    /// exactly the length of that work.
    ///
    /// - Parameter body: The work to perform.
    private func withDestinationAccess(_ body: () -> Void) {
        guard let destination else {
            body()
            return
        }
        try? SecurityScopedAccess.withAccess(to: destination) { _ in body() }
    }

    /// Converts an error into a message for the screen.
    ///
    /// - Parameter error: The error the service or the bookmark store
    ///   reported.
    /// - Returns: A user-facing description; raw OS codes are never the whole
    ///   explanation.
    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
