import AppKit
import QuickLookUI
import EditorCore
import EditorUI

private final class PreviewSurface: NSView {
    weak var source: NSScrollView?

    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.stripe.setFill()
        bounds.fill()
        guard let frame = source?.frame else { return }
        EditorTheme.rule.setFill()
        for y in [frame.minY - 1, frame.maxY] {
            NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
        }
    }
}

/// A separate, read-only snapshot. This extension never owns an editable document.
@objc(FolivynPreviewViewController)
@MainActor
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let textView = FoldingTextView(usingTextLayoutManager: true)
    private let notice = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let syntax = SyntaxHighlighter()
    private var request: Task<Void, Never>?
    private var revision: UInt64 = 0
    private var displayedURL: URL?
    private var resumeColors = false
    var reader: @Sendable (URL) throws -> LoadedTextPreview = { try TextPreview.read($0) }

    override func loadView() {
        let content = PreviewSurface(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let lock = NSImageView()
        lock.image = NSImage(systemSymbolName: "lock", accessibilityDescription: nil)
        lock.contentTintColor = EditorTheme.accent
        lock.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: localized("preview.title"))
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = EditorTheme.ink
        title.toolTip = title.stringValue
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        notice.font = .systemFont(ofSize: 12, weight: .medium)
        notice.textColor = EditorTheme.warning
        notice.alignment = .right
        notice.lineBreakMode = .byTruncatingTail
        notice.setAccessibilityIdentifier("preview-notice")
        status.font = .systemFont(ofSize: 11)
        status.textColor = EditorTheme.secondary
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.unregisterDraggedTypes()
        EditorTheme.configureSource(textView, preview: true)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = EditorTheme.paper
        content.source = scroll
        for child in [lock, title, notice, scroll, status] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            lock.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 15),
            lock.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            lock.widthAnchor.constraint(equalToConstant: 15),
            title.leadingAnchor.constraint(equalTo: lock.trailingAnchor, constant: 5),
            title.trailingAnchor.constraint(lessThanOrEqualTo: notice.leadingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 11),
            notice.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            notice.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 11),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -8),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10)
        ])
        view = content
        preferredContentSize = NSSize(width: 800, height: 600)
    }

    nonisolated func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping @Sendable (Error?) -> Void) {
        // QLPreviewingController guarantees a main-thread call. Register the
        // request before returning so immediate dismissal can cancel it.
        MainActor.assumeIsolated {
            self.prepare(url, completionHandler: handler)
        }
    }

    private func prepare(_ url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        request?.cancel()
        revision &+= 1
        let expectedRevision = revision
        _ = view
        syntax.cancel()
        displayedURL = nil
        resumeColors = false
        textView.resetFolding()
        textView.string = ""
        notice.stringValue = ""
        notice.isHidden = true
        status.stringValue = localized("preview.loading")
        status.toolTip = status.stringValue
        let reader = self.reader
        request = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { handler(CocoaError(.userCancelled)); return }
            let read = Task.detached(priority: .userInitiated) { try reader(url) }
            let result = await withTaskCancellationHandler { await read.result } onCancel: { read.cancel() }
            guard let self, !Task.isCancelled, self.revision == expectedRevision else {
                handler(CocoaError(.userCancelled))
                return
            }
            switch result {
            case .success(let preview):
                self.displayedURL = url
                self.textView.string = preview.text
                var parts = [preview.encoding.displayName]
                if preview.truncated {
                    self.notice.stringValue = self.localized("preview.truncated")
                    self.notice.isHidden = false
                    parts.append(self.localized("preview.limit"))
                }
                if preview.text.isEmpty { parts.append(self.localized("preview.empty")) }
                self.status.stringValue = parts.joined(separator: "  ·  ")
                self.syntax.highlight(textView: self.textView, fileURL: url)
            case .failure(let error):
                self.textView.string = error.localizedDescription
                self.status.stringValue = self.localized("preview.unavailable")
            }
            self.status.toolTip = self.status.stringValue
            self.textView.setSelectedRange(NSRange(location: 0, length: 0))
            self.textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
            self.request = nil
            handler(nil)
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        request?.cancel()
        syntax.cancel()
        resumeColors = displayedURL != nil
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard resumeColors, let displayedURL else { return }
        resumeColors = false
        syntax.highlight(textView: textView, fileURL: displayedURL)
    }

    private func localized(_ key: String) -> String {
        Self.resources.localizedString(forKey: key, value: nil, table: nil)
    }

    static var resources: Bundle {
        #if SWIFT_PACKAGE
        return .module
        #else
        return Bundle(for: Self.self)
        #endif
    }
}
