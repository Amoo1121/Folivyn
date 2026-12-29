import AppKit
import EditorCore
import EditorUI

/// Collect the user's destination and encoding. Only the file operation
/// decides whether the resulting document becomes the tab's baseline.
@MainActor
enum DocumentSavePanel {
    enum Purpose { case save, reloadCopy, export }

    static var untitledName: String { L10n.text(.untitled) + ".txt" }

    static func copyName(_ original: String) -> String {
        let name = original as NSString
        let base = L10n.format(.exportName, name.deletingPathExtension)
        return name.pathExtension.isEmpty ? base : base + "." + name.pathExtension
    }

    static func choose(for session: EditorSession, purpose: Purpose, encoding: TextFileEncoding) throws -> SaveRequest? {
        let panel = NSSavePanel()
        let destinationDelegate = SaveDestinationPanelDelegate()
        if purpose != .export { panel.delegate = destinationDelegate }
        let name = session.file?.url.lastPathComponent ?? (session.recoveryOriginPath != nil ? session.name : untitledName)
        panel.nameFieldStringValue = purpose == .save ? name : copyName(name)
        panel.directoryURL = session.file?.url.deletingLastPathComponent()
        switch purpose {
        case .save:
            panel.title = L10n.text(.saveTitle)
            if session.requiresNewFile { panel.message = L10n.text(.draftNewFile) }
        case .reloadCopy: panel.title = L10n.text(.saveCopyTitle)
        case .export:
            panel.title = L10n.text(.exportCopy)
            panel.message = L10n.text(.exportMessage)
            panel.prompt = L10n.text(.exportPrompt)
        }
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
        let selected = TextFileEncoding.allCases[encodingPicker.indexOfSelectedItem]
        if purpose == .export {
            // Never resolve a link in the filename or adopt overwrite consent
            // from a native Replace prompt. The writer enforces a new name.
            let target = try LocalDocumentURL.destination(url, followingFinalLink: false)
            return SaveRequest(url: target, encoding: selected, expectedSnapshot: nil)
        }
        let destination = try destinationDelegate.choice(for: url)
        return SaveRequest(url: destination.url, encoding: selected, expectedSnapshot: destination.expectedSnapshot)
    }
}
