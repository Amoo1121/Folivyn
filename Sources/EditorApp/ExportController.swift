import AppKit
import EditorCore
import EditorUI

/// A sheet keeps Save, Reload and Quit from implicitly accepting or discarding
/// the draft during export. Cancellation is cooperative until publication.
@MainActor
final class ExportController: NSObject {
    private let window: NSWindow
    private let progress = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 86),
                                   styleMask: [.titled], backing: .buffered, defer: false)
    private var worker: Task<Void, Error>?

    init(window: NSWindow) {
        self.window = window
        super.init()
    }

    @discardableResult
    func run(_ export: DocumentExport, successMessage: String? = nil) -> Task<Void, Never> {
        let label = NSTextField(labelWithString: L10n.text(.exportInProgress))
        let cancel = NSButton(title: L10n.text(.cancel), target: self, action: #selector(cancelExport(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let row = NSStackView(views: [spinner, label, cancel])
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        let content = progress.contentView!
        content.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            row.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        window.beginSheet(progress)
        let task = Task.detached(priority: .userInitiated) { try export.write() }
        worker = task
        return Task { @MainActor in
            let result = await task.result
            worker = nil
            window.endSheet(progress)
            progress.orderOut(nil)
            let alert = NSAlert()
            switch result {
            case .success:
                alert.messageText = L10n.format(.exportComplete, export.url.lastPathComponent)
                alert.informativeText = successMessage ?? L10n.format(.exportUnchanged, DocumentFile.maximumReadBytes / 1_024 / 1_024)
                alert.alertStyle = .informational
            case .failure(is CancellationError):
                return
            case .failure(DocumentFileError.externalConflict):
                alert.messageText = L10n.text(.copyLocationTitle)
                alert.informativeText = L10n.text(.exportNewName)
            case .failure(let error):
                alert.messageText = L10n.text(.operationFailed)
                alert.informativeText = error.localizedDescription
            }
            alert.addButton(withTitle: L10n.text(.ok))
            _ = await alert.beginSheetModal(for: window)
        }
    }

    @objc private func cancelExport(_ sender: NSButton) {
        sender.isEnabled = false
        worker?.cancel()
    }
}
