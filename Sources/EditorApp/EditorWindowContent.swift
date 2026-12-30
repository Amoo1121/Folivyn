import AppKit
import EditorCore
import EditorUI

/// Window controls reflect only the selected document. DocumentTabs owns the
/// displayed names, including disambiguation when a background tab arrives.
@MainActor
final class EditorWindowContent: NSView {
    let status = NSTextField(labelWithString: "")
    let saveButton: NSButton
    let reloadButton: NSButton
    let viewMode = NSSegmentedControl()
    let openingIndicator = NSProgressIndicator()

    let strip: DocumentTabStrip

    init(documents: DocumentTabs, target: EditorApplication) {
        let tabs = documents.view
        strip = DocumentTabStrip(documents: documents, target: target)
        strip.onClose = { [weak target] id in target?.closeTab(id: id) }
        let open = NSButton(title: L10n.text(.open), target: target, action: #selector(EditorApplication.openDocument))
        saveButton = NSButton(title: L10n.text(.save), target: target, action: #selector(EditorApplication.saveDocument))
        reloadButton = NSButton(title: L10n.text(.reload), target: target, action: #selector(EditorApplication.reloadDocument))
        super.init(frame: .zero)
        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 8
        for button in [open, saveButton, reloadButton] {
            button.bezelStyle = .rounded
            toolbar.addArrangedSubview(button)
        }
        viewMode.segmentCount = 2
        viewMode.setLabel(L10n.text(.sourceView), forSegment: 0)
        viewMode.trackingMode = .selectOne
        viewMode.target = target
        viewMode.action = #selector(EditorApplication.changeViewMode(_:))
        viewMode.setAccessibilityIdentifier("document-view-mode")
        toolbar.addArrangedSubview(viewMode)
        openingIndicator.style = .spinning
        openingIndicator.controlSize = .small
        openingIndicator.isDisplayedWhenStopped = false
        toolbar.addArrangedSubview(openingIndicator)
        tabs.tabViewType = .noTabsNoBorder
        tabs.allowsTruncatedLabels = true
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        for view in [toolbar, strip, tabs, status] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            toolbar.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            strip.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 8),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: 40),
            tabs.topAnchor.constraint(equalTo: strip.bottomAnchor),
            tabs.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -7),
            status.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            status.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            status.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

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
        reloadButton.isEnabled = session.documentURL != nil && session.reloadRequest == nil && session.saveRequest == nil
        saveButton.isEnabled = !session.isReadOnly && session.saveRequest?.isCancelling != true
        viewMode.isHidden = session.presentation?.supportsStructure != true
        if !viewMode.isHidden {
            viewMode.setLabel(session.presentation?.structureTitle ?? "", forSegment: 1)
            viewMode.selectedSegment = session.presentation?.showsStructure == true ? 1 : 0
        }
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
