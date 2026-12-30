import AppKit
import EditorUI
import XCTest
@testable import EditorApp

final class EditorThemeTests: XCTestCase {
    @MainActor
    func testSourceTextRemainsLegibleAcrossNativeAppearances() throws {
        _ = NSApplication.shared
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua,
                     .accessibilityHighContrastDarkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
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
        func luminance(_ color: NSColor) -> Double {
            guard let rgb = color.usingColorSpace(.sRGB) else { XCTFail("Missing sRGB"); return 0 }
            func linear(_ x: Double) -> Double {
                x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        let f = luminance(foreground), b = luminance(background)
        let ratio = (max(f, b) + 0.05) / (min(f, b) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "Contrast in \(name) for \(foreground) on \(background)")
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
