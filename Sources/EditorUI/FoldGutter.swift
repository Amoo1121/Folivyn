import AppKit

/// Geometry is derived from the first visual row of each visible paragraph.
/// Wrapped continuations never receive a second arrow or a line over text.
extension FoldingTextView {
    struct FoldRow {
        let index: Int
        let frame: NSRect
        let isSingleLine: Bool
        let firstRow: NSTextLineFragment

        /// Use TextKit's shaped whitespace positions, including real tab stops.
        /// Do not ask for a location in a wrapped continuation.
        func guideColumn(at indent: Int) -> CGFloat? {
            guard indent >= 0, indent < firstRow.characterRange.length else { return nil }
            let start = firstRow.locationForCharacter(at: indent).x
            let next = firstRow.locationForCharacter(at: indent + 1).x
            guard next > start else { return nil }
            return frame.minX + start + min(3.5, (next - start) / 2)
        }

        var buttonFrame: NSRect {
            NSRect(x: 2, y: frame.midY - min(10, frame.height / 2), width: 20, height: min(20, frame.height))
        }
    }

    func visibleFoldRows() -> [FoldRow] {
        guard let map = foldMap, let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return [] }
        let origin = textContainerOrigin
        let clip = visibleRect.intersection(bounds)
        guard !clip.isEmpty else { return [] }
        let start = content.documentRange.location
        let end = content.offset(from: start, to: viewport.endLocation)
        var rows = [FoldRow]()
        var visited = 0
        layout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard visited < 2_048 else { return false }
            visited += 1
            let offset = content.offset(from: start, to: fragment.rangeInElement.location)
            guard offset <= end else { return false }
            guard fragment.state == .layoutAvailable, let line = fragment.textLineFragments.first,
                  line.characterRange.location == 0, let index = map.line(atOffset: offset),
                  map.lines[index].start == offset else { return true }
            let fragmentFrame = fragment.layoutFragmentFrame
            let frame = line.typographicBounds.offsetBy(dx: origin.x + fragmentFrame.minX,
                                                       dy: origin.y + fragmentFrame.minY)
            if frame.minY > clip.maxY { return false }
            if frame.maxY < clip.minY { return true }
            rows.append(FoldRow(index: index, frame: frame, isSingleLine: fragment.textLineFragments.count == 1,
                               firstRow: line))
            return true
        }
        return rows
    }

    func activeScope(in map: SourceFoldMap) -> Int? {
        guard isEditable, let index = map.line(atOffset: selectedRange().location) else { return nil }
        return map.lines[index].lastChild == nil ? map.lines[index].parent : index
    }

    func drawFoldGuides(in rect: NSRect) {
        guard let map = foldMap, !hasMarkedText() else { return }
        let active = activeScope(in: map)
        let regular = NSBezierPath()
        let focus = NSBezierPath()
        let rows = visibleFoldRows()
        for (position, row) in rows.enumerated() {
            var bottom = row.frame.maxY
            if row.isSingleLine, position + 1 < rows.count {
                bottom = min(bottom + 5, rows[position + 1].frame.minY)
            }
            guard row.frame.minY < rect.maxY && bottom > rect.minY else { continue }
            let line = map.lines[row.index]
            var parent = line.parent
            while let index = parent {
                let header = map.lines[index]
                parent = header.parent
                guard header.indent < line.indent, let column = row.guideColumn(at: header.indent) else { continue }
                guard column < bounds.maxX, column < row.frame.minX + row.frame.width else { continue }
                let path = index == active ? focus : regular
                path.move(to: NSPoint(x: column, y: row.frame.minY))
                path.line(to: NSPoint(x: column, y: bottom))
            }
        }
        regular.lineWidth = 0.85
        EditorTheme.rule.setStroke()
        regular.stroke()
        focus.lineWidth = 1.15
        EditorTheme.accent.withAlphaComponent(0.62).setStroke()
        focus.stroke()
    }
}

/// The badge lives outside the source and never displaces the line terminator.
@MainActor
private struct FoldCount {
    let label: NSAttributedString
    let size: NSSize

