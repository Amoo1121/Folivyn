import AppKit
import EditorCore
import EditorUI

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
    private var pendingEdit: (prefix: Int, suffix: Int, length: Int)?
    private var pendingStorageChanges = false
    private var indexTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var pendingRevision: UInt64?
    private var labelFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    init(textView: NSTextView, revision: @escaping () -> UInt64,
         builder: @escaping Builder = { try TextLineIndex.navigation($0) }) {
        sourceTextView = textView
        self.currentRevision = revision
        self.builder = builder
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        // Since macOS 14 views do not clip by default. NSRulerView's own
        // border drawing must stay in the gutter when a plain tab is redrawn.
        clipsToBounds = true
        clientView = textView
        ruleThickness = 48
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(geometryChanged(_:)),
            name: NSTextView.didChangeSelectionNotification, object: textView)
        if let storage = textView.textStorage {
            NotificationCenter.default.addObserver(self, selector: #selector(storageEdited(_:)),
                name: NSTextStorage.didProcessEditingNotification, object: storage)
        }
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

    var indexForReload: TextLineIndex? {
        !pendingStorageChanges && displayedRevision == currentRevision() ? currentIndex : nil
    }

    /// Use TextKit's committed range. A proposed change can be rejected by
    /// the input method, and a single command can make multiple edits.
    @objc private func storageEdited(_ note: Notification) {
        guard let storage = note.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters),
              storage === sourceTextView?.textStorage else { return }
        let previous = pendingEdit
        let canExtend = !pendingStorageChanges || previous != nil
        pendingStorageChanges = true
        pendingEdit = nil
        let range = storage.editedRange
        guard canExtend, let index = currentIndex, displayedRevision == currentRevision(),
              range.location >= 0, range.location <= storage.length, range.length >= 0,
              range.length <= storage.length - range.location,
              (previous?.length ?? index.utf16Count) + storage.changeInLength == storage.length else { return }
        // Each notification describes the post-edit string. Keep the unchanged
        // prefix and suffix common to the whole transaction, even for undo
        // groups that edit earlier offsets after later ones. Shift lines once.
        let prefix = min(previous?.prefix ?? storage.length, range.location)
        let suffix = min(previous?.suffix ?? storage.length, storage.length - NSMaxRange(range))
        guard storage.length - prefix - suffix <= 1_024,
              (0...2_048).contains(index.utf16Count - prefix - suffix) else { return }
        pendingEdit = (prefix, suffix, storage.length)
    }

    private func applyingPendingEdit(to storage: NSTextStorage) -> TextLineIndex? {
        guard let edit = pendingEdit, let index = currentIndex, edit.length == storage.length else { return nil }
        let replaced = NSRange(location: edit.prefix, length: index.utf16Count - edit.prefix - edit.suffix)
        let inserted = NSRange(location: edit.prefix, length: storage.length - edit.prefix - edit.suffix)
        return index.editingLine(in: replaced, replacement: storage.mutableString.substring(with: inserted))
    }

    /// Call for every source revision (including undo, redo and Reload). No stale
    /// index remains available for Go to Line while the replacement is pending.
    func refresh(prepared: TextLineIndex? = nil) {
        let revision = currentRevision()
        if let prepared, prepared.utf16Count == sourceTextView?.textStorage?.length {
            invalidate()
            currentIndex = prepared
            displayedRevision = revision
            updateWidth(for: prepared)
            return
        }
        if displayedRevision == revision, currentIndex != nil { needsDisplay = true; return }
        if pendingRevision == revision { return }
        if let previous = displayedRevision, previous &+ 1 == revision, pendingStorageChanges,
           let storage = sourceTextView?.textStorage {
            // A bounded local rescan also keeps short files stable through
            // line breaks, paste, and multi-range edits.
            let updated = applyingPendingEdit(to: storage) ??
                (storage.length <= 32_768 ? try? TextLineIndex.navigation(storage.string) : nil)
            if let updated, updated.utf16Count == storage.length {
                currentIndex = updated
                displayedRevision = revision
                pendingEdit = nil
                pendingStorageChanges = false
                updateWidth(for: updated)
                needsDisplay = true
                return
            }
        }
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
                self.updateWidth(for: index)
            case .failure(let error):
                self.lastError = error
            }
            self.needsDisplay = true
            self.onIndexChange?()
        }
    }

    func updateScale(_ scale: CGFloat) {
        labelFont = .monospacedSystemFont(ofSize: min(18, max(10, 12 * scale)), weight: .regular)
        if let currentIndex { updateWidth(for: currentIndex) }
        needsDisplay = true
    }

    private func updateWidth(for index: TextLineIndex) {
        let width = (String(index.lineCount) as NSString).size(withAttributes: [.font: labelFont]).width + 24
        let desired = max(48, ceil(width))
        if ruleThickness != desired { ruleThickness = desired }
    }

    func invalidate() {
        generation &+= 1
        pendingStorageChanges = false
        pendingEdit = nil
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
        EditorTheme.paper.setFill()
        bounds.fill()
        EditorTheme.fineRule.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        guard let textView = sourceTextView else { return }
        let selection = textView.selectedRange()
        let selectedLine = selection.length == 0 ? currentIndex?.lineNumber(atUTF16Offset: selection.location) : nil
        for label in visibleLabels() {
            let active = label.line == selectedLine
            let attributes: [NSAttributedString.Key: Any] = [
                .font: active ? NSFont.monospacedSystemFont(ofSize: labelFont.pointSize, weight: .semibold) : labelFont,
                .foregroundColor: active ? EditorTheme.accent : EditorTheme.subdued
            ]
            let number = String(label.line) as NSString
            let size = number.size(withAttributes: attributes)
            let row = convert(NSRect(x: 0, y: label.textY, width: 1, height: label.height), from: textView)
            let point = NSPoint(x: bounds.maxX - size.width - 12, y: row.midY - size.height / 2)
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
