import AppKit

/// TextKit 2 asks this delegate which complete paragraphs to lay out. It still
/// owns the original, uninterrupted source string, attributes and undo history.
private final class ParagraphFilter: NSObject, NSTextContentStorageDelegate {
    var hidden: [Range<Int>] = []

    func textContentManager(_ manager: NSTextContentManager, shouldEnumerate element: NSTextElement,
                            options: NSTextContentManager.EnumerationOptions = []) -> Bool {
        guard !hidden.isEmpty, let range = element.elementRange else { return true }
        let offset = manager.offset(from: manager.documentRange.location, to: range.location)
        var low = 0, high = hidden.count
        while low < high {
            let middle = (low + high) / 2
            if hidden[middle].upperBound <= offset { low = middle + 1 } else { high = middle }
        }
        return low == hidden.count || offset < hidden[low].lowerBound
    }
}

/// A fold survives edits wholly before or after it. Keep both ends, so a new
/// tree can never silently hide more lines under a previously closed header.
private struct ClosedBlock: Equatable {
    var header: Int
    var body: Range<Int>
    let includesEnd: Bool

    init?(_ map: SourceFoldMap, line: Int) {
        guard let body = map.body(of: line) else { return nil }
        header = map.lines[line].start
        self.body = body
        // The extra line fragment belongs to the preceding paragraph in TextKit.
        includesEnd = body.upperBound == map.length
    }

    func intersects(_ range: NSRange) -> Bool {
        if range.length == 0 {
            return body.contains(range.location) || (includesEnd && range.location == body.upperBound)
        }
        return range.location < body.upperBound && NSMaxRange(range) > body.lowerBound
    }

    func shifted(by delta: Int, replacing old: NSRange) -> Self? {
        if old.location >= body.upperBound && !intersects(old) { return self }
        guard NSMaxRange(old) <= header && old.location < header else { return nil }
        var updated = self
        updated.header += delta
        updated.body = (body.lowerBound + delta)..<(body.upperBound + delta)
        return updated
    }
}

@MainActor
open class FoldingTextView: NSTextView {
    public enum FoldAction: Int, CaseIterable {
        case fold, unfold, levelOne, levelTwo, foldAll, unfoldAll

        public var title: String {
            switch self {
            case .fold: return L10n.text(.fold)
            case .unfold: return L10n.text(.unfold)
            case .levelOne: return L10n.text(.foldLevelOne)
            case .levelTwo: return L10n.text(.foldLevelTwo)
            case .foldAll: return L10n.text(.foldAll)
            case .unfoldAll: return L10n.text(.unfoldAll)
            }
        }
    }

    private let filter = ParagraphFilter()
    private let gutter = FoldGutter()
    private weak var observedClip: NSClipView?
    private var closed = [ClosedBlock]()
    private var scan: Task<Void, Never>?
    private var language: SyntaxLanguage?
    private static let immediateScanLimit = 8_192
    private var originalInset: CGFloat?
    private(set) var foldMap: SourceFoldMap?
    private(set) var foldedOffsets = Set<Int>()

    deinit { scan?.cancel() }

    open override func layout() {
        super.layout()
        if language != nil { gutter.update(in: self) }
    }

