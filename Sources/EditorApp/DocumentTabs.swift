import AppKit
import EditorUI

/// Owns tab order for the native strip, menu and shortcuts. Menu rows keep
/// identifiers, never sessions, and never ask other tabs to compare their text.
@MainActor
final class DocumentTabs: NSObject, NSMenuItemValidation, NSTabViewDelegate {
    let view = NSTabView()
    let menu = NSMenu(title: L10n.text(.tabsMenu))
    private(set) var sessions: [EditorSession] = []
    var current: EditorSession? { sessions.first { $0.item === view.selectedTabViewItem } }
    var canNavigate: () -> Bool = { true }
    var didReorder: (() -> Void)?
    var didSelect: (() -> Void)?
    private(set) var version: UInt64 = 0

    struct Tab: Equatable {
        let id: UUID
        let title: String
        let documentURL: URL?
        let formatURL: URL?
        let readOnly: Bool
        var dirty: Bool
        var diskChanged: Bool

        var menuTitle: String {
            title + (dirty ? " •" : "") + (diskChanged ? " — " + L10n.text(.changedOnDisk) : "")
        }
        var accessibilityTitle: String {
            title + (dirty ? " · " + L10n.text(.unsaved) : "") +
                (diskChanged ? " · " + L10n.text(.changedOnDisk) : "")
        }
        var toolTip: String? {
            guard let documentURL else { return nil }
            let path = FileDisplay.sanitized(documentURL.path)
            return diskChanged ? path + "\n" + L10n.text(.diskChanged) : path
        }
    }

    var tabs: [Tab] { sessions.compactMap { rows[$0.id]?.tab } }
    func tab(_ id: UUID) -> Tab? { rows[id]?.tab }

    private struct Row {
        let created: UInt64
        let name: String
        let item: NSMenuItem
        var tab: Tab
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
        view.delegate = self
        for (title, key, offset) in [(L10n.Key.previousTab, "[", -1), (.nextTab, "]", 1)] {
            let item = menu.addItem(withTitle: L10n.text(title), action: #selector(cycle(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = [.command, .shift]
            item.target = self
            item.tag = offset
        }
        menu.addItem(.separator())
        for (title, offset) in [(L10n.Key.moveTabLeft, -1), (.moveTabRight, 1)] {
            let item = menu.addItem(withTitle: L10n.text(title), action: #selector(moveCurrent(_:)), keyEquivalent: "")
            item.target = self
            item.tag = offset
        }
        menu.addItem(.separator())
    }

    func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        current?.presentation?.rememberReadingPosition()
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        didSelect?()
        current?.presentation?.restoreReadingPosition()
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
        guard var row = rows[session.id] else { return }
        if row.tab.documentURL != session.documentURL || row.name != session.name {
            rows[session.id]?.tab.dirty = dirty
            rebuild()
        } else if row.tab.dirty != dirty || row.tab.diskChanged != session.diskChanged {
            version &+= 1
            row.tab.dirty = dirty
            row.tab.diskChanged = session.diskChanged
            rows[session.id] = row
            row.item.title = row.tab.menuTitle
            row.item.toolTip = row.tab.toolTip
            session.item.label = row.item.title
            session.item.toolTip = row.item.toolTip
        }
    }

    func title(for session: EditorSession) -> String {
        rows[session.id]?.tab.title ?? FileDisplay.singleLine(session.name)
    }

    var canReorder: Bool {
        guard sessions.count > 1, canNavigate(), let current else { return false }
        return !current.lineEditPending && !current.textView.hasMarkedText() &&
            current.presentation?.csv?.hasPendingCellEdit != true
    }

    /// Move to a final zero-based position. Replacing tabViewItems causes
    /// AppKit to select other documents and detach the live text responder.
    /// When moving the active tab, shift its inactive neighbours instead.
    @discardableResult
    func move(_ id: UUID, to destination: Int) -> Bool {
        guard canReorder, sessions.indices.contains(destination),
              let from = sessions.firstIndex(where: { $0.id == id }), from != destination else { return false }
        let movingCurrent = sessions[from] === current
        let sourceIndex = movingCurrent ? destination : from
        let targetIndex = movingCurrent ? from : destination
        for _ in 0..<(movingCurrent ? abs(destination - from) : 1) {
            let session = sessions.remove(at: sourceIndex)
            sessions.insert(session, at: targetIndex)
            view.removeTabViewItem(session.item)
            view.insertTabViewItem(session.item, at: targetIndex)
        }
        rebuild()
        didReorder?()
        return true
    }

    private func destination(for item: NSMenuItem) -> Int? {
        guard canReorder, let current, let index = sessions.firstIndex(where: { $0 === current }),
              item.tag == -1 || item.tag == 1, sessions.indices.contains(index + item.tag) else { return nil }
        return index + item.tag
    }

    @objc private func moveCurrent(_ item: NSMenuItem) {
        guard item.menu === menu, let target = destination(for: item), let current else { return }
        move(current.id, to: target)
    }

    private func rebuild() {
        version &+= 1
        for row in rows.values { menu.removeItem(row.item) }
        let previous = rows
        rows.removeAll(keepingCapacity: true)
        // Untitled (1) must keep its name when dragged past Untitled (2).
        let creationOrder = sessions.sorted {
            (previous[$0.id]?.created ?? version) < (previous[$1.id]?.created ?? version)
        }
        let titles = FileDisplay.titles(creationOrder.map { ($0.name, $0.documentURL) })
        let labels = Dictionary(uniqueKeysWithValues: zip(creationOrder.map(\.id), titles))
        for (index, session) in sessions.enumerated() {
            let title = labels[session.id] ?? FileDisplay.singleLine(session.name)
            let tab = Tab(id: session.id, title: title, documentURL: session.documentURL,
                          formatURL: session.formatURL, readOnly: session.isReadOnly,
                          dirty: previous[session.id]?.tab.dirty ?? session.dirty, diskChanged: session.diskChanged)
            let item = menu.addItem(withTitle: tab.menuTitle, action: #selector(select(_:)),
                                    keyEquivalent: index < 9 ? String(index + 1) : "")
            item.target = self
            item.representedObject = session.id
            item.toolTip = tab.toolTip
            session.item.toolTip = item.toolTip
            if session.item.label != item.title { session.item.label = item.title }
            rows[session.id] = Row(created: previous[session.id]?.created ?? version, name: session.name,
                                   item: item, tab: tab)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.menu === menu else { return false }
        if item.action == #selector(cycle(_:)) { return sessions.count > 1 && canNavigate() }
        if item.action == #selector(moveCurrent(_:)) { return destination(for: item) != nil }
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
