import AppKit

/// Shared by the editor and both local previews. Keep colors dynamic so
/// an appearance change does not require retokenizing an open document.
@MainActor
public enum EditorTheme {
    private static func color(_ light: Int, _ dark: Int, strongLight: Int? = nil, strongDark: Int? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let value: Int
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: value = dark
            case .accessibilityHighContrastDarkAqua: value = strongDark ?? dark
            case .accessibilityHighContrastAqua: value = strongLight ?? light
            default: value = light
            }
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }

    public static let paper = color(0xFEFEFD, 0x1B1C1F, strongLight: 0xFFFFFF, strongDark: 0x101113)
    public static let ink = color(0x22242A, 0xE9E9EB, strongLight: 0x101114, strongDark: 0xFFFFFF)
    public static let secondary = color(0x535860, 0xB3B7C1, strongLight: 0x33363D, strongDark: 0xD9DDE5)
    public static let subdued = color(0x5E616B, 0xAAB0BB, strongLight: 0x42444D, strongDark: 0xCBCED5)
    public static let accent = color(0x3E5591, 0xA7BCF6, strongLight: 0x253E7D, strongDark: 0xC4D3FF)
    public static let stripe = color(0xF8F8F7, 0x212226)
    public static let chrome = color(0xF3F3F2, 0x25262B)
    public static let hover = color(0xE8E9EB, 0x32343A)
    public static let rule = color(0xDEDFE1, 0x393B42, strongLight: 0x777B83, strongDark: 0x858992)
    public static let fineRule = color(0xEDEDEE, 0x2D2F34, strongLight: 0x9DA0A6, strongDark: 0x676B72)
    public static let activeLine = color(0xF2F5FB, 0x252C39)
    public static let selection = color(0xD9E4FA, 0x2D3F62)
    public static let warning = color(0x8E460E, 0xF5C38D, strongLight: 0x6D3008, strongDark: 0xFFD39C)
    public static let warningFill = color(0xFCF2E5, 0x362B22)

    public static let string = color(0x28604C, 0x98CFB5)
    public static let key = color(0x22587E, 0x94C7ED)
    public static let comment = color(0x5A606A, 0xA8B1C1, strongLight: 0x3C4049, strongDark: 0xCED3E0)
    public static let keyword = color(0x664491, 0xC9B4F4)
    public static let number = color(0x90411C, 0xEFB998)
    public static let variable = color(0x8A365A, 0xE8ADCA)

    public static func configureSource(_ view: NSTextView, preview: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        view.defaultParagraphStyle = style
        view.font = .monospacedSystemFont(ofSize: preview ? 13 : 14, weight: .regular)
        view.textColor = ink
        view.typingAttributes[.paragraphStyle] = style
        view.backgroundColor = paper
        view.insertionPointColor = accent
        view.selectedTextAttributes = [.backgroundColor: selection, .foregroundColor: ink]
        view.textContainerInset = NSSize(width: preview ? 16 : 12, height: 18)
    }
}
