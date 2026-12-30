import AppKit
import EditorCore
@testable import EditorUI
@testable import EditorApp
import XCTest

final class FoldingTextViewTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let window: NSWindow
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session: EditorSession
        var view: FolivynTextView { session.textView }

        init(_ text: String, name: String = "example.yaml") throws {
            _ = NSApplication.shared
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            session = EditorSession(file: try DocumentFile.save(text, to: folder.appendingPathComponent(name), encoding: .utf8))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 440),
                              styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = session.presentation?.view
            window.makeFirstResponder(session.textView)
            layout()
        }

        func layout() {
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }

        var visible: [Int] {
            layout()
            return session.lineRuler.visibleLabels().map(\.line)
        }

        func waitUntilReady() async throws {
            for _ in 0..<200 {
                if view.foldMap != nil && session.lineRuler.displayedRevision == session.revision { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTFail("Timed out waiting for source folds and line numbers")
        }

        func close() {
            session.detach()
            window.close()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @MainActor
    func testNestedFoldsKeepRealLineNumbersSelectionAndHistory() async throws {
        let text = "{\r\n  \"items\": [\r\n    {\r\n      \"文\": 3\r\n    }\r\n  ]\r\n}\r\n"
        let fixture = try Fixture(text, name: "example.json")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        let session = fixture.session
        XCTAssertEqual(fixture.visible, Array(1...8))
        XCTAssertTrue(session.goToLine(4))
        XCTAssertTrue(view.performFold(.fold))
        XCTAssertEqual(fixture.visible, [1, 2, 3, 5, 6, 7, 8])
        XCTAssertTrue(view.performFold(.fold))
        XCTAssertEqual(fixture.visible, [1, 2, 6, 7, 8])
        XCTAssertTrue(view.performFold(.unfold))
        XCTAssertEqual(fixture.visible, [1, 2, 3, 5, 6, 7, 8])
        XCTAssertTrue(view.performFold(.levelOne))
        XCTAssertEqual(fixture.visible, [1, 2, 6, 7, 8])
        XCTAssertTrue(view.performFold(.levelTwo))
        XCTAssertEqual(fixture.visible, [1, 2, 3, 5, 6, 7, 8])
        XCTAssertTrue(view.performFold(.foldAll))
        XCTAssertEqual(fixture.visible, [1, 7, 8])
        XCTAssertTrue(session.goToLine(4))
        XCTAssertEqual(fixture.visible, Array(1...8))
        XCTAssertEqual(view.selectedRange().location, (text as NSString).range(of: "      \"文\"").location)
        XCTAssertEqual(Array(view.string.utf8), Array(text.utf8))
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(session.revision, 0)
        XCTAssertFalse(session.undoStack.canUndo)
    }

    @MainActor
    func testFinalYAMLBlockWithAndWithoutTrailingNewline() async throws {
        for ending in ["", "\n"] {
            let fixture = try Fixture("app:\n  name: Folivyn\n  locale:\n    - 中文\n    - English" + ending)
            defer { fixture.close() }
            try await fixture.waitUntilReady()
            let view = fixture.view
            XCTAssertTrue(view.toggleFold(at: 2))
            XCTAssertEqual(fixture.visible, [1, 2, 3])
            XCTAssertTrue(view.toggleFold(at: 0))
            XCTAssertEqual(fixture.visible, [1])
            view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            XCTAssertFalse(view.canPerformFold(.unfoldAll))
            XCTAssertEqual(fixture.visible.count, ending.isEmpty ? 5 : 6)
            XCTAssertTrue(view.performFold(.foldAll))
            view.selectAll(nil)
            XCTAssertFalse(view.canPerformFold(.unfoldAll))
            XCTAssertEqual(fixture.visible.count, ending.isEmpty ? 5 : 6)
            XCTAssertEqual(view.selectedRange().length, view.string.utf16.count)
        }
    }

    @MainActor
    func testUnrelatedEditTracksHiddenBlockAcrossUndoAndRedo() async throws {
        let fixture = try Fixture("x: 1\nitem:\n  key: old\ny: 3")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        XCTAssertTrue(view.toggleFold(at: 1))
        let before = view.string
        view.insertText("100", replacementRange: NSRange(location: 3, length: 1))
        view.breakUndoCoalescing()
        try await fixture.waitUntilReady()
        XCTAssertEqual(fixture.visible, [1, 2, 4])
        XCTAssertEqual(view.string, "x: 100\nitem:\n  key: old\ny: 3")
        fixture.session.undoStack.undo()
        try await fixture.waitUntilReady()
        XCTAssertEqual(fixture.visible, [1, 2, 4])
        XCTAssertEqual(view.string, before)
        XCTAssertFalse(fixture.session.dirty)
        fixture.session.undoStack.redo()
        try await fixture.waitUntilReady()
        XCTAssertEqual(fixture.visible, [1, 2, 4])
        XCTAssertTrue(fixture.session.dirty)
        view.setSelectedRange((view.string as NSString).range(of: "old"))
        XCTAssertEqual(fixture.visible, [1, 2, 3, 4])
        XCTAssertFalse(view.canPerformFold(.unfoldAll))
    }

    @MainActor
    func testBoundaryDeletionAndLanguageChangeFailOpen() async throws {
        let fixture = try Fixture("name:\n  - value\nmore: true")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        let before = view.string
        XCTAssertTrue(view.toggleFold(at: 0))
        view.setSelectedRange(NSRange(location: (before as NSString).range(of: "more").location, length: 0))
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, before)
        XCTAssertFalse(view.canPerformFold(.unfoldAll))
        XCTAssertTrue(view.toggleFold(at: 0))
        view.setSelectedRange(NSRange(location: 5, length: 0))
        view.deleteForward(nil)
        XCTAssertEqual(view.string, before)
        XCTAssertFalse(view.canPerformFold(.unfoldAll))
        XCTAssertTrue(view.toggleFold(at: 0))
        fixture.session.languageOverride = .plainText
        XCTAssertEqual(fixture.visible, [1, 2, 3])
        XCTAssertNil(view.foldMap)
        XCTAssertNil(view.textLayoutManager?.textContentManager?.delegate)
        XCTAssertFalse(fixture.session.dirty)
    }
}
