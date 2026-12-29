import AppKit
import EditorCore
import EditorUI

/// Collect the user's destination and encoding. Only the file operation
/// decides whether the resulting document becomes the tab's baseline.
@MainActor
enum DocumentSavePanel {
    enum Purpose { case save, reloadCopy }

    static func choose(for session: EditorSession, purpose: Purpose, encoding: TextFileEncoding) throws -> SaveRequest? {
        let panel = NSSavePanel()
        let destinationDelegate = SaveDestinationPanelDelegate()
        panel.delegate = destinationDelegate
        panel.nameFieldStringValue = session.file?.url.lastPathComponent ?? (session.recoveryOriginPath != nil ? session.name : "Untitled.txt")
        panel.directoryURL = session.file?.url.deletingLastPathComponent()
        panel.title = purpose == .reloadCopy ? L10n.text(.saveCopyTitle) : L10n.text(.saveTitle)
        let encodingPicker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 28), pullsDown: false)
        encodingPicker.addItems(withTitles: TextFileEncoding.allCases.map(\.displayName))
        encodingPicker.selectItem(at: TextFileEncoding.allCases.firstIndex(of: encoding) ?? 0)
        encodingPicker.setAccessibilityLabel(L10n.text(.saveEncoding))
        let row = NSStackView(views: [NSTextField(labelWithString: L10n.text(.saveEncoding)), encodingPicker])
        row.orientation = .horizontal
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 40))
        accessory.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: accessory.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: accessory.centerYAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: accessory.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(lessThanOrEqualTo: accessory.trailingAnchor, constant: -12)
        ])
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let url = panel.url,
              TextFileEncoding.allCases.indices.contains(encodingPicker.indexOfSelectedItem) else { return nil }
        let destination = try destinationDelegate.choice(for: url)
        return SaveRequest(url: destination.url, encoding: TextFileEncoding.allCases[encodingPicker.indexOfSelectedItem],
                           expectedSnapshot: destination.expectedSnapshot)
    }
}
