import AppKit
import EditorUI
import XCTest
@testable import EditorApp

/// AppKit uses the high-contrast names for matching. Supply the match to
/// the real dynamic colors without changing system settings.
private final class PaletteAppearance: NSAppearance {
    private let match: NSAppearance.Name

    init(_ match: NSAppearance.Name) {
        self.match = match
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override func bestMatch(from appearances: [NSAppearance.Name]) -> NSAppearance.Name? {
        appearances.contains(match) ? match : super.bestMatch(from: appearances)
    }
}

final class EditorThemeTests: XCTestCase {
    @MainActor
    func testHigherContrastStrengthensTextAndRulesInBothPalettes() {
        _ = NSApplication.shared
        func resolved(_ name: NSAppearance.Name, _ foreground: NSColor) -> Double {
            var ratio = 0.0
            PaletteAppearance(name).performAsCurrentDrawingAppearance {
                ratio = contrast(foreground, EditorTheme.paper)
            }
            return ratio
        }
        let pairs: [(NSAppearance.Name, NSAppearance.Name)] = [
            (.aqua, .accessibilityHighContrastAqua), (.darkAqua, .accessibilityHighContrastDarkAqua)
        ]
        for (base, increased) in pairs {
            for color in [EditorTheme.ink, EditorTheme.secondary, EditorTheme.rule] {
                XCTAssertGreaterThan(resolved(increased, color), resolved(base, color), increased.rawValue)
            }
        }
    }

    @MainActor
    func testSourceTextRemainsLegibleAcrossPalettes() throws {
        _ = NSApplication.shared
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua,
                     .accessibilityHighContrastDarkAqua] {
            let high = name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua
            let appearance = high ? PaletteAppearance(name) : try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                let foregrounds = [EditorTheme.ink, EditorTheme.comment, EditorTheme.keyword, EditorTheme.key,
                    EditorTheme.variable, EditorTheme.number, EditorTheme.string, EditorTheme.accent]
                for foreground in foregrounds {
                    for background in [EditorTheme.paper, EditorTheme.activeLine, EditorTheme.stripe] {
                        checkContrast(foreground, background, in: name)
                    }
                }
                // A selected CSV or JSON row keeps the colors of the value,
                // row number, disclosure and any missing-field placeholder.
                for color in foregrounds + [EditorTheme.subdued, EditorTheme.secondary, EditorTheme.warning] {
                    checkContrast(color, EditorTheme.selection, in: name)
                }
                for background in [EditorTheme.stripe, EditorTheme.chrome, EditorTheme.hover, EditorTheme.warningFill] {
                    for color in [EditorTheme.secondary, EditorTheme.accent, EditorTheme.warning] {
                        checkContrast(color, background, in: name)
                    }
                }
                checkContrast(EditorTheme.subdued, EditorTheme.paper, in: name)
                let ink = EditorTheme.ink.usingColorSpace(.sRGB)?.redComponent ?? 0.5
                XCTAssertEqual(ink < 0.5, name == .aqua || name == .accessibilityHighContrastAqua)
            }
        }
    }

    @MainActor
    private func checkContrast(_ foreground: NSColor, _ background: NSColor, in name: NSAppearance.Name) {
        XCTAssertGreaterThanOrEqual(contrast(foreground, background), 4.5,
                                    "Contrast in \(name) for \(foreground) on \(background)")
    }

    @MainActor
    private func contrast(_ foreground: NSColor, _ background: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            guard let rgb = color.usingColorSpace(.sRGB) else { XCTFail("Missing sRGB"); return 0 }
            func linear(_ x: Double) -> Double {
                x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        let f = luminance(foreground), b = luminance(background)
        return (max(f, b) + 0.05) / (min(f, b) + 0.05)
    }

    @MainActor
    func testEditorKeepsMonospacedTextAndExtraLeadingAfterTyping() throws {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.detach() }
        let view = session.textView
        view.insertText("abc\ndef", replacementRange: NSRange(location: 0, length: 0))
        let storage = try XCTUnwrap(view.textStorage)
        for offset in [0, 4] {
            let paragraph = storage.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle
            let font = storage.attribute(.font, at: offset, effectiveRange: nil) as? NSFont
            XCTAssertGreaterThan(try XCTUnwrap(paragraph).lineSpacing, 0)
            XCTAssertTrue(try XCTUnwrap(font).isFixedPitch)
        }
        XCTAssertEqual(view.string, "abc\ndef")
        XCTAssertEqual(view.selectedRange().location, 7)
    }
}
