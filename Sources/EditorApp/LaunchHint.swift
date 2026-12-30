import AppKit
import EditorUI

@MainActor
final class FolivynMarkView: NSView {
    private let markSize: NSSize

    init(height: CGFloat) {
        markSize = NSSize(width: (height * FolivynMark.size.width / FolivynMark.size.height).rounded(), height: height)
        super.init(frame: NSRect(origin: .zero, size: markSize))
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { markSize }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        FolivynMark.draw(in: context, rect: bounds, ink: EditorTheme.ink.cgColor, accent: EditorTheme.accent.cgColor)
    }
}

/// Only the file actions accept clicks. The rest of the first empty editor
/// remains available to the text input client and the file-drop destination.
@MainActor
final class LaunchHint: NSView {
    let openButton: NSButton = WelcomeButton(primary: true)
    let recentButton: NSButton = WelcomeButton(primary: false)
    private weak var storage: NSTextStorage?

    init(target: EditorApplication) {
        super.init(frame: .zero)
        let name = NSTextField(labelWithString: L10n.appName)
        name.textColor = EditorTheme.ink
        name.font = .systemFont(ofSize: 25, weight: .semibold)
        let hint = NSTextField(labelWithString: L10n.text(.welcomeHint))
        hint.textColor = EditorTheme.secondary
        hint.font = .systemFont(ofSize: 13)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        let mark = FolivynMarkView(height: 44)
        stack.addArrangedSubview(mark)
        stack.setCustomSpacing(15, after: mark)
        stack.addArrangedSubview(name)
        stack.addArrangedSubview(hint)
        stack.setCustomSpacing(21, after: hint)
        openButton.title = L10n.text(.welcomeOpen)
        openButton.setAccessibilityLabel(openButton.title)
        openButton.toolTip = openButton.title + "  ⌘O"
        openButton.target = target
        openButton.action = #selector(EditorApplication.openDocument)
        recentButton.title = L10n.text(.openRecent)
        recentButton.setAccessibilityLabel(recentButton.title)
        recentButton.target = target
        recentButton.action = #selector(EditorApplication.openRecentFromWelcome(_:))
        let actions = NSStackView(views: [openButton, recentButton])
        actions.spacing = 8
        actions.alignment = .centerY
        stack.addArrangedSubview(actions)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 4)
        ])
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(over session: EditorSession?) {
        let next = session?.textView.textStorage
        guard storage !== next || isHidden != (next == nil) else { return }
        NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: storage)
        storage = next
        isHidden = next == nil
        if let next {
            NotificationCenter.default.addObserver(self, selector: #selector(edited),
                name: NSTextStorage.didProcessEditingNotification, object: next)
        }
    }

    @objc private func edited() {
        if storage?.length != 0 { show(over: nil) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let hit = super.hitTest(point),
              hit.isDescendant(of: openButton) || hit.isDescendant(of: recentButton) else { return nil }
        return hit
    }
}

/// Preserve native button activation and accessibility. Lay out the label
/// and its hint on a common baseline, with no space characters for padding.
@MainActor
private final class WelcomeButton: NSButton {
    private let primary: Bool

    init(primary: Bool) {
        self.primary = primary
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        font = .systemFont(ofSize: 13, weight: .medium)
        if !primary { image = EditorSymbol.image("chevron.down", size: 10, weight: .medium) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var label: NSAttributedString {
        let foreground = primary ? EditorTheme.paper : EditorTheme.ink
        return NSAttributedString(string: title, attributes: [
            .font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: foreground
        ])
    }

    private var shortcut: NSAttributedString {
        NSAttributedString(string: "⌘O", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: EditorTheme.paper.withAlphaComponent(0.8)
        ])
    }

    override var intrinsicContentSize: NSSize {
        let trailing = primary ? shortcut.size().width + 16 : (image?.size.width ?? 0) + 9
        return NSSize(width: ceil(label.size().width + trailing) + 30, height: 32)
    }

    override func draw(_ dirtyRect: NSRect) {
        let pressed = isHighlighted
        let fill = primary ? (pressed ? EditorTheme.accent : EditorTheme.ink)
                           : (pressed ? EditorTheme.hover : EditorTheme.stripe)
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        let text = label
        let y = ((bounds.height - text.size().height) / 2).rounded()
        text.draw(at: NSPoint(x: 15, y: y))
        if primary {
            let hint = shortcut
            hint.draw(at: NSPoint(x: (bounds.width - 15 - hint.size().width).rounded(), y: y))
        } else if let image {
            let rect = NSRect(x: bounds.width - 15 - image.size.width, y: ((bounds.height - image.size.height) / 2).rounded(),
                              width: image.size.width, height: image.size.height)
            EditorSymbol.draw(image, in: rect, color: EditorTheme.secondary)
        }
    }
}
