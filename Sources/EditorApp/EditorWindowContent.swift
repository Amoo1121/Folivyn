import AppKit
import EditorCore
import EditorUI

/// Window controls reflect only the selected document. DocumentTabs owns the
/// displayed names, including disambiguation when a background tab arrives.
@MainActor
final class EditorWindowContent: NSView {
    let status: EditorStatusBar
    let toolbar: EditorToolbar
    var saveButton: NSToolbarItem { toolbar.save }
    var reloadButton: NSToolbarItem { toolbar.reload }
    var viewMode: NSSegmentedControl { toolbar.viewMode }
    var openingIndicator: NSProgressIndicator { status.openingIndicator }

    let strip: DocumentTabStrip
    let hint: LaunchHint

    init(documents: DocumentTabs, target: EditorApplication) {
        let tabs = documents.view
        toolbar = EditorToolbar(target: target)
        status = EditorStatusBar(target: target)
        hint = LaunchHint(target: target)
        strip = DocumentTabStrip(documents: documents, target: target)
        strip.context.close = { [weak target] id in target?.closeTab(id: id) }
        documents.didReorder = { [weak strip] in strip?.update() }
        super.init(frame: .zero)
        tabs.tabViewType = .noTabsNoBorder
        tabs.allowsTruncatedLabels = true
        for view in [strip, tabs, status, hint] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: 40),
            tabs.topAnchor.constraint(equalTo: strip.bottomAnchor),
            tabs.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: status.topAnchor),
            hint.topAnchor.constraint(equalTo: tabs.topAnchor),
            hint.bottomAnchor.constraint(equalTo: tabs.bottomAnchor),
            hint.leadingAnchor.constraint(equalTo: tabs.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: tabs.trailingAnchor),
            status.leadingAnchor.constraint(equalTo: leadingAnchor),
            status.trailingAnchor.constraint(equalTo: trailingAnchor),
            status.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { toolbar.install(in: window) }
    }

    func showOpening(_ url: URL?) {
        status.showOpening(url)
    }

    func refresh(_ session: EditorSession, in documents: DocumentTabs,
                 recoveryUnavailable: Bool, dirty knownDirty: Bool? = nil) {
        let dirty = knownDirty ?? session.dirty
        documents.update(session, dirty: dirty)
        strip.update()
        guard let current = documents.current, let window else { return }
        // A new same-name tab can change the title of the focused document.
        let title = L10n.format(.windowTitle, documents.title(for: current), L10n.appName)
        if window.title != title { window.title = title }
        hint.show(over: documents.isEmptyLaunchTab(current) ? current : nil)
        guard current === session else { return }
        if window.representedURL != session.documentURL { window.representedURL = session.documentURL }
        if window.isDocumentEdited != dirty { window.isDocumentEdited = dirty }
        toolbar.update(for: session)
        status.update(for: session, dirty: dirty, recoveryUnavailable: recoveryUnavailable)
    }
}
