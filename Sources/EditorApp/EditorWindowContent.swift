import AppKit
import EditorCore
import EditorUI

/// Window controls reflect only the selected document. DocumentTabs owns the
/// displayed names, including disambiguation when a background tab arrives.
@MainActor
final class EditorWindowContent: NSView {
    let status = NSTextField(labelWithString: "")
    let toolbar: EditorToolbar
    var saveButton: NSToolbarItem { toolbar.save }
    var reloadButton: NSToolbarItem { toolbar.reload }
    var viewMode: NSSegmentedControl { toolbar.viewMode }
    let openingIndicator = NSProgressIndicator()

    let strip: DocumentTabStrip

    init(documents: DocumentTabs, target: EditorApplication) {
        let tabs = documents.view
        toolbar = EditorToolbar(target: target)
        strip = DocumentTabStrip(documents: documents, target: target)
        strip.onClose = { [weak target] id in target?.closeTab(id: id) }
        super.init(frame: .zero)
        openingIndicator.style = .spinning
        openingIndicator.controlSize = .small
        openingIndicator.isDisplayedWhenStopped = false
        tabs.tabViewType = .noTabsNoBorder
        tabs.allowsTruncatedLabels = true
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        for view in [strip, tabs, status, openingIndicator] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            openingIndicator.widthAnchor.constraint(equalToConstant: 16),
            openingIndicator.heightAnchor.constraint(equalToConstant: 16),
            openingIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            openingIndicator.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: 40),
            tabs.topAnchor.constraint(equalTo: strip.bottomAnchor),
            tabs.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -7),
            status.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(equalTo: openingIndicator.leadingAnchor, constant: -7),
            status.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            status.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { toolbar.install(in: window) }
    }

    func showOpening(_ url: URL?) {
        guard let url else {
            openingIndicator.stopAnimation(nil)
            openingIndicator.toolTip = nil
            openingIndicator.setAccessibilityLabel(nil)
            return
        }
        let text = L10n.format(.openingFile, FileDisplay.singleLine(url.lastPathComponent))
        openingIndicator.toolTip = text
        openingIndicator.setAccessibilityLabel(text)
        openingIndicator.startAnimation(nil)
    }

    func refresh(_ session: EditorSession, in documents: DocumentTabs, recoveryUnavailable: Bool) {
        let dirty = session.dirty
        documents.update(session, dirty: dirty)
        strip.update()
        guard let current = documents.current, let window else { return }
        // A new same-name tab can change the title of the focused document.
        let title = L10n.format(.windowTitle, documents.title(for: current), L10n.appName)
        if window.title != title { window.title = title }
        guard current === session else { return }
        if window.representedURL != session.documentURL { window.representedURL = session.documentURL }
        if window.isDocumentEdited != dirty { window.isDocumentEdited = dirty }
        toolbar.update(for: session)
        let text = statusText(for: session, dirty: dirty, recoveryUnavailable: recoveryUnavailable)
        if status.stringValue != text {
            status.stringValue = text
            status.toolTip = text
        }
    }

    private func statusText(for session: EditorSession, dirty: Bool, recoveryUnavailable: Bool) -> String {
        let path = session.documentURL.map { FileDisplay.sanitized($0.path) }
        if session.isReadOnly {
            var parts = [L10n.text(.readOnlyPreview)]
            if session.previewReason == .longLine { parts.append(L10n.text(.longLinePreview)) }
            if let path { parts.append(path) }
            return parts.joined(separator: "  ·  ")
        }
        let encoding = session.importEncoding.map { $0.rawValue + " → " + session.saveEncoding.displayName }
            ?? session.saveEncoding.displayName
        var parts = [encoding, SyntaxHighlighter.languageName(for: session.formatURL, override: session.languageOverride)]
        if recoveryUnavailable { parts.append(L10n.text(.recoveryUnavailable)) }
        if let index = session.lineRuler.currentIndex {
            switch index.newlineStyle {
            case .none: parts.append(L10n.text(.noLineEndings))
            case .mixed: parts.append(L10n.text(.mixedLineEndings))
            default: parts.append(index.newlineStyle.rawValue)
            }
        } else if session.lineRuler.lastError != nil { parts.append(L10n.text(.lineIndexUnavailable)) }
        if session.syntax.isLimited { parts.append(L10n.text(session.syntax.isDense ? .denseSyntax : .largeText)) }
        if session.usesLongLineLayout { parts.append(L10n.text(.longLineLayout)) }
        if dirty { parts.append(L10n.text(.unsaved)) }
        if session.saveRequest != nil { parts.append(L10n.text(.saving)) }
        else if session.reloadRequest != nil { parts.append(L10n.text(.reloading)) }
        else if session.diskChanged { parts.append(L10n.text(.diskChanged)) }
        parts.append(path ?? L10n.text(.newDocument))
        return parts.joined(separator: "  ·  ")
    }
}
