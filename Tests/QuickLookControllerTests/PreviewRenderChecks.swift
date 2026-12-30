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
        let reader = controller.reader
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
            try render(root, to: output.appendingPathComponent("quick-look-" + mode + ".png"))
        }
        XCTAssertEqual(try Data(contentsOf: file), source)
        controller.reader = reader
        let config = file.deletingPathExtension().appendingPathExtension("yaml")
        let yaml = """
        network:
          region: atlantic
          notifications:
            enabled: true
            timezone: Europe/Lisbon
            threshold: 20
          stations:
            - name: Harbor Point
              sensors:
                humidity: 68
                temperature: 19.1
        archive:
          format: csv
        """
        let data = Data(yaml.utf8)
        try data.write(to: config, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: config) }
        let result: Error? = await withCheckedContinuation { reply in
            controller.preparePreviewOfFile(at: config) { reply.resume(returning: $0) }
        }
        XCTAssertNil(result)
        let view = try XCTUnwrap(text as? FoldingTextView)
        guard storage.length > 0 else { return XCTFail("Missing YAML preview") }
        let limit = ContinuousClock.now.advanced(by: .seconds(3))
        while !view.canPerformFold(.fold) ||
                storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != EditorTheme.key {
            guard ContinuousClock.now < limit else { return XCTFail("Missing YAML controls or colors") }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(notice.isHidden)
        XCTAssertFalse(view.canPerformFold(.unfoldAll))
        XCTAssertFalse(view.isEditable)
        let size = NSSize(width: 490, height: 320)
        controller.preferredContentSize = size
        window.setContentSize(size)
        window.layoutIfNeeded()
        root.layoutSubtreeIfNeeded()
        func button(_ id: String) throws -> NSButton {
            try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == id })
        }
        let arrow = try button("source-fold-3")
        XCTAssertEqual(arrow.accessibilityLabel(), english ? "Fold at line 3" : "折叠第 3 行")
        arrow.performClick(nil)
        root.layoutSubtreeIfNeeded()
        let count = try button("source-expand-3")
        XCTAssertEqual(count.accessibilityLabel(), english ? "Unfold at line 3" : "展开第 3 行")
        XCTAssertTrue(view.canPerformFold(.unfoldAll))
        XCTAssertTrue(view.visibleRect.contains(count.frame))
        try render(root, to: output.appendingPathComponent("quick-look-folded.png"))
        count.performClick(nil)
        XCTAssertFalse(view.canPerformFold(.unfoldAll))
        XCTAssertEqual(view.string, yaml)
        XCTAssertEqual(try Data(contentsOf: config), data)
    }

    @MainActor
    private func render(_ root: NSView, to url: URL) throws {
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .withoutOverwriting)
    }
}
#endif
