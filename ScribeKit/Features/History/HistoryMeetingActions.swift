//
//  HistoryMeetingActions.swift
//  ScribeKit
//

import SwiftUI

/// What can be done to the meeting selected in History, offered to the
/// application's menus.
///
/// The menus and the History screen cannot reach each other directly, so the
/// screen publishes this as a scene-focus value, as it publishes its search
/// request: the menu items read whatever the focused scene offers, which is
/// nothing when History is not on screen or no meeting is selected, and
/// disable themselves accordingly. Every action is one the detail pane
/// already offers; the menus add keyboard shortcuts and a place to find them,
/// not new behaviour.
@MainActor
struct HistoryMeetingActions {

    /// The History state that carries the actions out.
    let model: HistoryModel

    /// The selected meeting, as History currently lists it.
    let session: HistorySession

    /// Whether the meeting can be renamed and pinned.
    var canLabel: Bool { model.canLabel(session) }

    /// Whether the meeting is pinned.
    var isPinned: Bool { session.labels.isPinned }

    /// Whether the meeting's transcript can be exported.
    var canExport: Bool { model.canExport(session) }

    /// Opens the rename sheet.
    func rename() {
        model.beginRenaming(session)
    }

    /// Pins the meeting, or unpins it.
    func togglePin() {
        let session = session
        let model = model
        Task { await model.setPinned(!session.labels.isPinned, for: session) }
    }

    /// Asks where to save an exact copy of the transcript.
    func export() {
        let session = session
        let model = model
        Task { await model.exportTranscript(of: session) }
    }

    /// Reveals the transcript in the Finder.
    func showInFinder() {
        model.showInFinder(session.transcriptURL)
    }
}

extension HistoryMeetingActions: Equatable {

    /// The same screen offering the same meeting in the same state.
    nonisolated static func == (lhs: HistoryMeetingActions, rhs: HistoryMeetingActions) -> Bool {
        lhs.model === rhs.model && lhs.session == rhs.session
    }
}

/// The scene-focus key History publishes the selected meeting's actions under.
private struct HistoryMeetingActionsKey: FocusedValueKey {
    typealias Value = HistoryMeetingActions
}

extension FocusedValues {

    /// The selected History meeting's actions, when History is on screen with
    /// a meeting selected.
    var historyMeetingActions: HistoryMeetingActions? {
        get { self[HistoryMeetingActionsKey.self] }
        set { self[HistoryMeetingActionsKey.self] = newValue }
    }
}
