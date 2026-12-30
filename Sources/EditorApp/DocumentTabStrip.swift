import AppKit
import EditorUI

/// The tab view still owns the installed document views and responder chain.
/// This strip only renders lightweight menu snapshots and routes actions by ID.
@MainActor
final class DocumentTabStrip: NSView {
    private let viewport = NSScrollView()
    private let track = NSView()
    private let add: SymbolButton
    private let list: SymbolButton
    private weak var documents: DocumentTabs?
    private var entries: [UUID: Entry] = [:]
    private var order = [UUID]()
    private var version: UInt64?
    private(set) var selected: UUID?
    var onClose: ((UUID) -> Void)?
    private var revealCurrent = false
    private var lastWidth: CGFloat = 0
    var tabCount: Int { order.count }
    var overflows: Bool { !list.isHidden }
    var visibleTabs: [UUID] {
        order.filter { id in entries[id].map { viewport.documentVisibleRect.contains($0.frame) } ?? false }
    }

    init(documents: DocumentTabs, target: EditorApplication) {
        self.documents = documents
        add = SymbolButton("plus", label: L10n.text(.new), shortcut: "⌘N", size: 26,
                           target: target, action: #selector(EditorApplication.newDocument))
        list = SymbolButton("chevron.down", label: L10n.text(.allTabs), size: 26, glyphSize: 11)
        super.init(frame: .zero)
        list.target = self
        list.action = #selector(showAll)
        list.isHidden = true
        viewport.drawsBackground = false
        viewport.contentView.drawsBackground = false
        viewport.automaticallyAdjustsContentInsets = false
        viewport.hasVerticalScroller = false
        viewport.hasHorizontalScroller = false
        viewport.horizontalScrollElasticity = .none
        viewport.verticalScrollElasticity = .none
        viewport.documentView = track
        viewport.borderType = .noBorder
        track.setAccessibilityElement(true)
        track.setAccessibilityRole(.tabGroup)
        track.setAccessibilityLabel(L10n.text(.tabsMenu))
        for view in [viewport, add, list] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update() {
        guard let documents else { return }
        let next = documents.current?.id
        guard version != documents.version || next != selected else { return }
        if version != documents.version {
            let tabs = documents.tabs
            let ids = tabs.map(\.id)
            let orderChanged = ids != order
            if orderChanged {
                let keeping = Set(ids)
                for id in order where !keeping.contains(id) {
                    entries.removeValue(forKey: id)?.removeFromSuperview()
                }
                order = ids
                revealCurrent = true
            }
            for tab in tabs {
                let entry = entries[tab.id] ?? Entry(tab: tab)
                if entry.superview == nil {
                    entry.activate = { [weak documents] id in documents?.focus(id) }
                    entry.close = { [weak self] id in self?.onClose?(id) }
                    entries[tab.id] = entry
                    track.addSubview(entry)
                }
                entry.update(tab)
            }
            if orderChanged {
                // Keyboard focus and VoiceOver should follow the visual order.
                track.subviews = order.compactMap { entries[$0] }
            }
            version = documents.version
        }
        if selected != next { revealCurrent = true }
        selected = next
        for (id, entry) in entries { entry.selected = id == next }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        var end: CGFloat = 0
        for id in order {
            guard let entry = entries[id] else { continue }
            let frame = NSRect(x: end, y: 0, width: entry.desiredWidth, height: height)
            // Save As can widen this tab or disambiguate an earlier name.
            // A dirty badge change should preserve a manual scroll.
            if id == selected, entry.frame != frame { revealCurrent = true }
            entry.frame = frame
            end = entry.frame.maxX + 2
        }
        let overflow = end + 49 > bounds.width
        let width = max(0, min(bounds.width - (overflow ? 79 : 49), end))
        let wasOverflowing = overflows
        list.isHidden = !overflow
        add.frame.origin = NSPoint(x: 13 + width, y: floor((height - add.size) / 2))
        list.frame.origin = NSPoint(x: add.frame.maxX + 3, y: add.frame.minY)
        viewport.frame = NSRect(x: 8, y: 0, width: width, height: height)
        track.frame = NSRect(x: 0, y: 0, width: max(width, end), height: height)
        if !overflow {
            viewport.contentView.scroll(to: .zero)
        } else if revealCurrent || lastWidth != bounds.width || !wasOverflowing,
                  let selected, let entry = entries[selected] {
            track.scrollToVisible(entry.frame)
        }
        lastWidth = bounds.width
        revealCurrent = false
    }

    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.chrome.setFill()
        bounds.fill()
        EditorTheme.rule.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    @objc private func showAll() {
        guard let documents, documents.canNavigate() else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for id in order {
            guard let tab = entries[id]?.tab else { continue }
            let item = menu.addItem(withTitle: tab.title + (tab.dirty ? " •" : ""),
                                    action: #selector(choose(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            item.state = id == selected ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: list)
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { documents?.focus(id) }
    }
}

@MainActor
private final class Entry: NSView {
    private(set) var tab: DocumentTabs.Tab
    private let button = NSButton()
    private let dismiss = SymbolButton("xmark", label: "", size: 19, glyphSize: 10)
    private var tracking: NSTrackingArea?
    private var hover = false { didSet { updateClose(); needsDisplay = true } }
    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            button.state = selected ? .on : .off
            button.setAccessibilitySelected(selected)
            updateClose()
            needsDisplay = true
        }
    }
    var activate: ((UUID) -> Void)?
    var close: ((UUID) -> Void)?
    private var symbol: NSImage?
    private var tint = EditorTheme.secondary
    private var label = NSAttributedString(string: "")
    private(set) var desiredWidth: CGFloat = 128

    init(tab: DocumentTabs.Tab) {
        self.tab = tab
        super.init(frame: .zero)
        clipsToBounds = true
        button.setButtonType(.momentaryChange)
        button.isBordered = false
        button.isTransparent = true
        button.target = self
        button.action = #selector(selectTab)
        button.setAccessibilityRole(.radioButton)
        button.setAccessibilitySubrole(.tabButtonSubrole)
        dismiss.target = self
        dismiss.action = #selector(closeTab)
        addSubview(button)
        addSubview(dismiss)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(_ next: DocumentTabs.Tab) {
        guard next != tab else { return }
        tab = next
        configure()
    }

    private func configure() {
        let (name, color) = EditorSymbol.file(tab.url, readOnly: tab.readOnly)
        symbol = EditorSymbol.image(name, size: 13)
        tint = color
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        label = NSAttributedString(string: tab.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .paragraphStyle: style
        ])
        desiredWidth = ceil(min(238, max(124, label.size().width + 68)))
        let title = tab.title + (tab.dirty ? " · " + L10n.text(.unsaved) : "")
        button.title = title
        button.setAccessibilityLabel(title)
        button.toolTip = tab.url.map { FileDisplay.sanitized($0.path) } ?? title
        dismiss.setLabel(L10n.format(.closeNamedTab, tab.title))
        updateClose()
        needsDisplay = true
    }

    private func updateClose() {
        dismiss.isHidden = !selected && !hover && !tab.dirty
        dismiss.showsDot = tab.dirty && !hover
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        super.updateTrackingAreas()
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }

    override func layout() {
        super.layout()
        button.frame = bounds
        dismiss.frame.origin = NSPoint(x: bounds.maxX - 26, y: floor((bounds.height - dismiss.size) / 2))
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            EditorTheme.paper.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: -9, width: bounds.width, height: bounds.height + 4),
                         xRadius: 9, yRadius: 9).fill()
            EditorTheme.accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: 13, y: 0, width: bounds.width - 26, height: 2),
                         xRadius: 1, yRadius: 1).fill()
        } else if hover {
            EditorTheme.hover.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 4), xRadius: 7, yRadius: 7).fill()
        } else {
            EditorTheme.rule.setFill()
            NSRect(x: bounds.maxX - 1, y: 11, width: 1, height: bounds.height - 22).fill()
        }
        if let symbol {
            let factor = min(16 / symbol.size.width, 16 / symbol.size.height, 1)
            let rect = NSRect(x: 12, y: floor(bounds.midY - symbol.size.height * factor / 2),
                              width: symbol.size.width * factor, height: symbol.size.height * factor)
            EditorSymbol.draw(symbol, in: rect, color: tint)
        }
        let text = NSMutableAttributedString(attributedString: label)
        text.addAttribute(.foregroundColor, value: selected ? EditorTheme.ink : EditorTheme.secondary,
                          range: NSRange(location: 0, length: text.length))
        text.draw(in: NSRect(x: 34, y: floor(bounds.midY - label.size().height / 2),
                             width: bounds.width - 64, height: ceil(label.size().height)))
    }

    @objc private func selectTab() { activate?(tab.id) }
    @objc private func closeTab() { close?(tab.id) }
}
