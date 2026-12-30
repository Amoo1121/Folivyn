import AppKit

/// Geometry is derived from the first visual row of each visible paragraph.
/// Wrapped continuations never receive a second arrow or a line over text.
extension FoldingTextView {
    struct FoldRow {
        let index: Int
        let frame: NSRect
        let isSingleLine: Bool
        let step: CGFloat

        var buttonFrame: NSRect {
            NSRect(x: 2, y: frame.midY - min(10, frame.height / 2), width: 20, height: min(20, frame.height))
        }
    }

    func visibleFoldRows() -> [FoldRow] {
        guard let map = foldMap, let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange, let font else { return [] }
        let origin = textContainerOrigin
        let clip = visibleRect.intersection(bounds)
        guard !clip.isEmpty else { return [] }
        let start = content.documentRange.location
        let end = content.offset(from: start, to: viewport.endLocation)
        let step = (" " as NSString).size(withAttributes: [.font: font]).width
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
                               step: step))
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
        let x = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0)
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
                guard header.indent < line.indent else { continue }
                let column = x + row.step * (CGFloat(header.indent) + 0.45)
                guard column < bounds.maxX, column < row.frame.minX + row.frame.width else { continue }
                let path = index == active ? focus : regular
                path.move(to: NSPoint(x: column, y: row.frame.minY))
                path.line(to: NSPoint(x: column, y: bottom))
            }
            if let last = line.lastChild, foldedOffsets.contains(line.start), row.isSingleLine {
                drawCount(last - row.index, after: row.frame)
            }
        }
        regular.lineWidth = 0.85
        EditorTheme.rule.setStroke()
        regular.stroke()
        focus.lineWidth = 1.15
        EditorTheme.accent.withAlphaComponent(0.62).setStroke()
        focus.stroke()
    }

    private func drawCount(_ count: Int, after frame: NSRect) {
        let label = (count == 1 ? L10n.text(.oneHiddenLine) : L10n.format(.hiddenLines, count)) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium), .foregroundColor: EditorTheme.accent
        ]
        let size = label.size(withAttributes: attributes)
        let box = NSRect(x: frame.maxX + 9, y: frame.midY - 7.5, width: ceil(size.width) + 13, height: 15)
        guard box.maxX < bounds.maxX - 8 else { return }
        EditorTheme.accent.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        label.draw(at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2),
                   withAttributes: attributes)
    }
}

/// Only visible headers have controls. Real buttons provide a pointer cursor,
/// localized accessibility descriptions and native press tracking in Quick Look.
@MainActor
final class FoldGutter {
    private var buttons = [Int: FoldButton]()

    func update(in view: FoldingTextView) {
        guard let map = view.foldMap, !view.hasMarkedText() else { removeButtons(); return }
        let active = view.activeScope(in: map)
        let rows = view.visibleFoldRows().filter { map.lines[$0.index].lastChild != nil }
        let visible = Set(rows.map(\.index))
        for index in buttons.keys where !visible.contains(index) {
            buttons.removeValue(forKey: index)?.removeFromSuperview()
        }
        for row in rows {
            let button = buttons[row.index] ?? FoldButton(row: row.index)
            if button.superview == nil {
                buttons[row.index] = button
                view.addSubview(button)
            }
            let offset = map.lines[row.index].start
            button.configure(frame: row.buttonFrame, offset: offset, folded: view.foldedOffsets.contains(offset),
                             active: active == row.index)
        }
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

    init(row: Int) {
        super.init(frame: .zero)
        tag = row
        title = ""
        isBordered = false
        focusRingType = .none
        target = self
        action = #selector(toggle)
        setAccessibilityIdentifier("source-fold-\(row + 1)")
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
