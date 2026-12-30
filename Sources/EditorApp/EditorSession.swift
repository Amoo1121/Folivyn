import AppKit
import EditorCore
import EditorUI

@MainActor
final class EditorSession: NSObject, NSTextViewDelegate {
    struct DiskChangeCheck: Sendable {
        let generation: UInt64
        let url: URL
        let baseline: DiskSnapshot
    }

    let id: UUID
    let textView: FolivynTextView
    private(set) var usesLongLineLayout: Bool
    let scrollView = NSScrollView()
    let item = NSTabViewItem()
    let syntax = SyntaxHighlighter()
    let undoStack = UndoManager()
    var lineEditPending = false
    private(set) var lineRuler: LineNumberRuler!
    private(set) var decorations: EditorDecorations?
    var languageOverride: SyntaxLanguage? {
        didSet {
            syntax.highlight(textView: textView, fileURL: formatURL, override: languageOverride)
            decorations?.refresh()
            changed?(.presentation)
        }
    }
    private(set) var presentation: DocumentPresentation?
    private(set) var fileObservation: DocumentFileObservation?
    var reloadRequest: DocumentReload?
    var saveRequest: DocumentSave?
    let readOnlyURL: URL?
    let previewReason: FileOpeningDecision.PreviewReason?
    var isReadOnly: Bool { readOnlyURL != nil }
    var documentURL: URL? { readOnlyURL ?? file?.url }
    private(set) var file: LoadedTextFile?
    private var savedText = SavedText("")
    var baseline: String {
        get { savedText.string }
        set { savedText = SavedText(newValue) }
    }
    var diskChanged = false
    // Notify the window once per source or baseline transaction. It can
    // share a single exact comparison with draft scheduling in that call.
    enum Change { case presentation, workingCopy }
    var changed: ((Change) -> Void)?
    var selectionChanged: (() -> Void)?
    var sourceChanged: (() -> Void)?
    var rejectedLongLine: (() -> Void)?
    private(set) var recoveryOriginPath: String?
    private(set) var recoveryEncoding: TextFileEncoding?
    private enum DraftOrigin { case recovery, imported(TextImportEncoding) }
    private var draftOrigin: DraftOrigin?
    var requiresNewFile: Bool { draftOrigin != nil }
    var importEncoding: TextImportEncoding? {
        if case .imported(let encoding) = draftOrigin { return encoding }
        return nil
    }
    /// A hint for coloring and structured views only. Never an I/O target.
    var formatURL: URL? {
        file?.url ?? recoveryOriginPath.map { URL(fileURLWithPath: $0, isDirectory: false) }
    }
    private(set) var revision: UInt64 = 0
    private var diskCheckGeneration: UInt64 = 0
    var dirty: Bool {
        guard !isReadOnly else { return false }
        guard !requiresNewFile, let storage = textView.textStorage else { return true }
        return !savedText.matches(storage)
    }
    var name: String {
        if let documentURL { return documentURL.lastPathComponent }
        if let draftOrigin {
            let original = formatURL?.lastPathComponent ?? L10n.text(.untitled)
            switch draftOrigin {
            case .recovery: return L10n.format(.recoveredName, original)
            case .imported: return L10n.format(.importedName, original)
            }
        }
        return L10n.text(.untitled)
    }
    var saveEncoding: TextFileEncoding { file?.encoding ?? recoveryEncoding ?? .utf8 }

