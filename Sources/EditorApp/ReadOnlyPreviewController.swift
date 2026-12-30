import AppKit
import EditorCore
import EditorUI

/// A bounded, independent snapshot. The host decides which files need this view
/// and disables document editing/saving commands while its tab is selected.
@MainActor
final class ReadOnlyPreviewController: NSViewController {
    struct Strings {
        var title = "Read-only preview"
        var loading = "Reading preview…"
        var cancelled = "Preview cancelled. Reload to try again."
        var unavailable = "Preview unavailable"
        var empty = "Empty text file"
        var complete = "Complete text preview"
        var truncated = "Showing only the start of this file"
        var budget = "Find searches only this preview (up to 200 KiB or 2,000 lines)."
        var openWithSystem = "Open with System App…"
        var revealInFinder = "Show in Finder"
        var fileSizeUnknown = "File size unavailable"
        var sourceByteCount: (Int64) -> String = { "File size observed: \($0) bytes" }
        var previewByteCount: (Int) -> String = { "Displayed text: \($0) bytes (excluding BOM)" }
    }

    enum State: Equatable {
        case idle, loading, ready, unavailable, cancelled
    }

    typealias Reader = @Sendable (URL) throws -> LoadedTextPreview

    let textView: FoldingTextView = ReadOnlyPreviewTextView(usingTextLayoutManager: true)
    private(set) var fileURL: URL?
    private(set) var state: State = .idle {
        didSet { if state != oldValue { stateChanged?() } }
    }
    var stateChanged: (() -> Void)?
    private(set) var preview: LoadedTextPreview?
    /// Metadata observed immediately before reading; not an atomic disk snapshot.
    private(set) var sourceByteCount: Int64?
    private(set) var displayedByteCount: Int?
    private(set) var errorDescription: String?

    private let strings: Strings
    private let reader: Reader
    private var showingFinderAction = false
    private let revealInFinder: (URL) -> Bool
    private let onOpenWithSystem: (URL) -> Void
    private let onReveal: (URL) -> Void
    private let syntax = SyntaxHighlighter()
    private var resumeColors = false
    private let summary = NSTextField(labelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let errorMessage = NSTextField(wrappingLabelWithString: "")
    private let openButton = NSButton()
    private var revision: UInt64 = 0
    private var readTask: Task<ReadResult, Never>?

    init(strings: Strings = Strings(),
         reader: @escaping Reader = { try TextPreview.read($0) },
         revealInFinder: @escaping (URL) -> Bool = { _ in false },
         onReveal: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
         onOpenWithSystem: @escaping (URL) -> Void) {
        self.strings = strings
        self.reader = reader
        self.revealInFinder = revealInFinder
        self.onReveal = onReveal
        self.onOpenWithSystem = onOpenWithSystem
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    deinit { readTask?.cancel() }

    override var undoManager: UndoManager? { nil }

    override func loadView() {
        view = StructuredPane(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let icon = NSImageView()
        icon.image = EditorSymbol.image("lock", size: 13)
        icon.contentTintColor = EditorTheme.accent
        icon.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: strings.title)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = EditorTheme.ink
        summary.font = .systemFont(ofSize: 12, weight: .medium)
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.setAccessibilityIdentifier("readonly-preview-summary")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        openButton.title = strings.openWithSystem
        openButton.bezelStyle = .rounded
        openButton.controlSize = .small
        openButton.target = self
        openButton.action = #selector(openWithSystem)
        openButton.isEnabled = false
        openButton.setAccessibilityIdentifier("readonly-open-system")
        let header = NSStackView(views: [icon, title, summary, spacer, openButton])
        header.spacing = 6
        header.setCustomSpacing(18, after: title)
        let topRule = StructureDivider()
        let bottomRule = StructureDivider()

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        EditorTheme.configureSource(textView, preview: true)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.unregisterDraggedTypes()
        textView.setAccessibilityIdentifier("readonly-preview-text")
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = EditorTheme.paper
        status.font = .systemFont(ofSize: 11)
        status.textColor = EditorTheme.secondary
        status.setAccessibilityIdentifier("readonly-preview-status")
        errorMessage.font = .systemFont(ofSize: 12)
        errorMessage.textColor = EditorTheme.warning
        errorMessage.isSelectable = true
        errorMessage.setAccessibilityIdentifier("readonly-preview-error")
        errorMessage.isHidden = true
        let banner = NSStackView(views: [header, errorMessage])
        banner.orientation = .vertical
        banner.alignment = .leading
        banner.distribution = .fill
        header.distribution = .fill
        header.detachesHiddenViews = false
        banner.spacing = 8
        for child in [banner, topRule, scroll, bottomRule, status] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            banner.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            header.widthAnchor.constraint(equalTo: banner.widthAnchor),
            errorMessage.widthAnchor.constraint(equalTo: banner.widthAnchor),
            topRule.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 10),
            topRule.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topRule.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topRule.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomRule.topAnchor),
            bottomRule.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomRule.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomRule.heightAnchor.constraint(equalToConstant: 1),
            status.topAnchor.constraint(equalTo: bottomRule.bottomAnchor, constant: 8),
            status.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
    }

