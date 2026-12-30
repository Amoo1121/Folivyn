import AppKit
import EditorUI

@MainActor
final class JSONLabelCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var text = super.drawingRect(forBounds: rect)
        guard let font else { return text }
        let height = min(text.height, ceil(font.ascender - font.descender + font.leading + 1))
        text.origin.y += floor((text.height - height) / 2)
        text.size.height = height
        return text
    }
}

/// AppKit subtracts the full depth from the key width, which can turn the
/// rectangle negative and hide the disclosure button in deep documents.
/// Start with the native unindented bounds and move both controls together.
@MainActor
private final class JSONOutlineView: NSOutlineView {
    private let markerWidth: CGFloat = 18

    private func offset(for row: Int, cellWidth: CGFloat) -> CGFloat {
        let available = max(0, cellWidth - markerWidth - 84)
        let level = CGFloat(max(0, level(forRow: row)))
        return min(available, level * min(13, max(5, floor(available / 7))))
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, row >= 0, !frame.isEmpty else { return frame }
        let shift = min(frame.width, markerWidth + offset(for: row, cellWidth: frame.width))
        frame.origin.x += shift
        frame.size.width -= shift
        return frame
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        let marker = super.frameOfOutlineCell(atRow: row)
        guard row >= 0, !marker.isEmpty else { return marker }
        let cell = super.frameOfCell(atColumn: 0, row: row)
        return marker.offsetBy(dx: offset(for: row, cellWidth: cell.width), dy: 0)
    }
}

/// A single two-column inspector beside the source. Adapt to the actual pane,
/// including a user-dragged split and non-overlay macOS scroll bars.
@MainActor
final class JSONInspectorView: NSView {
    let scroll = NSScrollView()
    let search = NSSearchField()
    let outline: NSOutlineView = JSONOutlineView()
    let previous = NSButton()
    let next = NSButton()
    let copy = NSButton()
    let showError = NSButton()
    let status = NSTextField(labelWithString: "")
    let path = NSTextField(labelWithString: "")
    let notice = NSTextField(wrappingLabelWithString: "")
    private let topRule = StructureDivider()
    private let bottomRule = StructureDivider()
    private let noticeIcon = NSImageView()
    private var columnWidth: CGFloat = 0
    private var keyWidth: CGFloat?
    private var minimumValueWidth: CGFloat = 108
    private var sizing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = EditorTheme.paper
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged),
            name: NSView.frameDidChangeNotification, object: scroll.contentView)
        outline.style = .plain
        outline.rowHeight = 29
        outline.usesAutomaticRowHeights = false
        outline.intercellSpacing = .zero
        outline.indentationPerLevel = 0
        outline.backgroundColor = EditorTheme.paper
        outline.usesAlternatingRowBackgroundColors = false
        outline.allowsMultipleSelection = false
        outline.allowsColumnReordering = false
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .noColumnAutoresizing
        outline.setAccessibilityIdentifier("json-tree")
        path.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
        path.textColor = EditorTheme.accent
        path.lineBreakMode = .byTruncatingMiddle
        path.setAccessibilityIdentifier("json-pointer")
        path.isHidden = true
        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.lineBreakMode = .byTruncatingTail
        status.textColor = EditorTheme.secondary
        notice.font = .systemFont(ofSize: 13, weight: .medium)
        notice.alignment = .center
        notice.maximumNumberOfLines = 6
        notice.setAccessibilityIdentifier("json-notice")
        noticeIcon.setAccessibilityElement(false)
        noticeIcon.isHidden = true
        notice.isHidden = true
        for child in [scroll, topRule, bottomRule, search, previous, next, status,
                      path, copy, noticeIcon, notice, showError] {
            addSubview(child)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func displayNotice(_ text: String?, warning: Bool = false) {
        notice.stringValue = text ?? ""
        notice.toolTip = text
        notice.textColor = warning ? EditorTheme.warning : EditorTheme.secondary
        noticeIcon.contentTintColor = warning ? EditorTheme.warning : EditorTheme.accent
        noticeIcon.image = EditorSymbol.image(warning ? "exclamationmark.triangle" : "curlybraces", size: 25)
        noticeIcon.isHidden = text == nil
        notice.isHidden = text == nil
        scroll.isHidden = text != nil
        needsLayout = true
    }

    func rememberManualWidth(_ column: NSTableColumn) {
        guard !sizing, columnWidth > 0 else { return }
        // The clip can change width while AppKit tiles horizontal and vertical
        // scrollers. Do not undo deliberate user widening during that process.
        if column === outline.outlineTableColumn { keyWidth = column.width }
        else { minimumValueWidth = column.width }
    }

    @objc private func viewportChanged(_ note: Notification) { fitColumns() }

    private func fitColumns() {
        let width = floor(scroll.contentSize.width)
        guard !sizing, width > 0, width != columnWidth, outline.tableColumns.count == 2 else { return }
        sizing = true
        defer { sizing = false }
        columnWidth = width
        let first = keyWidth ?? max(118, min(max(144, (width * 0.47).rounded()), width - minimumValueWidth))
        outline.tableColumns[0].width = first
        outline.tableColumns[1].width = max(minimumValueWidth, width - first)
    }

    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.paper.setFill()
        bounds.fill()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let top = bounds.height
        guard width > 0, top > 0 else { return }
        search.frame = NSRect(x: 10, y: top - 34, width: max(0, width - 79), height: 26)
        previous.frame = NSRect(x: width - 66, y: top - 34, width: 27, height: 26)
        next.frame = NSRect(x: width - 37, y: top - 34, width: 27, height: 26)
        topRule.frame = NSRect(x: 0, y: top - 43, width: width, height: 1)

        let hasPath = !path.stringValue.isEmpty && notice.isHidden
        let footer: CGFloat = !notice.isHidden ? 0 : (hasPath ? 58 : 37)
        bottomRule.isHidden = !notice.isHidden
        bottomRule.frame = NSRect(x: 0, y: footer - 1, width: width, height: 1)
        scroll.frame = NSRect(x: 0, y: footer, width: width, height: max(0, top - footer - 43))
        fitColumns()
        path.isHidden = !hasPath
        path.frame = NSRect(x: 12, y: 33, width: max(0, width - 24), height: 18)
        let position: NSControl.ImagePosition = width > 380 ? .imageLeading : .imageOnly
        if copy.imagePosition != position { copy.imagePosition = position }
        let buttonWidth = copy.isHidden ? 0 : ceil(copy.intrinsicContentSize.width) + 6
        copy.frame = NSRect(x: width - 10 - buttonWidth, y: 5, width: buttonWidth, height: 24)
        status.frame = NSRect(x: 10, y: 8, width: max(0, width - 26 - buttonWidth), height: 18)
        status.toolTip = status.stringValue
        if !notice.isHidden {
            let available = max(1, min(width - 28, 360))
            notice.preferredMaxLayoutWidth = available
            let height = min(104, ceil(notice.intrinsicContentSize.height) + 6)
            let center = scroll.frame.midY + (showError.isHidden ? -17 : 0)
            notice.frame = NSRect(x: (width - available) / 2, y: center - height / 2, width: available, height: height)
            noticeIcon.frame = NSRect(x: width / 2 - 17, y: notice.frame.maxY + 6, width: 34, height: 34)
            let action = min(available, ceil(showError.intrinsicContentSize.width) + 8)
            showError.frame = NSRect(x: (width - action) / 2, y: notice.frame.minY - 35, width: action, height: 26)
        }
    }
}
