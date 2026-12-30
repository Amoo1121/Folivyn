import AppKit
import EditorCore
import EditorUI

/// Views retain no independent writable document. The session owns both text and
/// undo; these controllers are disposable projections of its current revision.
@MainActor
final class DocumentPresentation {
    enum Kind { case text, csv, json, preview }
    let view = DocumentPresentationView()
    private(set) var kind: Kind = .text
    private(set) var showsStructure = false
    private(set) var csv: CSVTableController?
    private(set) var json: JSONTreeController?
    private(set) var preview: ReadOnlyPreviewController?
    private var previewTask: Task<Void, Never>?
    private var previewGeneration: UInt64 = 0
    private weak var session: EditorSession?
    private var fileExtension = ""
    private var split: NSSplitView?
    private let splitLayout = JSONSplitLayout()
    private var readingPosition: (revision: UInt64, selection: NSRange, offset: Int)?

    init(session: EditorSession) {
        self.session = session
        view.session = session
        configure()
    }

    var supportsStructure: Bool { kind == .csv || kind == .json }
    var structureTitle: String { L10n.text(kind == .csv ? .tableView : .treeView) }
    var preferredResponder: NSResponder? {
        if let preview { return preview.textView }
        return showsStructure && kind == .csv ? csv?.tableView : session?.textView
    }

    // TextKit estimates heights outside the viewport. The same scroll
    // offset can refer to entirely different lines after a tab is resized.
    func rememberReadingPosition() {
        readingPosition = nil
        guard let session, let view = preferredResponder as? NSTextView,
              !view.isHorizontallyResizable, !view.hasMarkedText(), view.visibleRect.minY > 0,
              let offset = TextReadingPosition.offset(in: view) else { return }
        readingPosition = (session.revision, view.selectedRange(), offset)
    }

    func restoreReadingPosition() {
        defer { readingPosition = nil }
        guard let saved = readingPosition, session?.revision == saved.revision,
              let view = preferredResponder as? NSTextView, !view.hasMarkedText(),
              saved.selection == view.selectedRange(), let length = view.textStorage?.length, saved.offset <= length else { return }
        view.scrollRangeToVisible(NSRange(location: saved.offset, length: 0))
    }

    /// A preview has a separate text view, and the session's unused source
    /// buffer must never become a target for search or replacement in it.
    func findTarget(for action: NSTextFinder.Action) -> NSTextView? {
        guard let session else { return nil }
        if session.isReadOnly {
            guard let preview, preview.state == .ready, let bytes = preview.displayedByteCount, bytes > 0 else { return nil }
            switch action {
            case .showFindInterface, .nextMatch, .previousMatch, .setSearchString: return preview.textView
            default: return nil
            }
        }
        guard !session.textView.hasMarkedText(), csv?.hasPendingCellEdit != true else { return nil }
        return session.textView
    }

    func performFind(_ sender: NSMenuItem) {
        guard let action = NSTextFinder.Action(rawValue: sender.tag), let target = findTarget(for: action) else { return }
        if kind == .csv && !setShowsStructure(false) { return }
        target.performTextFinderAction(sender)
    }

    func configure() {
        guard let session else { return }
        if let url = session.readOnlyURL {
            guard preview == nil else { return }
            kind = .preview
            showsStructure = false
            let workspace = NSWorkspace.shared
            func otherApplication(for url: URL) -> URL? {
                guard let app = workspace.urlForApplication(toOpen: url),
                      let id = Bundle(url: app)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
                return app
            }
            preview = ReadOnlyPreviewController(strings: PreviewStrings.make(),
                revealInFinder: { otherApplication(for: $0) == nil }, onOpenWithSystem: { url in
                    guard let application = otherApplication(for: url) else { return }
                    workspace.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
                })
            preview?.stateChanged = { [weak session] in session?.changed?(.presentation) }
            rebuild()
            reloadPreview(url)
            return
        }
        let ext = session.formatURL?.pathExtension.lowercased() ?? ""
        if fileExtension == ext, !view.subviews.isEmpty { return }
        cancel()
        fileExtension = ext
        csv = nil
        json = nil
        kind = ["csv", "tsv"].contains(ext) ? .csv : (ext == "json" ? .json : .text)
        // Empty tables have no editable cells. Start in the source so a
        // newly created CSV or TSV accepts the very first keystroke.
        showsStructure = supportsStructure && !(kind == .csv && session.textView.textStorage?.length == 0)
        let snapshot: () -> (String, UInt64) = { [weak session] in
            guard let session else { return ("", 0) }
            return (session.textView.string, session.revision)
        }
        let select: (NSRange) -> Void = { [weak self] range in self?.selectSource(range) }
        if kind == .csv {
            csv = CSVTableController(delimiter: ext == "tsv" ? .tab : .comma,
                strings: StructuredViewStrings.csv(), snapshot: snapshot,
                replace: { [weak session] range, expected, replacement, revision in
                    session?.replaceSource(in: range, expected: expected, with: replacement,
                        revision: revision, actionName: L10n.text(.editCell)) ?? false
                }, selectSource: select)
        } else if kind == .json {
            json = JSONTreeController(snapshot: snapshot, selectSource: select,
                sourceSelection: { [weak session] in session?.textView.selectedRange() },
                strings: StructuredViewStrings.json())
        }
        rebuild()
    }

