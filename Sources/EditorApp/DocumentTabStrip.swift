import AppKit
import EditorUI

/// The tab view still owns the installed document views and responder chain.
/// This strip only renders lightweight menu snapshots and routes actions by ID.
@MainActor
final class DocumentTabStrip: NSView {
    private let viewport = NSScrollView()
    private let track = NSView()
    private let marker = InsertionMarker()
    private let add: SymbolButton
    private let list: SymbolButton
    private weak var documents: DocumentTabs?
    private var entries: [UUID: Entry] = [:]
    private var order = [UUID]()
    private var version: UInt64?
    private(set) var selected: UUID?
    let context: TabContextMenu
    private var revealCurrent = false
    private var lastWidth: CGFloat = 0
    var tabCount: Int { order.count }
    var overflows: Bool { !list.isHidden }
    var visibleTabs: [UUID] {
        order.filter { id in entries[id].map { viewport.documentVisibleRect.contains($0.frame) } ?? false }
    }

    init(documents: DocumentTabs, target: EditorApplication) {
        self.documents = documents
        context = TabContextMenu(documents: documents)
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
        marker.isHidden = true
        marker.setAccessibilityElement(false)
        for view in [viewport, add, list, marker] { addSubview(view) }
        registerForDraggedTypes([Entry.dragType])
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
                let entry = entries[tab.id] ?? Entry(tab: tab, context: context)
                if entry.superview == nil {
                    entry.activate = { [weak documents] id in documents?.focus(id) }
                    entry.canDrag = { [weak documents] in documents?.canReorder == true }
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
        // Use the side padding before hiding an otherwise readable tab.
        // Keep normal spacing if the tab list will be needed either way.
        let natural = entries.values.reduce(CGFloat(49)) { $0 + $1.desiredWidth + 2 }
        let compact = natural > bounds.width && natural - CGFloat(order.count) * Entry.trim <= bounds.width
        var end: CGFloat = 0
        for id in order {
            guard let entry = entries[id] else { continue }
            entry.compact = compact
            let width = entry.desiredWidth - (compact ? Entry.trim : 0)
            let frame = NSRect(x: end, y: 0, width: width, height: height)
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
            let item = menu.addItem(withTitle: tab.menuTitle,
                                    action: #selector(choose(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            item.toolTip = tab.toolTip
            item.state = id == selected ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: list)
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { documents?.focus(id) }
    }

    /// Each half of a tab represents the gap on that side. The final
    /// position excludes the dragged tab, even when it is offscreen.
    func dropTarget(for id: UUID, at point: NSPoint) -> (index: Int, markerX: CGFloat)? {
        guard bounds.contains(point), let from = order.firstIndex(of: id),
              let last = order.last.flatMap({ entries[$0] }) else { return nil }
        let x = track.convert(point, from: self).x
        let gap = order.firstIndex { (entries[$0]?.frame.midX ?? 0) > x } ?? order.count
        let index = gap > from ? gap - 1 : gap
        guard index != from else { return nil }
        let edge = gap == order.count ? last.frame.maxX + 1 : (entries[order[gap]]?.frame.minX ?? 0) - 1
        return (index, convert(NSPoint(x: edge, y: 0), from: track).x)
    }

    private func proposal(_ sender: NSDraggingInfo, scroll: Bool) -> (id: UUID, index: Int)? {
        guard let source = sender.draggingSource as? Entry, entries[source.tab.id] === source,
              sender.draggingSourceOperationMask.contains(.move), documents?.canReorder == true else { return nil }
        let point = convert(sender.draggingLocation, from: nil)
        if scroll, overflows, bounds.contains(point) {
            let clip = viewport.contentView
            let delta: CGFloat = point.x < viewport.frame.minX + 20 ? -10 : point.x > viewport.frame.maxX - 20 ? 10 : 0
            if delta != 0 {
                clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: delta, dy: 0)).origin)
                viewport.reflectScrolledClipView(clip)
            }
        }
        guard let target = dropTarget(for: source.tab.id, at: point) else { return nil }
        let x = max(viewport.frame.minX, min(target.markerX, viewport.frame.maxX))
        marker.frame = NSRect(x: x.rounded() - 2, y: 5, width: 4, height: bounds.height - 10)
        return (source.tab.id, target.index)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        marker.isHidden = proposal(sender, scroll: true) == nil
        return marker.isHidden ? [] : .move
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        proposal(sender, scroll: false) != nil
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { marker.isHidden = true }
    override func draggingEnded(_ sender: NSDraggingInfo) { marker.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        marker.isHidden = true
        guard let target = proposal(sender, scroll: false) else { return false }
        return documents?.move(target.id, to: target.index) == true
    }
}

