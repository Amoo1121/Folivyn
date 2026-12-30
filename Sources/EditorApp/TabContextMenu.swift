import AppKit
import EditorUI

/// A menu may stay open while a save completes or another file arrives.
/// Bind actions to the original tab and verify its location on invocation.
@MainActor
final class TabContextMenu: NSObject {
    private weak var documents: DocumentTabs?
    private let pasteboard: () -> NSPasteboard
    private let reveal: (URL) -> Void
    var close: ((UUID) -> Void)?

    init(documents: DocumentTabs, pasteboard: @escaping () -> NSPasteboard = { .general },
         reveal: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }) {
        self.documents = documents
        self.pasteboard = pasteboard
        self.reveal = reveal
    }

    private struct Target {
        let id: UUID
        let url: URL?
    }

    func make(for id: UUID) -> NSMenu? {
        guard let documents, documents.canNavigate(), let tab = documents.tab(id) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let target = Target(id: id, url: tab.documentURL)
        func add(_ title: L10n.Key, symbol: String, action: Selector) {
            let item = menu.addItem(withTitle: L10n.text(title), action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = target
            item.image = EditorSymbol.image(symbol, size: 13)
        }
        if tab.documentURL != nil {
            add(.revealInFinder, symbol: "folder", action: #selector(revealFile(_:)))
            add(.copyFilePath, symbol: "doc.on.doc", action: #selector(copyPath(_:)))
            add(.copyFileName, symbol: "doc.text", action: #selector(copyName(_:)))
            menu.addItem(.separator())
        }
        add(.closeTab, symbol: "xmark", action: #selector(closeTab(_:)))
        return menu
    }

    private func target(_ item: NSMenuItem) -> Target? {
        guard let documents, documents.canNavigate(), let target = item.representedObject as? Target,
              let tab = documents.tab(target.id), tab.documentURL == target.url else { return nil }
        return target
    }

    @objc private func revealFile(_ item: NSMenuItem) {
        if let url = target(item)?.url { reveal(url) }
    }

    @objc private func closeTab(_ item: NSMenuItem) {
        if let id = target(item)?.id { close?(id) }
    }

    @objc private func copyPath(_ item: NSMenuItem) {
        if let url = target(item)?.url { copyText(url.path) }
    }

    @objc private func copyName(_ item: NSMenuItem) {
        if let url = target(item)?.url { copyText(url.lastPathComponent) }
    }

    private func copyText(_ text: String) {
        let board = pasteboard()
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

@MainActor
final class TabButton: NSButton {
    var makeMenu: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
}