    init(_ count: Int) {
        let text = count == 1 ? L10n.text(.oneHiddenLine) : L10n.format(.hiddenLines, count)
        label = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium), .foregroundColor: EditorTheme.accent
        ])
        size = label.size()
    }

    func frame(after row: NSRect) -> NSRect {
        NSRect(x: row.maxX + 9, y: row.midY - 7.5, width: ceil(size.width) + 13, height: 15)
    }

    func draw(in bounds: NSRect, highlighted: Bool) {
        EditorTheme.accent.withAlphaComponent(highlighted ? 0.20 : 0.10).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        label.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

/// Only visible headers have controls. Real buttons provide a pointer cursor,
/// localized accessibility descriptions and native press tracking in Quick Look.
@MainActor
final class FoldGutter {
    private enum Control: Hashable {
        case arrow(Int)
        case count(Int, lines: Int)
    }
    private var buttons = [Control: FoldButton]()

    var visibleButtons: [NSButton] {
        buttons.values.filter { $0.badge == nil && !$0.visibleRect.isEmpty }.sorted { $0.tag < $1.tag }
    }

    func update(in view: FoldingTextView) {
        guard let map = view.foldMap, !view.hasMarkedText() else { removeButtons(); return }
        let active = view.activeScope(in: map)
        var next = [Control: FoldButton]()
        func place(_ key: Control, index: Int, frame: NSRect, badge: FoldCount? = nil) {
            let button = buttons.removeValue(forKey: key) ?? FoldButton(row: index, badge: badge)
            next[key] = button
            let offset = map.lines[index].start
            button.configure(frame: frame, offset: offset, folded: view.foldedOffsets.contains(offset),
                             active: active == index)
            if button.superview == nil { view.addSubview(button) }
        }
        for row in view.visibleFoldRows() {
            let line = map.lines[row.index]
            guard let last = line.lastChild else { continue }
            place(.arrow(row.index), index: row.index, frame: row.buttonFrame)
            guard row.isSingleLine, view.foldedOffsets.contains(line.start) else { continue }
            let count = last - row.index
            let key = Control.count(row.index, lines: count)
            let badge = buttons[key]?.badge ?? FoldCount(count)
            let frame = badge.frame(after: row.frame)
            if frame.maxX < view.bounds.maxX - 8 {
                place(key, index: row.index, frame: frame, badge: badge)
            }
        }
        for obsolete in buttons.values { obsolete.removeFromSuperview() }
        buttons = next
    }

    func removeButtons() {
        for button in buttons.values { button.removeFromSuperview() }
        buttons.removeAll()
    }
}

private final class FoldButton: NSButton {
    private var offset: Int?
    private var folded = false
    private var active = false

    let badge: FoldCount?

    init(row: Int, badge: FoldCount?) {
        self.badge = badge
        super.init(frame: .zero)
        tag = row
        title = ""
        isBordered = false
        focusRingType = .none
        target = self
        action = #selector(toggle)
        setAccessibilityIdentifier(badge == nil ? "source-fold-\(row + 1)" : "source-expand-\(row + 1)")
    }

    required init?(coder: NSCoder) { fatalError("FoldButton requires a source line") }

    func configure(frame: NSRect, offset: Int, folded: Bool, active: Bool) {
        if self.frame != frame { self.frame = frame }
        if self.offset == offset && self.folded == folded && self.active == active { return }
        self.offset = offset
        self.folded = folded
        self.active = active
        let label = L10n.format(folded ? .unfoldAtLine : .foldAtLine, tag + 1)
        setAccessibilityLabel(label)
        toolTip = label
        needsDisplay = true
    }

    @objc private func toggle() {
        guard let view = superview as? FoldingTextView, let map = view.foldMap,
              map.lines.indices.contains(tag), map.lines[tag].start == offset else { return }
        view.toggleFold(at: tag)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let badge { badge.draw(in: bounds, highlighted: isHighlighted); return }
        let x = bounds.midX, y = bounds.midY
        let chevron = NSBezierPath()
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        chevron.lineWidth = folded || active ? 1.65 : 1.35
        if folded {
            chevron.move(to: NSPoint(x: x - 1.5, y: y - 3.5))
            chevron.line(to: NSPoint(x: x + 2, y: y))
            chevron.line(to: NSPoint(x: x - 1.5, y: y + 3.5))
        } else {
            let direction: CGFloat = isFlipped ? 1 : -1
            chevron.move(to: NSPoint(x: x - 3.5, y: y - 1.5 * direction))
            chevron.line(to: NSPoint(x: x, y: y + 2 * direction))
            chevron.line(to: NSPoint(x: x + 3.5, y: y - 1.5 * direction))
        }
        let color = folded || active || isHighlighted ? EditorTheme.accent : EditorTheme.subdued.withAlphaComponent(0.72)
        color.setStroke()
        chevron.stroke()
    }
}