@MainActor
private final class InsertionMarker: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.accent.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0), xRadius: 1.5, yRadius: 1.5).fill()
    }
}

@MainActor
private final class Entry: NSView, NSDraggingSource {
    static let dragType = NSPasteboard.PasteboardType("io.github.amoo1121.Folivyn.tab")
    static let trim: CGFloat = 8
    var compact = false {
        didSet {
            guard compact != oldValue else { return }
            needsLayout = true
            needsDisplay = true
        }
    }
    private(set) var tab: DocumentTabs.Tab
    private let button = TabButton()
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
    private weak var context: TabContextMenu?
    var canDrag: (() -> Bool)?
    private var symbol: NSImage?
    private var label = NSAttributedString(string: "")
    private(set) var desiredWidth: CGFloat = 128

    init(tab: DocumentTabs.Tab, context: TabContextMenu) {
        self.tab = tab
        self.context = context
        super.init(frame: .zero)
        button.makeMenu = { [weak context, id = tab.id] in context?.make(for: id) }
        clipsToBounds = true
        button.setButtonType(.momentaryChange)
        button.isBordered = false
        button.isTransparent = true
        button.target = self
        button.action = #selector(selectTab)
        button.setAccessibilityRole(.radioButton)
        button.setAccessibilitySubrole(.tabButtonSubrole)
        let pan = NSPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.delaysPrimaryMouseButtonEvents = true
        button.addGestureRecognizer(pan)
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
        let name = EditorSymbol.file(tab.formatURL, readOnly: tab.readOnly)
        symbol = EditorSymbol.image(tab.diskChanged ? "exclamationmark.triangle.fill" : name, size: 13)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        label = NSAttributedString(string: tab.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .paragraphStyle: style
        ])
        desiredWidth = ceil(min(238, max(124, label.size().width + 68)))
        let title = tab.accessibilityTitle
        button.title = title
        button.setAccessibilityLabel(title)
        button.toolTip = tab.toolTip ?? title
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
        dismiss.frame.origin = NSPoint(x: bounds.maxX - (compact ? 23 : 26), y: floor((bounds.height - dismiss.size) / 2))
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            EditorTheme.paper.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: -5, width: bounds.width, height: bounds.height),
                         xRadius: 5, yRadius: 5).fill()
            EditorTheme.accent.setFill()
            NSRect(x: 13, y: 0, width: bounds.width - 26, height: 2).fill()
        } else if hover {
            EditorTheme.hover.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 4), xRadius: 4, yRadius: 4).fill()
        } else {
            EditorTheme.rule.setFill()
            NSRect(x: bounds.maxX - 1, y: 11, width: 1, height: bounds.height - 22).fill()
        }
        if let symbol {
            let factor = min(16 / symbol.size.width, 16 / symbol.size.height, 1)
            let rect = NSRect(x: compact ? 9 : 12, y: floor(bounds.midY - symbol.size.height * factor / 2),
                              width: symbol.size.width * factor, height: symbol.size.height * factor)
            let tint = tab.diskChanged ? EditorTheme.warning : (selected ? EditorTheme.ink : EditorTheme.secondary)
            EditorSymbol.draw(symbol, in: rect, color: tint)
        }
        let text = NSMutableAttributedString(attributedString: label)
        text.addAttribute(.foregroundColor, value: selected ? EditorTheme.ink : EditorTheme.secondary,
                          range: NSRange(location: 0, length: text.length))
        text.draw(in: NSRect(x: compact ? 29 : 34, y: floor(bounds.midY - label.size().height / 2),
                             width: bounds.width - 64 + (compact ? Self.trim : 0), height: ceil(label.size().height)))
    }

    @objc private func selectTab() { activate?(tab.id) }
    @objc private func closeTab() { context?.close?(tab.id) }

    @objc private func drag(_ gesture: NSPanGestureRecognizer) {
        guard gesture.state == .began, canDrag?() == true, let event = window?.currentEvent,
              let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds, to: bitmap)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(bitmap)
        // Only the local source identifies the document. Nothing on the drag
        // pasteboard should be usable as a file URL, text or a persistent ID.
        let token = NSPasteboardItem()
        token.setData(Data(), forType: Self.dragType)
        let item = NSDraggingItem(pasteboardWriter: token)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
        alphaValue = 0.4
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        alphaValue = 1
    }
}
