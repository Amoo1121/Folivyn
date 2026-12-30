import AppKit
import XCTest
@testable import EditorApp

final class StatusBarAlignmentTests: XCTestCase {
    @MainActor
    func testMetadataLabelsShareTheButtonTextBaseline() async throws {
        _ = NSApplication.shared
        let target = EditorApplication()
        let bar = EditorStatusBar(target: target)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 32),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = bar
        defer { window.close() }

        // Match the glyphs so descenders and font fallback cannot masquerade
        // as baseline differences. Keep the actual language button and arrow.
        for (width, sample, appearance) in [(980, "UTF-8", NSAppearance.Name.aqua), (600, "纯文本", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(NSSize(width: width, height: 32))
            bar.language.title = sample
            bar.position.title = sample
            for field in [bar.message, bar.endings, bar.encoding] { field.stringValue = sample }
            bar.needsLayout = true
            window.layoutIfNeeded()
            bar.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
            bar.cacheDisplay(in: bar.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / bar.bounds.width
            let center = try inkCenter(of: bar.language, in: image, scale: scale)
            for control: NSControl in [bar.position, bar.endings, bar.encoding, bar.message] {
                XCTAssertFalse(control.isHidden)
                XCTAssertEqual(try inkCenter(of: control, in: image, scale: scale), center, accuracy: 0.5,
                               "\(sample) in \(control)")
            }
        }
    }

    @MainActor
    private func inkCenter(of view: NSView, in image: NSBitmapImageRep, scale: CGFloat) throws -> CGFloat {
        let xRange = Int(view.frame.minX * scale)..<Int(view.frame.maxX * scale)
        var rows = [Int]()
        for y in 0..<image.pixelsHigh {
            let background = try XCTUnwrap(image.colorAt(x: 1, y: y)?.usingColorSpace(.deviceRGB))
            for x in xRange {
                let color = try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                if max(abs(color.redComponent - background.redComponent),
                       abs(color.greenComponent - background.greenComponent),
                       abs(color.blueComponent - background.blueComponent)) > 0.15 {
                    rows.append(y)
                    break
                }
            }
        }
        return CGFloat(try XCTUnwrap(rows.first) + XCTUnwrap(rows.last)) / (2 * scale)
    }
}
