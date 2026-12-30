import AppKit
import EditorUI

@MainActor
enum EditorSymbol {
    static func image(_ name: String, size: CGFloat = 14, weight: NSFont.Weight = .medium) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }

    static func draw(_ icon: NSImage, in rect: NSRect, color: NSColor, opacity: CGFloat = 1) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity,
                  respectFlipped: true, hints: nil)
        color.setFill()
        rect.fill(using: .sourceIn)
        NSGraphicsContext.current?.cgContext.endTransparencyLayer()
    }

    static func file(_ url: URL?, readOnly: Bool) -> (String, NSColor) {
        if readOnly { return ("doc.text.magnifyingglass", EditorTheme.secondary) }
        switch url?.pathExtension.lowercased() {
        case "csv", "tsv": return ("tablecells", EditorTheme.string)
        case "json", "jsonc", "jsonl", "ndjson": return ("curlybraces", EditorTheme.number)
        case "toml", "yaml", "yml", "ini", "conf", "env": return ("slider.horizontal.3", EditorTheme.variable)
        default: break
        }
        switch SyntaxLanguage.forFile(url) {
        case .none, .plainText: return ("doc.plaintext", EditorTheme.secondary)
        case .markdown: return ("text.justify.left", EditorTheme.key)
        case .shell: return ("terminal", EditorTheme.string)
        case .html, .xml: return ("chevron.left.forwardslash.chevron.right", EditorTheme.number)
        case .swift: return ("chevron.left.forwardslash.chevron.right", EditorTheme.number)
        case .python: return ("chevron.left.forwardslash.chevron.right", EditorTheme.key)
        default: return ("chevron.left.forwardslash.chevron.right", EditorTheme.keyword)
        }
    }
}

/// A native button keeps keyboard activation, accessibility and focus rings.
/// The drawing is deliberately quiet until the pointer enters.
@MainActor
final class SymbolButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false { didSet { needsDisplay = true } }
    var glyphColor = EditorTheme.secondary { didSet { needsDisplay = true } }
    var drawsBackground = false
    var showsDot = false { didSet { needsDisplay = true } }
    var size: CGFloat
    private var icon: NSImage?
    private var symbol: String
    private var glyphSize: CGFloat

    init(_ name: String, label: String, shortcut: String? = nil, size: CGFloat = 30,
         glyphSize: CGFloat = 14, target: AnyObject? = nil, action: Selector? = nil) {
        self.size = size
        self.glyphSize = glyphSize
        self.symbol = name
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        self.target = target
        self.action = action
        setLabel(label, shortcut: shortcut)
        icon = EditorSymbol.image(name, size: glyphSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setLabel(_ label: String, shortcut: String? = nil) {
        setAccessibilityLabel(label)
        toolTip = [label, shortcut].compactMap { $0 }.joined(separator: "  ")
    }

    func setSymbol(_ name: String) {
        guard name != symbol else { return }
        symbol = name
        icon = EditorSymbol.image(name, size: glyphSize)
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: size, height: size) }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        super.updateTrackingAreas()
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        let active = isEnabled && (hovering || isHighlighted)
        if showsDot && !active {
            EditorTheme.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 3.5, y: bounds.midY - 3.5, width: 7, height: 7)).fill()
            return
        }
        if active || drawsBackground {
            (isHighlighted ? EditorTheme.selection : active ? EditorTheme.hover : EditorTheme.stripe).setFill()
            let radius: CGFloat = size < 24 ? 5 : 8
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        guard let icon else { return }
        let rect = NSRect(x: (bounds.midX - icon.size.width / 2).rounded(),
                          y: (bounds.midY - icon.size.height / 2).rounded(),
                          width: icon.size.width, height: icon.size.height)
        EditorSymbol.draw(icon, in: rect, color: active ? EditorTheme.ink : glyphColor, opacity: isEnabled ? 1 : 0.36)
    }
}
