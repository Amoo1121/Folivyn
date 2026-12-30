#if FOLIVYN_RENDER_CHECKS
import AppKit
import EditorUI
import XCTest
@testable import QuickLookController

/// Exercise the extension view directly, independently of Finder's choice
/// of provider, preferred system language and appearance.
final class PreviewRenderChecks: XCTestCase {
    @MainActor
    func testPreviewWindow() async throws {
        _ = NSApplication.shared
        let options = ProcessInfo.processInfo.environment
        let output = URL(fileURLWithPath: try XCTUnwrap(options["FOLIVYN_SHOT_DIR"]), isDirectory: true)
        let language = try XCTUnwrap(options["FOLIVYN_TEST_LANGUAGE"])
        XCTAssertTrue(["en", "zh-Hans"].contains(language))
        let english = language == "en"
        let controller = PreviewViewController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 264),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".py")
        defer {
            controller.viewDidDisappear()
            window.close()
            try? FileManager.default.removeItem(at: file)
        }
        let sample = "def display(city):\n    return f\"{city} · ☀️\"\n\nprint(display(\"北京\"))\n"
        let source = Data((sample + String(repeating: "\n", count: 2_000)).utf8)
        try source.write(to: file, options: .withoutOverwriting)
        let error: Error? = await withCheckedContinuation { reply in
            controller.preparePreviewOfFile(at: file) { reply.resume(returning: $0) }
        }
        XCTAssertNil(error)
        let root = controller.view
        let labels = root.subviews.compactMap { $0 as? NSTextField }
        let title = try XCTUnwrap(labels.first)
        let notice = try XCTUnwrap(labels.first { $0.accessibilityIdentifier() == "preview-notice" })
        let status = try XCTUnwrap(labels.last)
        XCTAssertEqual(title.stringValue, english ? "Folivyn · Read-only preview" : "Folivyn · 只读预览")
        XCTAssertFalse(notice.isHidden)
        XCTAssertEqual(notice.stringValue, english ? "Partial preview" : "部分预览")
        XCTAssertTrue(status.stringValue.contains(english ? "Limited to 200 KiB" : "最多显示 200 KiB"))
        let scroll = try XCTUnwrap(root.subviews.compactMap { $0 as? NSScrollView }.first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        XCTAssertFalse(text.isEditable)
        let storage = try XCTUnwrap(text.textStorage)
        XCTAssertTrue(text.string.hasPrefix(sample))
        guard storage.length > 0 else { return XCTFail("Missing preview") }
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != EditorTheme.keyword {
            guard ContinuousClock.now < end else { return XCTFail("No Python colors") }
            try await Task.sleep(for: .milliseconds(20))
        }
        // Change the same view in place. Any new file read would be a regression.
        controller.reader = { _ in throw CocoaError(.fileReadNoPermission) }
        for (name, mode) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            window.appearance = try XCTUnwrap(NSAppearance(named: name))
            let size = NSSize(width: name == .aqua ? 320 : 560, height: 264)
            controller.preferredContentSize = size
            window.setContentSize(size)
            window.layoutIfNeeded()
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(root.bounds.size, size)
            XCTAssertEqual(text.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), name)
            XCTAssertFalse(notice.frame.intersects(title.frame))
            for label in labels {
                XCTAssertTrue(root.bounds.contains(label.frame))
                XCTAssertLessThanOrEqual(label.intrinsicContentSize.width, label.frame.width + 1)
                XCTAssertFalse(label.frame.intersects(scroll.frame))
            }
            XCTAssertGreaterThan(scroll.bounds.height, 150)
            XCTAssertTrue(text.string.hasPrefix(sample))
            let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent("quick-look-" + mode + ".png"),
                          options: .withoutOverwriting)
        }
        XCTAssertEqual(try Data(contentsOf: file), source)
    }
}
#endif
