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

/// Only the file actions accept clicks. The rest of the first empty editor
/// remains available to the text input client and the file-drop destination.
@MainActor
final class LaunchHint: NSView {
    let openButton = NSButton()
    let recentButton = NSButton()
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
        if let mark = FolivynArtwork.imageView(side: 84) {
            let pages = WelcomePages()
            pages.addSubview(mark)
            mark.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                mark.centerXAnchor.constraint(equalTo: pages.centerXAnchor),
                mark.centerYAnchor.constraint(equalTo: pages.centerYAnchor)
            ])
            stack.addArrangedSubview(pages)
        }
        stack.addArrangedSubview(name)
        stack.addArrangedSubview(hint)
        stack.setCustomSpacing(21, after: hint)
        openButton.title = L10n.text(.welcomeOpen) + "    ⌘O"
        openButton.image = EditorSymbol.image("folder", size: 13)
        openButton.imagePosition = .imageLeading
        openButton.bezelStyle = .rounded
        openButton.controlSize = .large
        openButton.font = .systemFont(ofSize: 13, weight: .medium)
        openButton.bezelColor = EditorTheme.accent
        #if compiler(>=6.2)
        if #available(macOS 26, *) { openButton.tintProminence = .primary }
        #endif
        openButton.setAccessibilityLabel(L10n.text(.welcomeOpen))
        openButton.target = target
        openButton.action = #selector(EditorApplication.openDocument)
        recentButton.title = L10n.text(.openRecent)
        recentButton.setAccessibilityLabel(recentButton.title)
        recentButton.image = EditorSymbol.image("chevron.down", size: 10, weight: .semibold)
        recentButton.imagePosition = .imageTrailing
        recentButton.bezelStyle = .rounded
        recentButton.controlSize = .large
        recentButton.font = openButton.font
        recentButton.target = target
        recentButton.action = #selector(EditorApplication.openRecentFromWelcome(_:))
        let actions = NSStackView(views: [openButton, recentButton])
        actions.spacing = 10
        actions.alignment = .centerY
        stack.addArrangedSubview(actions)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 6),
            openButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 158),
            recentButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 118)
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

/// Two sheets behind the app mark use the same syntax colors as the editor.
/// They scale with the display and do not need a second set of bitmap assets.
@MainActor
private final class WelcomePages: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 180, height: 88) }

    override func draw(_ dirtyRect: NSRect) {
        for direction in [CGFloat(-1), 1] {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            var transform = AffineTransform()
            transform.translate(x: bounds.midX + direction * 39, y: bounds.midY - 1)
            transform.rotate(byDegrees: -direction * 14)
            (transform as NSAffineTransform).concat()
            let page = NSBezierPath(roundedRect: NSRect(x: -23, y: -28, width: 46, height: 56),
                                    xRadius: 7, yRadius: 7)
            EditorTheme.stripe.setFill()
            page.fill()
            EditorTheme.rule.setStroke()
            page.lineWidth = 1
            page.stroke()
            let marks: [(CGFloat, CGFloat, NSColor)] = [
                (13, 27, EditorTheme.key), (5, 20, EditorTheme.accent),
                (-3, 28, EditorTheme.keyword), (-11, 16, EditorTheme.subdued)
            ]
            for (top, width, color) in marks {
                color.withAlphaComponent(0.43).setFill()
                let line = NSRect(x: direction < 0 ? -14 : 14 - width, y: top, width: width, height: 2.5)
                NSBezierPath(roundedRect: line, xRadius: 1.25, yRadius: 1.25).fill()
            }
        }
    }
}