    /// Call from a task owned by the host tab. Reading and metadata lookup happen
    /// off the main actor; cancellation never publishes a partial or stale result.
    func load(url: URL) async {
        guard !Task.isCancelled else { return }
        cancelPendingRead()
        resumeColors = false
        let expectedRevision = revision
        _ = view
        fileURL = url
        preview = nil
        sourceByteCount = nil
        displayedByteCount = nil
        errorDescription = nil
        if let scroll = textView.enclosingScrollView, scroll.isFindBarVisible {
            // Dismissing a focused find field during Reload otherwise leaves
            // the window itself handling the next arrow or page-down key.
            if let window = scroll.window, let responder = window.firstResponder as? NSView,
               responder.isDescendant(of: scroll) {
                window.makeFirstResponder(textView)
            }
            scroll.isFindBarVisible = false
        }
        textView.resetFolding()
        textView.string = ""
        errorMessage.stringValue = ""
        errorMessage.isHidden = true
        openButton.isEnabled = LocalDocumentURL.accepts(url)
        showingFinderAction = openButton.isEnabled && revealInFinder(url)
        openButton.title = showingFinderAction ? strings.revealInFinder : strings.openWithSystem
        state = .loading
        show(strings.loading)

        let read = reader
        let task = Task.detached(priority: .userInitiated) {
            guard LocalDocumentURL.accepts(url) else {
                return ReadResult(result: .failure(DocumentFileError.invalidURL(url)), byteCount: nil)
            }
            if Task.isCancelled {
                return ReadResult(result: .failure(CancellationError()), byteCount: nil)
            }
            do {
                let preview = try read(url)
                return ReadResult(result: .success(preview), byteCount: preview.sourceByteCount)
            } catch {
                // No prefix was returned. A fallback lookup only informs the error message.
                let target = url.standardizedFileURL.resolvingSymlinksInPath()
                let attributes = try? FileManager.default.attributesOfItem(atPath: target.path)
                let bytes = attributes?[.type] as? FileAttributeType == .typeRegular
                    ? (attributes?[.size] as? NSNumber)?.int64Value : nil
                return ReadResult(result: .failure(error), byteCount: bytes)
            }
        }
        readTask = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard revision == expectedRevision else { return }
        readTask = nil
        guard !Task.isCancelled else { showCancelled(); return }
        sourceByteCount = result.byteCount
        switch result.result {
        case .success(let loaded):
            preview = loaded
            textView.string = loaded.text
            let byteCount: Int
            switch loaded.encoding {
            case .utf8, .utf8BOM: byteCount = loaded.text.utf8.count
            case .utf16LittleEndianBOM, .utf16BigEndianBOM: byteCount = loaded.text.utf16.count * 2
            }
            displayedByteCount = byteCount
            state = .ready
            let summary = loaded.truncated ? strings.truncated : loaded.text.isEmpty ? strings.empty : strings.complete
            let details = [loaded.encoding.displayName, strings.previewByteCount(byteCount), sizeDescription]
                .joined(separator: "  ·  ")
            show(summary, warning: loaded.truncated, details: loaded.truncated ? strings.budget + "\n" + details : details)
            syntax.highlight(textView: textView, fileURL: url)
        case .failure(is CancellationError):
            showCancelled()
        case .failure(let error):
            state = .unavailable
            errorDescription = error.localizedDescription
            errorMessage.stringValue = error.localizedDescription
            errorMessage.isHidden = false
            show(strings.unavailable, warning: true, details: sizeDescription)
        }
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.enclosingScrollView?.contentView.scroll(to: .zero)
    }

    /// Invalidates publication even if a reader ignores cooperative cancellation.
    /// A completed preview stays visible when its tab is temporarily hidden.
    func cancel() {
        cancelPendingRead()
        resumeColors = state == .ready
        if state == .loading { showCancelled() }
    }

    func resumeHighlighting() {
        guard resumeColors, state == .ready, let fileURL else { return }
        resumeColors = false
        syntax.highlight(textView: textView, fileURL: fileURL)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        resumeHighlighting()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        cancel()
    }

    @objc func openWithSystem() {
        guard let fileURL, LocalDocumentURL.accepts(fileURL) else { return }
        // A Finder action must stay a reveal even if the file association
        // changes while the tab is open. Recheck before launching another app.
        if showingFinderAction || revealInFinder(fileURL) {
            showingFinderAction = true
            openButton.title = strings.revealInFinder
            onReveal(fileURL)
            return
        }
        onOpenWithSystem(fileURL)
    }

    private var sizeDescription: String {
        sourceByteCount.map(strings.sourceByteCount) ?? strings.fileSizeUnknown
    }

    private func cancelPendingRead() {
        revision &+= 1
        readTask?.cancel()
        readTask = nil
        syntax.cancel()
    }

    private func showCancelled() {
        state = .cancelled
        show(strings.cancelled, warning: true)
    }

    private func show(_ message: String, warning: Bool = false, details: String = "") {
        summary.stringValue = message
        summary.textColor = warning ? EditorTheme.warning : EditorTheme.secondary
        summary.toolTip = message
        status.stringValue = details
        status.toolTip = details
    }

    private struct ReadResult: Sendable {
        let result: Result<LoadedTextPreview, Error>
        let byteCount: Int64?
    }
}

/// Keeps text selection/copy, but does not accept input, Services replacements,
/// dropped file paths, or the host document's undo manager.
@MainActor
private final class ReadOnlyPreviewTextView: FoldingTextView {
    #if FOLIVYN_WINDOW_CHECKS
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        WindowChecks.active?.didDrawData(self, in: dirtyRect)
    }
    #endif

    override var undoManager: UndoManager? { nil }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
    override func readSelection(from pboard: NSPasteboard) -> Bool { false }
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
    override func insertText(_ string: Any, replacementRange: NSRange) {}
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {}
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool { false }
}
