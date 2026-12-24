//
//  TranscriptExportPanel.swift
//  ScribeKit
//

import AppKit
import UniformTypeIdentifiers

/// What the export save panel offers for one meeting.
///
/// Built just before the panel opens, from what History already listed and
/// one small read: whether the meeting's recorded passage times can make
/// subtitles. It decides only what the Format menu lets the user choose. The
/// export itself checks everything again against the transcript it reads, so
/// a meeting that changed after the panel opened is refused then, with the
/// reason, and nothing is written.
nonisolated struct TranscriptExportRequest: Equatable, Sendable {

    /// The file name the panel offers, with the extension of
    /// ``initialFormat``.
    let suggestedName: String

    /// What the panel says above its file browser.
    let message: String

    /// The format chosen when the panel opens.
    ///
    /// The exact copy, unless trying again after a failure, which offers the
    /// format that failed. A subtitle format the meeting cannot support is
    /// never chosen for the user: the exact copy is chosen instead.
    let initialFormat: TranscriptExportFormat

    /// Whether the meeting's recorded passage times can make subtitles, and
    /// why not when they cannot.
    let subtitles: SubtitleAvailability

    /// Creates a request.
    ///
    /// - Parameters:
    ///   - suggestedName: The file name to offer.
    ///   - message: What the panel says.
    ///   - initialFormat: The format to choose when the panel opens.
    ///   - subtitles: Whether subtitles can be offered.
    init(
        suggestedName: String,
        message: String,
        initialFormat: TranscriptExportFormat,
        subtitles: SubtitleAvailability
    ) {
        self.suggestedName = suggestedName
        self.message = message
        self.subtitles = subtitles
        self.initialFormat = initialFormat.isSubtitles && !subtitles.isAvailable ? .markdown : initialFormat
    }

    /// Whether the Format menu lets the user choose a format.
    ///
    /// The subtitle formats are offered only when every passage has a
    /// recorded start and end that can be used as is; otherwise they are
    /// shown dimmed, so their absence is explained rather than silent.
    ///
    /// - Parameter format: The format.
    /// - Returns: `true` when it can be chosen.
    func offers(_ format: TranscriptExportFormat) -> Bool {
        !format.isSubtitles || subtitles.isAvailable
    }

    /// Why the subtitle formats are dimmed, or `nil` when they are not.
    var subtitlesNote: String? {
        guard case let .unavailable(reason) = subtitles else { return nil }
        return "Subtitles are not available for this meeting. " + reason.explanation
            + " A JSON export leaves the passage times out."
    }
}

/// Where the user chose to save an export, and in which format.
nonisolated struct TranscriptExportChoice: Equatable, Sendable {

    /// The file to write.
    let destination: URL

    /// What to write there.
    let format: TranscriptExportFormat
}

/// The system save panel for an export, with a Format menu beneath it.
enum TranscriptExportPanel {

    /// Runs the panel.
    ///
    /// The panel asks before replacing an existing file, which is the only way
    /// an export can replace anything, and only at a location the user chose.
    ///
    /// - Parameter request: What to offer.
    /// - Returns: The chosen file and format, or `nil` when the user
    ///   cancelled.
    static func run(_ request: TranscriptExportRequest) -> TranscriptExportChoice? {
        let panel = NSSavePanel()
        panel.title = "Export Transcript"
        panel.prompt = "Export"
        panel.message = request.message
        panel.nameFieldStringValue = request.suggestedName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let chooser = TranscriptExportFormatChooser(request: request, panel: panel)
        panel.accessoryView = chooser.view
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return TranscriptExportChoice(destination: url, format: chooser.format)
    }
}

/// The Format menu under an export panel's file browser, and the note that
/// says why a format is dimmed.
///
/// Choosing a format changes the file type the panel saves, and the name's
/// extension with it, so the name the panel shows is the file that will be
/// written.
final class TranscriptExportFormatChooser: NSObject {

    /// The format chosen now.
    private(set) var format: TranscriptExportFormat

    /// The view the panel shows under its file browser.
    let view: NSView

    private let popUp: NSPopUpButton
    private weak var panel: NSSavePanel?

    /// The width the note wraps at.
    private static let noteWidth: CGFloat = 420

    /// Builds the menu for a request and sets the panel's file type to the
    /// format it chooses first.
    ///
    /// - Parameters:
    ///   - request: What to offer.
    ///   - panel: The panel whose file type and name follow the choice.
    init(request: TranscriptExportRequest, panel: NSSavePanel) {
        format = request.initialFormat
        self.panel = panel

        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        popUp.autoenablesItems = false
        for format in TranscriptExportFormat.allCases {
            if format == .subRip { popUp.menu?.addItem(.separator()) }
            let item = NSMenuItem(title: format.displayName, action: nil, keyEquivalent: "")
            item.representedObject = format.rawValue
            item.isEnabled = request.offers(format)
            if let note = request.subtitlesNote, format.isSubtitles { item.toolTip = note }
            popUp.menu?.addItem(item)
        }
        popUp.selectItem(at: popUp.indexOfItem(withRepresentedObject: request.initialFormat.rawValue))
        self.popUp = popUp

        let label = NSTextField(labelWithString: "Format:")
        popUp.setAccessibilityTitleUIElement(label)
        let row = NSStackView(views: [label, popUp])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = Spacing.small

        var rows: [NSView] = [row]
        if let note = request.subtitlesNote {
            let text = NSTextField(wrappingLabelWithString: note)
            text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            text.textColor = .secondaryLabelColor
            text.alignment = .center
            text.preferredMaxLayoutWidth = Self.noteWidth
            text.widthAnchor.constraint(equalToConstant: Self.noteWidth).isActive = true
            rows.append(text)
        }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = Spacing.small
        stack.edgeInsets = NSEdgeInsets(
            top: Spacing.medium,
            left: Spacing.xLarge,
            bottom: Spacing.medium,
            right: Spacing.xLarge
        )
        stack.setFrameSize(stack.fittingSize)
        view = stack

        super.init()
        popUp.target = self
        popUp.action = #selector(formatChosen(_:))
        apply(format)
    }

    @objc private func formatChosen(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let chosen = TranscriptExportFormat(rawValue: raw)
        else { return }
        format = chosen
        apply(chosen)
    }

    /// Makes the panel save the format's file type, under a name with its
    /// extension.
    private func apply(_ format: TranscriptExportFormat) {
        guard let panel else { return }
        panel.allowedContentTypes = [format.contentType]
        panel.nameFieldStringValue = Self.name(panel.nameFieldStringValue, as: format)
    }

    /// A file name with a format's extension, in place of the extension of
    /// any format ScribeKit exports.
    ///
    /// Only those extensions are replaced: a meeting folder's own name can
    /// hold a dot, and what follows it is part of the name.
    ///
    /// - Parameters:
    ///   - name: The name in the panel now.
    ///   - format: The format chosen.
    /// - Returns: The name to show.
    nonisolated static func name(_ name: String, as format: TranscriptExportFormat) -> String {
        let current = (name as NSString).pathExtension.lowercased()
        let isExportExtension = TranscriptExportFormat.allCases.contains { $0.fileExtension == current }
        let base = isExportExtension ? (name as NSString).deletingPathExtension : name
        guard !base.isEmpty else { return name }
        return base + "." + format.fileExtension
    }
}
