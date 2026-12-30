import AppKit
import EditorUI
import EditorCore
import XCTest
@testable import QuickLookController

final class QuickLookControllerTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    @MainActor
    private func load(_ url: URL, in controller: PreviewViewController) async -> Error? {
        await withCheckedContinuation { continuation in
            controller.preparePreviewOfFile(at: url) { error in continuation.resume(returning: error) }
        }
    }

    @MainActor
    private func content(_ controller: PreviewViewController) throws -> (NSTextView, NSTextField) {
        let views = controller.view.subviews
        let scroll = try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        let status = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.last)
        return (text, status)
    }

    @MainActor
    func testPreviewFoldsAreReadOnlyAndCannotLeakToTheNextRequest() async throws {
        _ = NSApplication.shared
        let controller = PreviewViewController()
        for (name, source) in [("test.json", "{\n  \"key\": 1\n}\n"), ("test.yml", "root:\n  value: 中文")] {
            let url = directory.appendingPathComponent(name)
            try Data(source.utf8).write(to: url)
            let error = await load(url, in: controller)
            XCTAssertNil(error)
            let (text, _) = try content(controller)
            let view = try XCTUnwrap(text as? FoldingTextView)
            for _ in 0..<100 {
                if view.canPerformFold(.fold) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(view.isEditable)
            XCTAssertFalse(view.canPerformFold(.unfoldAll))
            XCTAssertTrue(view.performFold(.fold))
            XCTAssertTrue(view.canPerformFold(.unfold))
            XCTAssertEqual(view.string, source)
            XCTAssertEqual(try Data(contentsOf: url), Data(source.utf8))
        }
        controller.viewDidDisappear()
    }

    @MainActor
    func testRealControllerKeepsAnImmutableColoredPrefixAndRestartsAfterDisappearance() async throws {
        _ = NSApplication.shared
        let url = directory.appendingPathComponent("example.py")
        let input = String(repeating: "def example():\r\n", count: 2_010)
        try Data(input.utf8).write(to: url)
        let controller = PreviewViewController()
        let error = await load(url, in: controller)
        XCTAssertNil(error)
        let (view, status) = try content(controller)
        XCTAssertFalse(view.isEditable)
        XCTAssertFalse(view.allowsUndo)
        XCTAssertTrue(view.isSelectable)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertTrue(status.stringValue.contains("200 KiB"))
        XCTAssertEqual(status.toolTip, status.stringValue)
        XCTAssertEqual(try Data(contentsOf: url), Data(input.utf8))
        let snapshot = view.string
        XCTAssertTrue(snapshot.hasPrefix("def example()"))
        XCTAssertLessThan(snapshot.utf8.count, input.utf8.count)
        controller.viewDidDisappear()
        try Data("another document".utf8).write(to: url)
        controller.viewDidAppear()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(view.string, snapshot)
        XCTAssertEqual(view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                       EditorTheme.keyword)
        controller.viewDidDisappear()
    }

    @MainActor
    func testPartialWarningClearsBeforeTheNextReadAndFollowsTheLastResult() async throws {
        _ = NSApplication.shared
        let controller = PreviewViewController()
        defer { controller.viewDidDisappear() }
        let large = directory.appendingPathComponent("large.py")
        let short = directory.appendingPathComponent("short.py")
        let missing = directory.appendingPathComponent("missing.py")
        try Data(String(repeating: "# 🌧️\n", count: 2_010).utf8).write(to: large)
        try Data("print(1)".utf8).write(to: short)
        let (view, status) = try content(controller)
        let notice = try XCTUnwrap(controller.view.subviews.first {
            $0.accessibilityIdentifier() == "preview-notice"
        } as? NSTextField)
        let bundle = PreviewViewController.resources
        let partial = bundle.localizedString(forKey: "preview.truncated", value: nil, table: nil)
        let limit = bundle.localizedString(forKey: "preview.limit", value: nil, table: nil)
        for next in [short, missing] {
            let error = await load(large, in: controller)
            XCTAssertNil(error)
            XCTAssertFalse(notice.isHidden)
            XCTAssertEqual(notice.stringValue, partial)
            XCTAssertEqual(status.stringValue, "UTF-8  ·  " + limit)
            XCTAssertEqual(status.toolTip, status.stringValue)
            let nextError: Error? = await withCheckedContinuation { completion in
                controller.preparePreviewOfFile(at: next) { completion.resume(returning: $0) }
                XCTAssertTrue(notice.isHidden)
                XCTAssertEqual(notice.stringValue, "")
                XCTAssertTrue(view.string.isEmpty)
                XCTAssertFalse(status.stringValue.contains(limit))
            }
            XCTAssertNil(nextError)
            XCTAssertTrue(notice.isHidden)
            XCTAssertFalse(status.stringValue.contains(limit))
            if next == short {
                XCTAssertEqual(view.string, "print(1)")
                XCTAssertEqual(status.stringValue, "UTF-8")
            } else {
                XCTAssertTrue(view.string.contains(next.lastPathComponent))
                XCTAssertEqual(status.stringValue,
                    bundle.localizedString(forKey: "preview.unavailable", value: nil, table: nil))
            }
        }
    }

    @MainActor
    func testEmptyInvalidAndMissingPreviewsReplacePreviousContentWithoutRepairs() async throws {
        _ = NSApplication.shared
        let url = directory.appendingPathComponent("example.json")
        let controller = PreviewViewController()
        defer { controller.viewDidDisappear() }
        let (view, status) = try content(controller)
        for bytes in [Data("[]".utf8), Data(), Data([0xFF]), Data([0x61, 0, 0x62])] {
            try bytes.write(to: url)
            let error = await load(url, in: controller)
            XCTAssertNil(error, "An in-view explanation completes the host request")
            if bytes.isEmpty {
                XCTAssertEqual(view.string, "")
                XCTAssertTrue(status.stringValue.contains("UTF-8"))
            } else if bytes == Data("[]".utf8) {
                XCTAssertEqual(view.string, "[]")
            } else {
                XCTAssertFalse(view.string.isEmpty)
                XCTAssertFalse(view.string.contains("[]"))
                XCTAssertFalse(view.string.contains("\u{FFFD}"))
                XCTAssertEqual(status.stringValue, PreviewViewController.resources.localizedString(
                    forKey: "preview.unavailable", value: nil, table: nil))
            }
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
        try FileManager.default.removeItem(at: url)
        let error = await load(url, in: controller)
        XCTAssertNil(error)
        XCTAssertTrue(view.string.contains(url.lastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testImmediateDismissalCancelsBeforeReturningToTheRunLoop() async throws {
        _ = NSApplication.shared
        let url = directory.appendingPathComponent("brief.py")
        try Data("print(1)".utf8).write(to: url)
        let controller = PreviewViewController()
        let (view, _) = try content(controller)
        let result: Error? = await withCheckedContinuation { completion in
            controller.preparePreviewOfFile(at: url) { error in completion.resume(returning: error) }
            controller.viewDidDisappear()
        }
        XCTAssertEqual((result as NSError?)?.code, NSUserCancelledError)
        XCTAssertTrue(view.string.isEmpty)
    }

    @MainActor
    func testCancelledNoncooperativeReadCompletesOnceWithoutReplacingANewerPreview() async throws {
        _ = NSApplication.shared
        let old = directory.appendingPathComponent("old.txt")
        let latest = directory.appendingPathComponent("latest.txt")
        try Data("stale".utf8).write(to: old)
        try Data("latest 中文 🦊".utf8).write(to: latest)
        for disappear in [false, true] {
            let controller = PreviewViewController()
            let started = expectation(description: "older read started")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal(); controller.viewDidDisappear() }
            controller.reader = { url in
                if url == old {
                    started.fulfill()
                    _ = release.wait(timeout: .now() + 5)
                }
                return try TextPreview.read(url, isCancelled: { false })
            }
            let pending = Task { await self.load(old, in: controller) }
            await fulfillment(of: [started], timeout: 2)
            if disappear { controller.viewDidDisappear() }
            let error = await load(latest, in: controller)
            XCTAssertNil(error)
            release.signal()
            let cancellation = await pending.value as NSError?
            XCTAssertEqual(cancellation?.code, NSUserCancelledError)
            let (view, status) = try content(controller)
            XCTAssertEqual(view.string, "latest 中文 🦊")
            XCTAssertEqual(status.stringValue, "UTF-8")
        }
    }

    @MainActor
    func testBothExtensionLocalizationsHavePreviewMessages() async throws {
        let resources = PreviewViewController.resources
        for (language, title) in [("en", "Folivyn · Read-only preview"), ("zh-Hans", "Folivyn · 只读预览")] {
            let url = try XCTUnwrap(resources.url(forResource: "Localizable", withExtension: "strings",
                                                   subdirectory: nil, localization: language))
            let strings = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: url),
                options: [], format: nil) as? [String: String])
            XCTAssertEqual(strings["preview.title"], title)
            for key in ["loading", "truncated", "limit", "empty", "unavailable"] {
                XCTAssertFalse(try XCTUnwrap(strings["preview." + key]).isEmpty)
            }
        }
    }
}
