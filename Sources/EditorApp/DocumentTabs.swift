import AppKit
import EditorUI

/// Owns tab order for the native strip, menu and shortcuts. Menu rows keep
/// identifiers, never sessions, and never ask other tabs to compare their text.
@MainActor
final class DocumentTabs: NSObject, NSMenuItemValidation {
    let view = NSTabView()
    let menu = NSMenu(title: L10n.text(.tabsMenu))
    private(set) var sessions: [EditorSession] = []
    var current: EditorSession? { sessions.first { $0.item === view.selectedTabViewItem } }
    var canNavigate: () -> Bool = { true }
    private(set) var version: UInt64 = 0

    struct Tab: Equatable {
        let id: UUID
        let title: String
        let url: URL?
        let readOnly: Bool
        let dirty: Bool
    }

    var tabs: [Tab] {
        sessions.compactMap { session in
            guard let row = rows[session.id] else { return nil }
            return Tab(id: session.id, title: row.title, url: session.formatURL,
                       readOnly: session.isReadOnly, dirty: row.dirty)
        }
    }

    private struct Row {
        let name: String
        let url: URL?
        let title: String
        let item: NSMenuItem
        var dirty: Bool
    }
    private var rows: [UUID: Row] = [:]
    private weak var launchTab: EditorSession?

    func isEmptyLaunchTab(_ session: EditorSession) -> Bool {
        session === launchTab && sessions.count == 1 && current === session &&
            session.documentURL == nil && session.revision == 0 && session.languageOverride == nil &&
            session.textView.textStorage?.length == 0 && DocumentOperations.isReady(session)
    }

    override init() {
        super.init()
        for (title, key, offset) in [(L10n.Key.previousTab, "[", -1), (.nextTab, "]", 1)] {
            let item = menu.addItem(withTitle: L10n.text(title), action: #selector(cycle(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = [.command, .shift]
            item.target = self
            item.tag = offset
        }
        menu.addItem(.separator())
    }

    func add(_ session: EditorSession, select: Bool = true, isLaunchTab: Bool = false) {
        guard rows[session.id] == nil else { return }
        // Only the first foreground open, import or restoration can reuse
        // the placeholder. New, even if later closed, makes both tabs real.
        if select, session.documentURL != nil || session.requiresNewFile,
           let empty = launchTab, isEmptyLaunchTab(empty), !empty.dirty {
            remove(empty)
        }
        launchTab = isLaunchTab && sessions.isEmpty ? session : nil
        sessions.append(session)
        rebuild()
        view.addTabViewItem(session.item)
        if select { view.selectTabViewItem(session.item) }
    }

    func remove(_ session: EditorSession) {
        guard let index = sessions.firstIndex(where: { $0 === session }) else { return }
        if launchTab === session { launchTab = nil }
        session.detach()
        sessions.remove(at: index)
        rebuild()
        view.removeTabViewItem(session.item)
    }

    func update(_ session: EditorSession, dirty: Bool) {
        guard let row = rows[session.id] else { return }
        if row.url != session.documentURL || row.name != session.name {
            rows[session.id]?.dirty = dirty
            rebuild()
        } else if row.dirty != dirty {
            version &+= 1
            rows[session.id]?.dirty = dirty
            let label = row.title + (dirty ? " •" : "")
            row.item.title = label
            session.item.label = label
        }
    }

    func title(for session: EditorSession) -> String {
        rows[session.id]?.title ?? FileDisplay.singleLine(session.name)
    }

    private func rebuild() {
        version &+= 1
        for row in rows.values { menu.removeItem(row.item) }
        let previous = rows
        rows.removeAll(keepingCapacity: true)
        let titles = FileDisplay.titles(sessions.map { ($0.name, $0.documentURL) })
        for (index, session) in sessions.enumerated() {
            let title = titles[index]
            let dirty = previous[session.id]?.dirty ?? session.dirty
            let label = title + (dirty ? " •" : "")
            let item = menu.addItem(withTitle: label, action: #selector(select(_:)),
                                    keyEquivalent: index < 9 ? String(index + 1) : "")
            item.target = self
            item.representedObject = session.id
            item.toolTip = session.documentURL.map { FileDisplay.sanitized($0.path) }
            session.item.toolTip = item.toolTip
            if session.item.label != label { session.item.label = label }
            rows[session.id] = Row(name: session.name, url: session.documentURL, title: title, item: item, dirty: dirty)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.menu === menu else { return false }
        if item.action == #selector(cycle(_:)) { return sessions.count > 1 && canNavigate() }
        guard let id = item.representedObject as? UUID, rows[id]?.item === item else { return false }
        item.state = id == (view.selectedTabViewItem?.identifier as? UUID) ? .on : .off
        return canNavigate()
    }

    @objc func select(_ item: NSMenuItem) {
        guard validateMenuItem(item), let id = item.representedObject as? UUID,
              let session = sessions.first(where: { $0.id == id }) else { return }
        view.selectTabViewItem(session.item)
    }

    func focus(_ id: UUID) {
        guard canNavigate(), let session = sessions.first(where: { $0.id == id }) else { return }
        if session === current {
            view.window?.makeFirstResponder(session.presentation?.preferredResponder)
        } else {
            view.selectTabViewItem(session.item)
        }
    }

    @objc func cycle(_ item: NSMenuItem) {
        guard validateMenuItem(item), let current,
              let index = sessions.firstIndex(where: { $0 === current }) else { return }
        view.selectTabViewItem(sessions[(index + item.tag + sessions.count) % sessions.count].item)
    }
}