    open override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawFoldGuides(in: dirtyRect)
    }

    // NSTextView hides its subviews from accessibility clients. Present each
    // visible arrow once, in reading order, without duplicating its count.
    open override func accessibilityChildren() -> [Any]? {
        let children = super.accessibilityChildren()
        guard foldMap != nil, !hasMarkedText() else { return children }
        let arrows = gutter.visibleButtons
        return arrows.isEmpty ? children : (children ?? []) + NSAccessibility.unignoredChildren(from: arrows)
    }

    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if language != nil { observeClip() }
    }

    private func observeClip() {
        if let observedClip {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClip)
        }
        observedClip = language == nil ? nil : enclosingScrollView?.contentView
        if let observedClip {
            observedClip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged),
                                                   name: NSView.boundsDidChangeNotification, object: observedClip)
        }
    }

    @objc private func viewportChanged() {
        if foldMap != nil { needsLayout = true }
    }

    func visibleCaret() -> NSRange? {
        guard foldMap != nil, let window, visibleRect.minY > 0, selectedRanges.count == 1 else { return nil }
        let selection = selectedRange()
        let caret = firstRect(forCharacterRange: selection, actualRange: nil)
        guard caret.height > 0 else { return nil }
        let local = convert(window.convertFromScreen(caret), from: nil)
        return visibleRect.intersects(local.insetBy(dx: -1, dy: 0)) ? selection : nil
    }

    func keepCaretVisible(_ selection: NSRange) {
        guard selectedRange() == selection, let layout = textLayoutManager else { return }
        layout.textViewportLayoutController.layoutViewport()
        if visibleCaret() == nil { scrollRangeToVisible(selection) }
    }

    /// Called alongside highlighting. Large buffers are rejected before making
    /// a Swift string. Do not replace a content delegate installed by a host.
    func updateFolding(for newLanguage: SyntaxLanguage) {
        if language != newLanguage { resetFolding() }
        guard SourceFoldMap.supports(newLanguage), !hasMarkedText(),
              let storage = textStorage, storage.length <= SourceFoldMap.maximumLength,
              let manager = textLayoutManager?.textContentManager as? NSTextContentStorage,
              manager.delegate == nil || manager.delegate === filter else {
            resetFolding()
            return
        }
        if language == nil {
            language = newLanguage
            observeClip()
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(sourceEdited(_:)),
                               name: NSTextStorage.didProcessEditingNotification, object: storage)
            center.addObserver(self, selector: #selector(selectionMoved),
                               name: NSTextView.didChangeSelectionNotification, object: self)
        }
        if foldMap != nil { return }
        scan?.cancel()
        // Rebuild common short documents within the edit notification so
        // that each keystroke doesn't blank the gutter for the debounce period.
        if storage.length <= Self.immediateScanLimit, originalInset != nil {
            install(SourceFoldMap.scan(string, language: newLanguage))
            return
        }
        scan = Task { @MainActor [weak self] in
            if self?.isEditable == true {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled, self?.hasMarkedText() == false, let snapshot = self?.string else { return }
            let task = Task.detached(priority: .utility) { SourceFoldMap.scan(snapshot, language: newLanguage) }
            let map = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, let self, !self.hasMarkedText(), self.language == newLanguage,
                  self.string.utf16.elementsEqual(snapshot.utf16) else { return }
            self.install(map)
        }
    }

    public func resetFolding() {
        guard language != nil else { return }
        language = nil
        observeClip()
        scan?.cancel()
        scan = nil
        NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification,
                                                  object: textStorage)
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: self)
        install(nil)
    }

    private func install(_ map: SourceFoldMap?) {
        foldMap = map
        if map == nil { gutter.removeButtons() }
        if map != nil, originalInset == nil {
            originalInset = textContainerInset.width
            textContainerInset.width = max(textContainerInset.width, 23)
        } else if language == nil, let originalInset {
            textContainerInset.width = originalInset
            self.originalInset = nil
        }
        closed.removeAll { block in
            guard let map, let line = map.line(atOffset: block.header) else { return true }
            return ClosedBlock(map, line: line) != block
        }
        applyVisibility()
    }

    @objc private func sourceEdited(_ notification: Notification) {
        guard let storage = notification.object as? NSTextStorage,
              storage.editedMask.contains(.editedCharacters) else { return }
        scan?.cancel()
        foldMap = nil
        needsLayout = true
        if storage.length > Self.immediateScanLimit || hasMarkedText() { gutter.removeButtons() }
        if !closed.isEmpty {
            let delta = storage.changeInLength
            let edit = storage.editedRange
            if edit.location >= 0, edit.location <= storage.length,
               edit.length >= delta, edit.length <= storage.length - edit.location {
                let old = NSRange(location: edit.location, length: edit.length - delta)
                closed = closed.compactMap { $0.shifted(by: delta, replacing: old) }
            } else {
                closed.removeAll()
            }
            applyVisibility(duringEdit: true)
        }
        needsDisplay = true
    }

    /// Selection, Find, Go to Line and the JSON outline share this path.
    @objc private func selectionMoved() {
        guard language != nil else { return }
        if !closed.isEmpty { reveal(selectedRanges.map(\.rangeValue)) }
        needsDisplay = true
        viewportChanged()
    }

    private func reveal(_ ranges: [NSRange]) {
        guard !closed.isEmpty, !hasMarkedText() else { return }
        let count = closed.count
        closed.removeAll { block in ranges.contains(where: block.intersects) }
        if closed.count != count { applyVisibility() }
    }

    // Incremental Find asks to reveal a match while the find bar still
    // owns focus. The actual selection notification can arrive much later.
    open override func scrollRangeToVisible(_ range: NSRange) {
        if range.length > 0 && range.location != NSNotFound { reveal([range]) }
        super.scrollRangeToVisible(range)
    }

    open override func showFindIndicator(for range: NSRange) {
        if range.location != NSNotFound { reveal([range]) }
        super.showFindIndicator(for: range)
    }

    /// The host can explicitly reveal an already validated command range
    /// before beginning a native edit transaction, including newline conversion.
    @discardableResult
    public func revealForEdit(in range: NSRange) -> Bool {
        guard !closed.isEmpty, range.location != NSNotFound, !hasMarkedText() else { return false }
        let count = closed.count
        closed.removeAll { block in
            block.intersects(range) ||
                (range.length > 0 && NSMaxRange(range) == block.body.lowerBound)
        }
        guard closed.count != count else { return false }
        applyVisibility()
        return true
    }

    open override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        // Reveal before a boundary deletion so Backspace and Forward Delete
        // cannot consume unseen data. Undo and Redo have exact inverse ranges.
        if revealForEdit(in: range), undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            return false
        }
        return super.shouldChangeText(in: range, replacementString: replacementString)
    }

    private func applyVisibility(duringEdit: Bool = false) {
        viewportChanged()
        foldedOffsets = Set(closed.map(\.header))
        var ranges = [Range<Int>]()
        for block in closed where block.header >= (ranges.last?.upperBound ?? 0) {
            ranges.append(block.body)
        }
        needsDisplay = true
        guard let layout = textLayoutManager, let manager = layout.textContentManager as? NSTextContentStorage,
              manager.delegate == nil || manager.delegate === filter, filter.hidden != ranges else { return }
        filter.hidden = ranges
        manager.delegate = ranges.isEmpty ? nil : filter
        // TextKit is already processing an edit. Performing layout inside its
        // notification can invalidate the current input transaction.
        if !duringEdit {
            layout.invalidateLayout(for: manager.documentRange)
            needsLayout = true
            if window != nil {
                layout.textViewportLayoutController.layoutViewport()
                // A filtered last paragraph can leave TextKit estimating
                // just the current screen even with thousands of visible
                // siblings. A zero-length end range restores the estimate
                // without laying out the whole document.
                if let map = foldMap, ranges.last?.upperBound == map.length {
                    layout.ensureLayout(for: NSTextRange(location: manager.documentRange.endLocation))
                }
            }
        }
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    private func activeHeader(for action: FoldAction, in map: SourceFoldMap) -> Int? {
        var line = map.line(atOffset: selectedRange().location)
        while let index = line {
            let row = map.lines[index]
            if row.lastChild != nil, foldedOffsets.contains(row.start) == (action == .unfold) { return index }
            line = row.parent
        }
        return nil
    }

    public func canPerformFold(_ action: FoldAction) -> Bool {
        guard !hasMarkedText() else { return false }
        if action == .unfoldAll { return !closed.isEmpty }
        guard let map = foldMap else { return false }
        switch action {
        case .fold, .unfold: return activeHeader(for: action, in: map) != nil
        case .foldAll: return closed.count < map.headers.count
        case .unfoldAll: return !closed.isEmpty
        case .levelOne, .levelTwo:
            let level = action == .levelOne ? 1 : 2
            return map.headers.contains { map.lines[$0].level == level }
        }
    }

    @discardableResult
    public func performFold(_ action: FoldAction) -> Bool {
        guard canPerformFold(action) else { return false }
        if action == .unfoldAll {
            closed.removeAll()
            applyVisibility()
            return true
        }
        guard let map = foldMap else { return false }
        if action == .fold || action == .unfold, let line = activeHeader(for: action, in: map) {
            return toggleFold(at: line)
        }
        let level = action == .levelOne ? 1 : 2
        closed = map.headers.compactMap { index in
            guard action == .foldAll || map.lines[index].level == level else { return nil }
            return ClosedBlock(map, line: index)
        }
        moveSelectionIfNeeded(in: map)
        applyVisibility()
        return true
    }

    @discardableResult
    func toggleFold(at line: Int) -> Bool {
        guard !hasMarkedText(), let map = foldMap, let block = ClosedBlock(map, line: line) else { return false }
        let wasVisible = visibleFoldRows().contains { $0.index == line }
        if let index = closed.firstIndex(of: block) {
            closed.remove(at: index)
        } else {
            closed.insert(block, at: closed.firstIndex { $0.header > block.header } ?? closed.count)
            moveSelectionIfNeeded(in: map)
        }
        applyVisibility()
        // Re-estimating wrapped paragraphs can move a control near the bottom
        // out of sight, particularly in a magnified scroll view.
        if wasVisible && !visibleFoldRows().contains(where: {
            $0.index == line && visibleRect.contains($0.buttonFrame)
        }) {
            super.scrollRangeToVisible(NSRange(location: block.header, length: 0))
            textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
        return true
    }

    private func moveSelectionIfNeeded(in map: SourceFoldMap) {
        let selection = selectedRanges.map(\.rangeValue)
        guard let first = closed.first(where: { selection.contains(where: $0.intersects) }),
              let index = map.line(atOffset: first.header) else { return }
        // Anchor before invalidating layout. Otherwise a fold containing the
        // entire viewport can leave TextKit at an empty estimated position.
        setSelectedRange(NSRange(location: map.lines[index].end, length: 0))
        super.scrollRangeToVisible(selectedRange())
    }
}