    @discardableResult
    func setShowsStructure(_ show: Bool) -> Bool {
        guard let session, !session.isReadOnly, !session.textView.hasMarkedText(), csv?.hasPendingCellEdit != true else { return false }
        let show = show && supportsStructure
        guard show != showsStructure else { return true }
        if kind == .json { rememberReadingPosition() }
        showsStructure = show
        rebuild()
        if kind == .json { restoreReadingPosition() }
        session.changed?(.presentation)
        view.window?.makeFirstResponder(preferredResponder)
        return true
    }

    private func rebuild() {
        guard let session else { return }
        cancel()
        splitLayout.remember(split)
        split?.delegate = nil
        session.scrollView.removeFromSuperview()
        csv?.view.removeFromSuperview()
        json?.view.removeFromSuperview()
        for child in view.subviews { child.removeFromSuperview() }
        split = nil
        let content: NSView
        if let preview {
            content = preview.view
        } else if showsStructure, let csv {
            content = csv.view
            csv.refresh(immediately: true)
        } else if showsStructure, let json {
            let split = NSSplitView()
            split.isVertical = true
            split.dividerStyle = .thin
            split.addArrangedSubview(session.scrollView)
            split.addArrangedSubview(json.view)
            split.delegate = splitLayout
            self.split = split
            content = split
            json.refresh(immediately: true)
        } else {
            content = session.scrollView
        }
        content.translatesAutoresizingMaskIntoConstraints = true
        content.frame = view.bounds
        content.autoresizingMask = [.width, .height]
        view.addSubview(content)
        if let split { splitLayout.splitView(split, resizeSubviewsWithOldSize: .zero) }
    }

    func sourceDidChange() {
        guard showsStructure else { return }
        csv?.refresh()
        json?.refresh()
    }

    func sourceSelectionDidChange() {
        guard showsStructure, let session else { return }
        json?.revealSourceRange(session.textView.selectedRange())
    }

    private func selectSource(_ range: NSRange) {
        guard let session, !session.textView.hasMarkedText() else { return }
        let length = session.textView.string.utf16.count
        guard range.location >= 0, range.length >= 0, range.location <= length,
              range.length <= length - range.location else { return }
        if kind == .csv { _ = setShowsStructure(false) }
        session.textView.setSelectedRange(range)
        session.textView.scrollRangeToVisible(range)
        // Show Error is an explicit jump to a correction. Ordinary tree rows
        // and search results keep keyboard focus for repeated navigation.
        if kind == .csv || json?.parseError != nil { view.window?.makeFirstResponder(session.textView) }
    }

    func cancel() {
        hidePreview()
        csv?.cancelParsing()
        json?.cancel()
    }

    func showPreviewIfNeeded() {
        if preview?.state == .ready {
            preview?.resumeHighlighting()
            return
        }
        guard preview?.state == .idle || preview?.state == .cancelled else { return }
        if previewTask == nil { reloadPreview() }
    }

    func hidePreview() {
        previewGeneration &+= 1
        previewTask?.cancel()
        previewTask = nil
        preview?.cancel()
    }

    func reloadPreview(_ url: URL? = nil) {
        readingPosition = nil
        guard let preview, let url = url ?? session?.readOnlyURL else { return }
        hidePreview()
        let generation = previewGeneration
        previewTask = Task { @MainActor [weak self, weak preview] in
            guard !Task.isCancelled, self?.previewGeneration == generation, let preview else { return }
            await preview.load(url: url)
            if self?.previewGeneration == generation { self?.previewTask = nil }
        }
    }
}

/// Keeps document undo available when a read-only table/tree owns keyboard focus.
/// Native field editors still handle their own undo earlier in the responder chain.
@MainActor
final class DocumentPresentationView: NSView, NSUserInterfaceValidations {
    weak var session: EditorSession?
    override var undoManager: UndoManager? { session?.isReadOnly == true ? nil : session?.undoStack }
    @objc func undo(_ sender: Any?) { if session?.isReadOnly != true { session?.undoStack.undo() } }
    @objc func redo(_ sender: Any?) { if session?.isReadOnly != true { session?.undoStack.redo() } }
    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard session?.isReadOnly != true else { return false }
        if item.action == #selector(undo(_:)) { return session?.undoStack.canUndo == true }
        if item.action == #selector(redo(_:)) { return session?.undoStack.canRedo == true }
        return false
    }
}