    init(id: UUID = UUID(), file: LoadedTextFile? = nil, readOnlyURL: URL? = nil,
         previewReason: FileOpeningDecision.PreviewReason? = nil, longLines: Bool? = nil) {
        self.id = id
        self.previewReason = previewReason
        let horizontal = longLines ?? file.map { TextLayoutBudget.layout(for: $0.text) != .wrapped } ?? false
        self.usesLongLineLayout = horizontal
        textView = FolivynTextView(usingTextLayoutManager: !horizontal)
        self.readOnlyURL = readOnlyURL
        super.init()
        self.file = readOnlyURL == nil ? file : nil
        baseline = self.file?.text ?? ""
        textView.isEditable = !isReadOnly
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = !isReadOnly
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        EditorTheme.configureSource(textView)
        scrollView.backgroundColor = EditorTheme.paper
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        if horizontal { enableLongLineLayout() }
        textView.delegate = self
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(historyDidChange(_:)),
                                                   name: name, object: undoStack)
        }
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        scrollView.autoresizingMask = [.width, .height]
        textView.string = baseline
        // Assigning the initial string puts the insertion point at EOF while
        // the scroll view opens at the top. Reload and recovery restore their
        // own selections independently of this initial position.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        lineRuler = LineNumberRuler(textView: textView, revision: { [weak self] in self?.revision ?? 0 })
        scrollView.verticalRulerView = lineRuler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        lineRuler.onIndexChange = { [weak self] in self?.changed?(.presentation) }
        lineRuler.refresh()
        if !isReadOnly && !horizontal {
            decorations = EditorDecorations(textView: textView, snapshot: { [weak self] in
                guard let self else { return ("", 0) }
                return (self.textView.string, self.revision)
            }, language: { [weak self] in
                self?.languageOverride ?? SyntaxLanguage.forFile(self?.formatURL) ?? .plainText
            })
        }
        item.identifier = id
        presentation = DocumentPresentation(session: self)
        item.view = presentation?.view
        sourceChanged = { [weak self] in self?.presentation?.sourceDidChange() }
        item.label = name
        syntax.onSpanLimit = { [weak self] in self?.changed?(.presentation) }
        syntax.highlight(textView: textView, fileURL: formatURL, override: languageOverride)
    }

    /// Use the native non-contiguous layout manager for very long paragraphs.
    /// Text, IME, selection, edit transactions and undo stay on the same view.
    private func enableLongLineLayout() {
        textView.resetFolding()
        decorations?.invalidate()
        decorations = nil
        usesLongLineLayout = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = []
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.size = NSSize(width: 100_000_000, height: 100_000_000)
        scrollView.hasHorizontalScroller = true
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange,
                  replacementString: String?) -> Bool {
        guard !isReadOnly else { return false }
        guard let replacementString, let storage = textView.textStorage else { return true }
        if storage.length + replacementString.utf16.count <= TextLayoutBudget.wrapLimit { return true }
        switch TextLayoutBudget.change(in: storage.mutableString, range: range, replacement: replacementString) {
        case .wrapped: return true
        case .horizontal:
            if !usesLongLineLayout { enableLongLineLayout() }
            return true
        case .preview:
            rejectedLongLine?()
            return false
        }
    }

    func textDidChange(_ notification: Notification) {
        reloadRequest?.cancel()
        revision &+= 1
        syntax.highlight(textView: textView, fileURL: formatURL, override: languageOverride)
        decorations?.refresh()
        lineRuler.refresh()
        sourceChanged?()
        changed?(.workingCopy)
    }

    /// Recovery always creates an independent unsaved document. The origin is
    /// a display hint, never a file URL or an authority to overwrite that path.
    convenience init(recovered snapshot: DraftRecoverySnapshot) {
        self.init(id: snapshot.documentID, longLines: TextLayoutBudget.layout(for: snapshot.text) != .wrapped)
        loadDraft(snapshot.text, origin: .recovery, path: snapshot.originPath, encoding: snapshot.encodingHint,
                  selection: snapshot.selection)
    }

    convenience init(imported input: ImportedText, horizontal: Bool) {
        self.init(longLines: horizontal)
        loadDraft(input.text, origin: .imported(input.encoding), path: input.origin.path, encoding: .utf8,
                  selection: .init())
    }

    private func loadDraft(_ text: String, origin: DraftOrigin, path: String?, encoding: TextFileEncoding?,
                           selection: DraftRecoverySelection) {
        recoveryOriginPath = path
        recoveryEncoding = encoding
        draftOrigin = origin
        textView.resetFolding()
        textView.string = text
        revision &+= 1
        let count = text.utf16.count
        let location = min(max(0, selection.location), count)
        textView.setSelectedRange(NSRange(location: location, length: min(max(0, selection.length), count - location)))
        undoStack.removeAllActions()
        if case .recovery = origin { languageOverride = SyntaxLanguage.forFile(formatURL) }
        else { syntax.highlight(textView: textView, fileURL: formatURL) }
        presentation?.configure()
        lineRuler.refresh()
        decorations?.refresh()
        item.label = name
    }

    var recoveryContent: DraftRecoveryContent? {
        guard !isReadOnly, needsRecovery, !textView.hasMarkedText() else { return nil }
        let selection = textView.selectedRange()
        return DraftRecoveryContent(text: SavedText(textView.string).string, originPath: file?.url.path ?? recoveryOriginPath,
            encodingHint: saveEncoding, selection: .init(location: selection.location, length: selection.length))
    }

    // Undo can match the *old* baseline while a different snapshot is
    // being published. Keep recovery until the final result is known.
    var needsRecovery: Bool { saveRequest != nil || dirty }

    /// Every derived view applies one local edit to this sole source buffer.
    /// A matching revision alone is insufficient: compare exact UTF-16 units too.
    @discardableResult
    func replaceSource(in range: NSRange, expected: String, with replacement: String,
                       revision expectedRevision: UInt64, actionName: String) -> Bool {
        guard revision == expectedRevision, !textView.hasMarkedText(), textView.isEditable else { return false }
        let source = textView.string as NSString
        guard range.location >= 0, range.length >= 0, range.location <= source.length,
              range.length <= source.length - range.location else { return false }
        func isScalarBoundary(_ offset: Int) -> Bool {
            guard offset > 0, offset < source.length else { return true }
            return !((0xD800...0xDBFF).contains(source.character(at: offset - 1)) &&
                     (0xDC00...0xDFFF).contains(source.character(at: offset)))
        }
        guard isScalarBoundary(range.location), isScalarBoundary(NSMaxRange(range)),
              source.substring(with: range).utf16.elementsEqual(expected.utf16) else { return false }
        if expected.utf16.elementsEqual(replacement.utf16) { return true }
        textView.revealForEdit(in: range)
        textView.breakUndoCoalescing()
        undoStack.beginUndoGrouping()
        // AppKit registers its inverse edit during shouldChangeText, so the
        // group must already be open before asking it to approve the mutation.
        guard textView.shouldChangeText(in: range, replacementString: replacement) else {
            undoStack.endUndoGrouping()
            return false
        }
        textView.textStorage?.replaceCharacters(in: range, with: replacement)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location, length: replacement.utf16.count))
        undoStack.endUndoGrouping()
        undoStack.setActionName(actionName)
        textView.breakUndoCoalescing()
        return true
    }

    @objc private func historyDidChange(_ notification: Notification) {
        // Undo/redo can change NSTextView without calling its text-change delegate.
        textDidChange(notification)
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undoStack }

    func textViewDidChangeSelection(_ notification: Notification) {
        presentation?.sourceSelectionDidChange()
        selectionChanged?()
    }

    @discardableResult
    func goToLine(_ line: Int) -> Bool {
        guard !isReadOnly, !textView.hasMarkedText(), presentation?.csv?.hasPendingCellEdit != true,
              lineRuler.displayedRevision == revision,
              let range = lineRuler.currentIndex?.insertionRange(forLine: line) else { return false }
        if presentation?.kind == .csv, presentation?.setShowsStructure(false) != true { return false }
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.window?.makeFirstResponder(textView)
        return true
    }

    func acceptSaved(_ loaded: LoadedTextFile) {
        guard !isReadOnly else { return }
        reloadRequest?.cancel()
        // Invalidate checks started before a save or reload, even when the
        // resulting bytes happen to match the previous baseline.
        diskCheckGeneration &+= 1
        file = loaded
        baseline = loaded.text
        draftOrigin = nil
        recoveryOriginPath = nil
        recoveryEncoding = nil
        diskChanged = false
        syntax.highlight(textView: textView, fileURL: loaded.url, override: languageOverride)
        decorations?.refresh()
        presentation?.configure()
        fileObservation?.updateURL()
        changed?(.workingCopy)
    }

    func startFileObservation() {
        guard !isReadOnly, fileObservation == nil else { return }
        fileObservation = DocumentFileObservation(session: self)
    }

    func stopFileObservation() {
        fileObservation?.stop()
        fileObservation = nil
    }

    /// Called for every removal, including replacement of the empty launch
    /// tab. Disconnect the window before cancelling work that can call back.
    func detach() {
        changed = nil
        selectionChanged = nil
        sourceChanged = nil
        rejectedLongLine = nil
        textView.delegate = nil
        NotificationCenter.default.removeObserver(self, name: nil, object: undoStack)
        saveRequest?.cancel()
        saveRequest = nil
        reloadRequest?.cancel()
        stopFileObservation()
        presentation?.cancel()
        lineRuler.invalidate()
        decorations?.invalidate()
        syntax.onSpanLimit = nil
        syntax.cancel()
        textView.resetFolding()
    }

    func beginDiskChangeCheck() -> DiskChangeCheck? {
        guard let file else { return nil }
        diskCheckGeneration &+= 1
        return DiskChangeCheck(generation: diskCheckGeneration, url: file.url, baseline: file.diskSnapshot)
    }

    func finishDiskChangeCheck(_ check: DiskChangeCheck, result: DiskSnapshot?) {
        guard check.generation == diskCheckGeneration,
              file?.url == check.url,
              file?.diskSnapshot == check.baseline else { return }
        let different = result != check.baseline
        guard diskChanged != different else { return }
        diskChanged = different
        changed?(.presentation)
    }

    func reload(_ loaded: LoadedTextFile, longLines: Bool? = nil, placement: ReloadSelection? = nil) {
        guard !isReadOnly, let previous = textView.textStorage?.mutableString else { return }
        let positions = placement ?? ReloadSelection(from: previous as String, index: lineRuler.indexForReload,
                                                     to: loaded.text)
        let selection = positions.map(textView.selectedRange(), from: previous, to: loaded.text as NSString)
        let origin = scrollView.contentView.bounds.origin
        textView.unmarkText()
        if !usesLongLineLayout, longLines ?? (TextLayoutBudget.layout(for: loaded.text) == .horizontal) {
            enableLongLineLayout()
        }
        textView.resetFolding()
        textView.string = loaded.text
        revision &+= 1
        lineRuler.refresh(prepared: positions.after)
        sourceChanged?()
        undoStack.removeAllActions()
        textView.setSelectedRange(selection)
        acceptSaved(loaded)
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}
