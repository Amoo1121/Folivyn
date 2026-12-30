import AppKit
import EditorUI

@MainActor
enum FolivynArtwork {
    // The command-line target and test runner may have no bundled artwork.
    static let icon: NSImage? = {
        #if FOLIVYN_RENDER_CHECKS
        if let path = ProcessInfo.processInfo.environment["FOLIVYN_SHOT_ICON"] {
            return NSImage(contentsOfFile: path)
        }
        #endif
        return Bundle.main.url(forResource: "Folivyn", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
    }()

    static func imageView(side: CGFloat) -> NSImageView? {
        guard let icon else { return nil }
        let view = NSImageView(image: icon)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityElement(false)
        view.widthAnchor.constraint(equalToConstant: side).isActive = true
        view.heightAnchor.constraint(equalToConstant: side).isActive = true
        return view
    }
}

/// A hint laid over the very first empty editor. Only the Open button accepts
/// clicks. Typing, dropping files and selecting text stay with the document.
@MainActor
final class LaunchHint: NSView {
    let openButton = NSButton()
    private weak var storage: NSTextStorage?

    init(target: EditorApplication) {
        super.init(frame: .zero)
        let name = NSTextField(labelWithString: L10n.appName)
        name.textColor = EditorTheme.ink
        name.font = .systemFont(ofSize: 26, weight: .semibold)
        let hint = NSTextField(labelWithString: L10n.text(.welcomeHint))
        hint.textColor = EditorTheme.secondary
        hint.font = .systemFont(ofSize: 14)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        if let mark = FolivynArtwork.imageView(side: 88) { stack.addArrangedSubview(mark) }
        stack.addArrangedSubview(name)
        stack.addArrangedSubview(hint)
        stack.setCustomSpacing(21, after: hint)
        openButton.title = L10n.text(.welcomeOpen) + "    ⌘O"
        openButton.image = EditorSymbol.image("folder", size: 13)
        openButton.imagePosition = .imageLeading
        openButton.bezelStyle = .rounded
        openButton.controlSize = .large
        openButton.font = .systemFont(ofSize: 13, weight: .medium)
        openButton.contentTintColor = EditorTheme.accent
        openButton.setAccessibilityLabel(L10n.text(.welcomeOpen))
        openButton.target = target
        openButton.action = #selector(EditorApplication.openDocument)
        stack.addArrangedSubview(openButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 6),
            openButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 156)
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
        guard !isHidden, let hit = super.hitTest(point), hit.isDescendant(of: openButton) else { return nil }
        return hit
    }
}
