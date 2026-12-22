//
//  RenameMeetingSheet.swift
//  ScribeKit
//

import SwiftUI

/// Asks for a name for one past meeting.
///
/// A name is the user's label for the meeting, kept in its derived sidecar.
/// The sheet says so, and names the recorded title that the transcript, its
/// heading and the folder keep, so nobody is left believing a file was
/// renamed or rewritten.
struct RenameMeetingSheet: View {

    /// The meeting being named.
    let session: HistorySession

    /// Saves the name, or `nil` to list the meeting under its recorded title.
    let onRename: (String?) -> Void

    /// Closes the sheet without changing anything.
    let onCancel: () -> Void

    @State private var name: String
    @FocusState private var nameFocused: Bool

    /// Creates the sheet.
    ///
    /// - Parameters:
    ///   - session: The meeting being named.
    ///   - onRename: Saves the name the user settled on.
    ///   - onCancel: Closes the sheet without saving.
    init(session: HistorySession, onRename: @escaping (String?) -> Void, onCancel: @escaping () -> Void) {
        self.session = session
        self.onRename = onRename
        self.onCancel = onCancel
        _name = State(initialValue: session.displayTitle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.medium) {
            Text("Rename Meeting")
                .textRole(.sectionTitle)
                .accessibilityAddTraits(.isHeader)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(save)
                .accessibilityLabel("Meeting name")

            Text("The name is kept in this meeting's folder, beside the transcript. The transcript, "
                 + "its heading and the folder keep the title it was recorded under, “\(session.title)”.")
                .textRole(.caption)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Spacing.small) {
                if session.isRenamed {
                    Button("Use Recorded Title") { onRename(nil) }
                        .accessibilityHint("List this meeting under “\(session.title)” again")
                }
                Spacer(minLength: Spacing.small)
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!Self.isChange(name, for: session))
            }
        }
        .padding(Spacing.large)
        .frame(width: LayoutMetrics.renameSheetWidth)
        .onAppear { nameFocused = true }
    }

    /// Saves the typed name, when it changes anything.
    private func save() {
        guard Self.isChange(name, for: session) else { return }
        onRename(Self.requestedName(name, for: session))
    }

    /// The name a typed value asks for.
    ///
    /// Whitespace is normalised as the sidecar keeps it. Nothing typed, or
    /// the recorded title itself, asks for no name: the meeting is listed
    /// under its recorded title, which needs no label to say so.
    ///
    /// - Parameters:
    ///   - typed: What is in the field.
    ///   - session: The meeting being named.
    /// - Returns: The name to save, or `nil` for none.
    static func requestedName(_ typed: String, for session: HistorySession) -> String? {
        guard let name = DerivedSessionState.normalizedDisplayName(typed), name != session.title else { return nil }
        return name
    }

    /// Whether saving the typed value would change what the meeting is
    /// called.
    ///
    /// - Parameters:
    ///   - typed: What is in the field.
    ///   - session: The meeting being named.
    /// - Returns: `true` when Rename has something to do.
    static func isChange(_ typed: String, for session: HistorySession) -> Bool {
        requestedName(typed, for: session) != session.labels.displayName
    }
}
