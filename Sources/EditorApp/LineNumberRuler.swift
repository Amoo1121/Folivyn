import AppKit
import EditorCore

/// Source indexing happens off the main actor. Drawing uses already laid-out
/// viewport fragments and never requests whole-file layout.
@MainActor
final class LineNumberRuler: NSRulerView {
    typealias Builder = @Sendable (String) throws -> TextLineIndex
    struct Label: Equatable {
        let line: Int
        /// Top of the visual line, in NSTextView coordinates.
        let textY: CGFloat
        let height: CGFloat
    }

    private(set) var currentIndex: TextLineIndex?
    private(set) var displayedRevision: UInt64?
    private(set) var lastError: Error?
    var onIndexChange: (() -> Void)?
    private weak var sourceTextView: NSTextView?
    private let currentRevision: () -> UInt64
    private let builder: Builder
    private var indexTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var pendingRevision: UInt64?
    private let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    init(textView: NSTextView, revision: @escaping () -> UInt64,
         builder: @escaping Builder = { try TextLineIndex.build($0) }) {
        sourceTextView = textView
        self.currentRevision = revision
        self.builder = builder
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        // Since macOS 14 views do not clip by default. NSRulerView's own
        // border drawing must stay in the gutter when a plain tab is redrawn.
        clipsToBounds = true
        clientView = textView
        ruleThickness = 42
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(geometryChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: textView)
        if let clip = textView.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(geometryChanged(_:)),
                                                   name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    required init(coder: NSCoder) { fatalError("LineNumberRuler requires a source text view") }

    deinit {
        indexTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override var isFlipped: Bool { true }

    /// Call for every source revision (including undo, redo and Reload). No stale
    /// index remains available for Go to Line while the replacement is pending.
    func refresh() {
        let revision = currentRevision()
        if displayedRevision == revision, currentIndex != nil { needsDisplay = true; return }
        if pendingRevision == revision { return }
        invalidate()
        pendingRevision = revision
        let request = generation
        let builder = self.builder
        indexTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            // Materialize only the surviving revision. Asking NSTextView for
            // its string can force a copy on the next edit to a large file.
            guard self?.generation == request, self?.currentRevision() == revision,
                  let source = self?.sourceTextView?.string else { return }
            let worker = Task.detached(priority: .userInitiated) { Result { try builder(source) } }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, self.generation == request,
                  self.currentRevision() == revision else { return }
            self.indexTask = nil
            self.pendingRevision = nil
            switch result {
            case .success(let index):
                self.currentIndex = index
                self.displayedRevision = revision
                self.lastError = nil
                let width = (String(index.lineCount) as NSString).size(withAttributes: [.font: self.labelFont]).width + 16
                self.ruleThickness = max(42, ceil(width))
            case .failure(let error):
                self.lastError = error
            }
            self.needsDisplay = true
            self.onIndexChange?()
        }
    }

    func invalidate() {
        generation &+= 1
        indexTask?.cancel()
        indexTask = nil
        pendingRevision = nil
        currentIndex = nil
        displayedRevision = nil
        lastError = nil
        needsDisplay = true
    }

    @objc private func geometryChanged(_ notification: Notification) {
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        guard let textView = sourceTextView else { return }
        let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor]
        for label in visibleLabels() {
            let number = String(label.line) as NSString
            let size = number.size(withAttributes: attributes)
            let top = convert(NSPoint(x: 0, y: label.textY), from: textView).y
            let point = NSPoint(x: bounds.maxX - size.width - 7, y: top + max(0, (label.height - size.height) / 2))
            if NSRect(origin: point, size: size).intersects(rect) { number.draw(at: point, withAttributes: attributes) }
        }
    }

    /// Internal for layout tests. The fixed ceilings complement viewport bounds
    /// even for pathological metrics. They limit decoration, never source edits.
    func visibleLabels(maximumFragments: Int = 2_048, maximumVisualLines: Int = 4_096) -> [Label] {
        guard maximumFragments > 0, maximumVisualLines > 0,
              let index = currentIndex, displayedRevision == currentRevision(),
              let textView = sourceTextView else { return [] }
        if textView.textLayoutManager == nil {
            return horizontalLabels(in: textView, index: index, limit: min(maximumFragments, maximumVisualLines))
        }
        guard let layout = textView.textLayoutManager,
              let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return [] }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        guard visible.height > 0 else { return [] }
        let documentStart = content.documentRange.location
        let viewportEnd = content.offset(from: documentStart, to: viewport.endLocation)
        var labels: [Label] = []
        var fragmentsVisited = 0, visualLinesVisited = 0
        var lastLine: Int?
        layout.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresExtraLineFragment]) { fragment in
            guard fragmentsVisited < min(maximumFragments, 2_048), visualLinesVisited < min(maximumVisualLines, 4_096) else { return false }
            fragmentsVisited += 1
            let fragmentStart = content.offset(from: documentStart, to: fragment.rangeInElement.location)
            guard fragmentStart <= viewportEnd else { return false }
            guard fragment.state == .layoutAvailable else { return true }
            let frame = fragment.layoutFragmentFrame
            if frame.minY > visible.maxY { return false }
            if frame.maxY < visible.minY { return true }
            let elementStart = fragment.textElement?.elementRange.map {
                content.offset(from: documentStart, to: $0.location)
            } ?? fragmentStart
            let lines = fragment.textLineFragments
            // A very long wrapped paragraph may have many visual lines. Find
            // the first visible one by geometry instead of scanning from its top.
            var lower = 0, upper = lines.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if frame.minY + lines[middle].typographicBounds.maxY < visible.minY { lower = middle + 1 }
                else { upper = middle }
            }
            var position = lower
            while position < lines.count, visualLinesVisited < min(maximumVisualLines, 4_096) {
                let line = lines[position]
                position += 1
                visualLinesVisited += 1
                let bounds = line.typographicBounds
                let top = frame.minY + bounds.minY
                if top > visible.maxY { break }
                let offset = elementStart + line.characterRange.location
                guard let logicalLine = index.lineNumber(atUTF16Offset: offset), logicalLine != lastLine,
                      index.insertionRange(forLine: logicalLine)?.location == offset else { continue }
                labels.append(Label(line: logicalLine, textY: origin.y + top, height: bounds.height))
                lastLine = logicalLine
            }
            return true
        }
        return labels
    }

    private func horizontalLabels(in textView: NSTextView, index: TextLineIndex, limit: Int) -> [Label] {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return [] }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        guard !visible.isEmpty else { return [] }
        let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: visible, in: container)
        var result: [Label] = []
        var visited = 0
        layout.enumerateLineFragments(forGlyphRange: glyphs) { frame, _, _, range, stop in
            guard visited < min(limit, 2_048), frame.minY < visible.maxY else { stop.pointee = true; return }
            visited += 1
            guard frame.maxY > visible.minY, range.length > 0 else { return }
            let offset = layout.characterIndexForGlyph(at: range.location)
            guard let number = index.lineNumber(atUTF16Offset: offset),
                  index.insertionRange(forLine: number)?.location == offset else { return }
            result.append(Label(line: number, textY: origin.y + frame.minY, height: frame.height))
        }
        // A final empty line has no glyph to enumerate.
        let last = layout.extraLineFragmentRect
        if visited < limit, layout.extraLineFragmentTextContainer === container,
           !last.isEmpty, last.maxY > visible.minY, last.minY < visible.maxY,
           result.last?.line != index.lineCount,
           index.insertionRange(forLine: index.lineCount)?.location == index.utf16Count {
            result.append(Label(line: index.lineCount, textY: origin.y + last.minY, height: last.height))
        }
        return result
    }
}
