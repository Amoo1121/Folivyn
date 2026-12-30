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

    public static let paper = color(0xFFFFFF, 0x171B22, strongDark: 0x101216)
    public static let ink = color(0x192638, 0xE4EAF0, strongLight: 0x090F16, strongDark: 0xFFFFFF)
    public static let secondary = color(0x59687A, 0xA5B3C4, strongLight: 0x364253, strongDark: 0xD0D9E5)
    public static let subdued = color(0x637080, 0x94A4B7, strongLight: 0x414D5D, strongDark: 0xC7D0DB)
    public static let accent = color(0x006D67, 0x63D9CE, strongLight: 0x00514C, strongDark: 0x89F3E8)
    public static let stripe = color(0xF6F9FA, 0x1D222B)
    public static let chrome = color(0xF0F3F6, 0x222833)
    public static let hover = color(0xE5EBEF, 0x303846)
    public static let rule = color(0xDCE3E8, 0x343D4C, strongLight: 0x778595, strongDark: 0x8291A4)
    public static let fineRule = color(0xEBEFF2, 0x29303B, strongLight: 0xA2ADBA, strongDark: 0x607080)
    public static let activeLine = color(0xF0F7F7, 0x1D3039)
    public static let selection = color(0xC4E8E6, 0x294F5B)
    public static let warning = color(0x944308, 0xFFC180)
    public static let warningFill = color(0xFFF3DC, 0x3A2C21)

    public static let string = color(0x08684E, 0x76D6B7)
    public static let key = color(0x075F8E, 0x7DC7F8)
    public static let comment = color(0x5A687A, 0x9EAEC2, strongLight: 0x394759, strongDark: 0xC9D6E7)
    public static let keyword = color(0x7041A9, 0xCCB2FF)
    public static let number = color(0xAB481F, 0xFFAF8C)
    public static let variable = color(0x9C3566, 0xF1A6C9)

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
