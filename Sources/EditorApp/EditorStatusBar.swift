import AppKit
import EditorCore
import EditorUI

/// File-level updates and frequent cursor changes have separate paths. The
/// latter must never ask for a document snapshot or a dirty-state comparison.
@MainActor
final class EditorStatusBar: NSView {
    let openingIndicator = NSProgressIndicator()
    let location = NSButton()
    let message = NSTextField(labelWithString: "")
    let position = NSButton()
    let language = NSButton()
    let encoding = NSTextField(labelWithString: "")
    let endings = NSTextField(labelWithString: "")
    private let warning = NSImageView()
    private weak var target: EditorApplication?
    private var documentURL: URL?
    private var urgent = false
    private var caret: CaretLocation?
    private(set) var stringValue = ""

    init(target: EditorApplication) {
        self.target = target
        super.init(frame: .zero)
        openingIndicator.style = .spinning
        openingIndicator.controlSize = .small
        openingIndicator.isDisplayedWhenStopped = false
        addSubview(openingIndicator)

        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        for field in [message, encoding, endings] {
            field.font = font
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            field.textColor = EditorTheme.secondary
            addSubview(field)
        }
        warning.image = EditorSymbol.image("exclamationmark.triangle.fill", size: 11)
        warning.contentTintColor = EditorTheme.warning
        warning.setAccessibilityElement(false)
        addSubview(warning)

        for button in [location, position, language] {
            button.isBordered = false
            button.bezelStyle = .accessoryBarAction
            button.font = font
            button.title = ""
            button.cell?.lineBreakMode = .byTruncatingMiddle
            button.contentTintColor = EditorTheme.secondary
            addSubview(button)
        }
        location.image = EditorSymbol.image("folder", size: 11)
        location.imagePosition = .imageLeading
        location.alignment = .left
        location.target = self
        location.action = #selector(reveal)
        position.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        position.toolTip = L10n.text(.goToLine) + "  ⌘L"
        position.target = target
        position.action = #selector(EditorApplication.goToLine)
        language.image = EditorSymbol.image("chevron.down", size: 8, weight: .semibold)
        language.imagePosition = .imageTrailing
        language.contentTintColor = EditorTheme.accent
        language.toolTip = L10n.text(.language)
        language.target = self
        language.action = #selector(chooseLanguage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @objc private func chooseLanguage() {
        target?.languageMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: language.bounds.maxY + 4), in: language)
    }

    @objc private func reveal() {
        if let documentURL { NSWorkspace.shared.activateFileViewerSelecting([documentURL]) }
    }

    func showOpening(_ url: URL?) {
        let text = url.map { L10n.format(.openingFile, FileDisplay.singleLine($0.lastPathComponent)) }
        openingIndicator.toolTip = text
        openingIndicator.setAccessibilityLabel(text)
        if url != nil { openingIndicator.startAnimation(nil) }
        else { openingIndicator.stopAnimation(nil) }
        needsLayout = true
    }

    func updatePosition(for session: EditorSession) {
        var value: CaretLocation?
        if !session.isReadOnly,
           !(session.presentation?.kind == .csv && session.presentation?.showsStructure == true),
           session.lineRuler.displayedRevision == session.revision,
           let index = session.lineRuler.currentIndex,
           let text = session.textView.textStorage?.mutableString {
            value = CaretLocation(source: text, index: index, range: session.textView.selectedRange())
        }
        guard caret != value else { return }
        caret = value
        position.title = value?.label ?? ""
        position.setAccessibilityLabel(position.title + " · " + L10n.text(.goToLine))
        needsLayout = true
    }

    func update(for session: EditorSession, dirty: Bool, recoveryUnavailable: Bool) {
        updatePosition(for: session)
        let path = session.documentURL.map { FileDisplay.sanitized($0.path) }
        let readOnly = session.isReadOnly
        let format = session.formatURL
        let type = format?.pathExtension.lowercased()
        let syntax = session.languageOverride == nil && (type == "csv" || type == "tsv")
            ? (type ?? "").uppercased()
            : SyntaxHighlighter.languageName(for: format, override: session.languageOverride)
        let encodingName = session.importEncoding.map { $0.rawValue + " → " + session.saveEncoding.displayName }
            ?? session.saveEncoding.displayName
        var alerts = [String]()
        var info = [String]()
        var newline = ""
        if readOnly {
            // The preview header already labels the view. Reserve the status
            // area for the reason and the document's location.
            if session.previewReason == .longLine { info.append(L10n.text(.longLinePreview)) }
        } else {
            if session.diskChanged { alerts.append(L10n.text(.diskChanged)) }
            if recoveryUnavailable { alerts.append(L10n.text(.recoveryUnavailable)) }
            if session.saveRequest != nil { info.append(L10n.text(.saving)) }
            else if session.reloadRequest != nil { info.append(L10n.text(.reloading)) }
            if let index = session.lineRuler.currentIndex {
                switch index.newlineStyle {
                case .none: break
                case .mixed: newline = L10n.text(.mixedLineEndings)
                default: newline = index.newlineStyle.rawValue
                }
            } else if session.lineRuler.lastError != nil { info.append(L10n.text(.lineIndexUnavailable)) }
            if session.syntax.isLimited { info.append(L10n.text(session.syntax.isDense ? .denseSyntax : .largeText)) }
            if session.usesLongLineLayout { info.append(L10n.text(.longLineLayout)) }
        }
        if path == nil && info.isEmpty { info.append(L10n.text(dirty ? .unsaved : .newDocument)) }
        var details = alerts + info
        if dirty && path != nil { details.append(L10n.text(.unsaved)) }
        if !readOnly { details += [newline, encodingName, syntax] }
        if let path { details.append(path) }
        let summary = details.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        guard stringValue != summary || documentURL != session.documentURL else { return }
        stringValue = summary
        toolTip = summary
        documentURL = session.documentURL
        if let url = documentURL, let path {
            let parent = url.deletingLastPathComponent().lastPathComponent
            location.title = FileDisplay.singleLine(parent + "  ›  " + url.lastPathComponent)
            location.toolTip = path + "\n" + L10n.text(.revealInFinder)
            location.setAccessibilityLabel(L10n.text(.revealInFinder) + " · " + path)
        } else {
            location.title = ""
            location.toolTip = nil
            location.setAccessibilityLabel(nil)
        }
        urgent = !alerts.isEmpty
        message.stringValue = (alerts + info).joined(separator: "  ·  ")
        message.toolTip = message.stringValue.isEmpty ? nil : message.stringValue
        message.textColor = urgent ? EditorTheme.warning : EditorTheme.secondary
        encoding.stringValue = readOnly ? "" : encodingName
        endings.stringValue = newline
        language.title = readOnly ? "" : syntax
        language.setAccessibilityLabel(L10n.text(.language) + " · " + syntax)
        needsLayout = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        (urgent ? EditorTheme.warningFill : EditorTheme.stripe).setFill()
        bounds.fill()
        EditorTheme.rule.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func layout() {
        super.layout()
        var left: CGFloat = 14
        var right = bounds.width - 14
        func place(_ view: NSView, x: CGFloat, width: CGFloat, height: CGFloat) {
            view.isHidden = width <= 0
            if width > 0 {
                view.frame = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
            }
        }
        if openingIndicator.toolTip != nil {
            place(openingIndicator, x: right - 16, width: 16, height: 16)
            right -= 27
        }
        place(warning, x: left, width: urgent ? 15 : 0, height: 16)
        if urgent { left += 20 }
        let hasMessage = !message.stringValue.isEmpty
        let messageWidth = hasMessage ? ceil(message.attributedStringValue.size().width) + 8 : 0
        // Reserve the left edge for file safety before considering metadata.
        let reserved = left + (urgent ? messageWidth : min(max(messageWidth, 120), bounds.width * 0.45))
        for control: NSControl in [language, encoding, endings, position] {
            let button = control as? NSButton
            let empty = (button?.title ?? control.stringValue).isEmpty
            // A truncating NSTextField can report the width of a previously
            // clipped frame. Measure the full label before placing it again.
            let width = button.map { ceil($0.intrinsicContentSize.width) + 5 }
                ?? ceil(control.attributedStringValue.size().width) + 8
            let show = !empty && right - width - 14 >= reserved
            // Labels draw from the top. Center their single-line height while
            // keeping the buttons' larger hit targets and centered titles.
            place(control, x: right - width, width: show ? width : 0,
                  height: button != nil ? 24 : control.intrinsicContentSize.height)
            if show { right -= width + 16 }
        }
        let width = min(messageWidth, right - left)
        place(message, x: left, width: width, height: message.intrinsicContentSize.height)
        if hasMessage { left += width + 15 }
        let available = right - left
        let locationWidth = min(ceil(location.intrinsicContentSize.width) + 6, available)
        place(location, x: left, width: documentURL != nil && available > 75 ? locationWidth : 0, height: 24)
    }
}
