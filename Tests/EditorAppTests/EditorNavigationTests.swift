import AppKit
import EditorCore
import EditorUI
import XCTest
@testable import EditorApp

final class EditorNavigationTests: XCTestCase {
    @MainActor
    func testCurrentGutterSurvivesTypingAndReindexesChangedLineEndingsImmediately() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.detach() }
        let view = session.textView
        view.insertText("a\rb\nc", replacementRange: NSRange(location: 0, length: 0))
        try await waitUntil { session.lineRuler.displayedRevision == session.revision }
        view.insertText("🦊", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(session.lineRuler.displayedRevision, session.revision)
        XCTAssertTrue(session.goToLine(3))
        XCTAssertEqual(view.selectedRange().location, 6)
        view.insertText("", replacementRange: NSRange(location: 4, length: 1))
        XCTAssertEqual(view.string, "🦊a\r\nc")
        XCTAssertEqual(session.lineRuler.currentIndex?.newlineStyle, .crlf)
        XCTAssertEqual(session.lineRuler.currentIndex?.lineCount, 2)
        XCTAssertTrue(session.goToLine(2))
        XCTAssertEqual(view.selectedRange().location, 5)
        view.insertText("\u{2029}", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(session.lineRuler.currentIndex?.newlineStyle, .mixed)
        XCTAssertTrue(session.goToLine(3))
        XCTAssertEqual(view.selectedRange().location, 6)
    }

    @MainActor
    func testNavigationRetainsHeadroomWhenGrowingAFileAtTheReadLimit() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = String(repeating: String(repeating: "a", count: 127) + "\n", count: 81_920)
        let file = try DocumentFile.save(source, to: root.appendingPathComponent("limit.txt"), encoding: .utf8)
        XCTAssertEqual(file.diskSnapshot.byteCount, DocumentFile.maximumReadBytes)
        let session = EditorSession(file: file)
        defer { session.detach() }
        try await waitUntil { session.lineRuler.displayedRevision == session.revision }
        session.textView.insertText("a", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(session.lineRuler.displayedRevision, session.revision)
        XCTAssertEqual(session.lineRuler.currentIndex?.insertionRange(forLine: 81_921)?.location,
                       DocumentFile.maximumReadBytes + 1)
        session.textView.insertText("\n", replacementRange: NSRange(location: 1, length: 0))
        XCTAssertEqual(session.lineRuler.displayedRevision, session.revision)
        XCTAssertEqual(session.lineRuler.currentIndex?.lineCount, 81_922)
        XCTAssertTrue(session.goToLine(2))
        XCTAssertEqual(session.textView.selectedRange().location, 2)
        session.textView.insertText("", replacementRange: NSRange(location: 1, length: 1))
        XCTAssertEqual(session.lineRuler.displayedRevision, session.revision)
        XCTAssertEqual(session.lineRuler.currentIndex?.lineCount, 81_921)
        XCTAssertTrue(session.goToLine(2))
        XCTAssertEqual(session.textView.selectedRange().location, 129)
        XCTAssertThrowsError(try DocumentFile.save(session.textView.string, to: file.url, encoding: file.encoding,
                                                   expectedSnapshot: file.diskSnapshot)) {
            guard case DocumentFileError.tooLarge = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try DocumentFile.snapshotIfPresent(file.url), file.diskSnapshot)
    }

    @MainActor
    func testFirstKeystrokeAfterOpeningEditsTheVisibleStartAndReloadKeepsSelection() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = String(repeating: "look here 🦊\r\n", count: 500)
        let file = try DocumentFile.save(text, to: directory.appendingPathComponent("open.txt"), encoding: .utf8)
        let session = EditorSession(file: file)
        defer { session.lineRuler.invalidate(); session.syntax.cancel(); session.decorations?.invalidate() }
        session.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(session.textView.string.hasPrefix("!look here 🦊\r\n"))
        XCTAssertEqual(session.textView.string.utf16.count, text.utf16.count + 1)
        let selection = NSRange(location: 5, length: 4)
        session.textView.setSelectedRange(selection)
        session.reload(file)
        XCTAssertEqual(session.textView.selectedRange(), selection)
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testLineJumpUsesCurrentRevisionAndNeverChangesSourceOrUndo() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.lineRuler.invalidate(); session.syntax.cancel(); session.presentation?.cancel() }
        let source = "中文 🦊\r\nsecond\rthird\n"
        session.textView.insertText(source, replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(session.goToLine(2), "A pending index must not navigate using old offsets")
        try await waitUntil { session.lineRuler.displayedRevision == session.revision }
        let index = try XCTUnwrap(session.lineRuler.currentIndex)
        XCTAssertEqual(index.newlineStyle, .mixed)
        XCTAssertEqual(index.lineCount, 4)
        XCTAssertTrue(session.goToLine(2))
        XCTAssertEqual(session.textView.selectedRange(), NSRange(location: 7, length: 0))
        XCTAssertFalse(session.goToLine(0))
        XCTAssertFalse(session.goToLine(5))
        XCTAssertTrue(session.goToLine(4))
        XCTAssertEqual(session.textView.selectedRange().location, source.utf16.count)
        XCTAssertEqual(Array(session.textView.string.utf16), Array(source.utf16))
        session.undoStack.undo()
        try await waitUntil { session.lineRuler.displayedRevision == session.revision }
        XCTAssertEqual(session.textView.string, "")
        XCTAssertEqual(session.lineRuler.currentIndex?.lineCount, 1)
        XCTAssertFalse(session.goToLine(2))
    }

    @MainActor
    func testLanguageChoiceIsPerTabAndMarkedTextPreventsLineJump() async throws {
        _ = NSApplication.shared
        let first = EditorSession(), second = EditorSession()
        defer {
            for session in [first, second] { session.lineRuler.invalidate(); session.syntax.cancel() }
        }
        first.languageOverride = .python
        second.languageOverride = .plainText
        XCTAssertEqual(first.languageOverride, .python)
        XCTAssertEqual(second.languageOverride, .plainText)
        XCTAssertFalse(first.dirty)
        XCTAssertFalse(first.undoStack.canUndo)
        try await waitUntil { first.lineRuler.currentIndex != nil }
        first.textView.setMarkedText("中", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(first.goToLine(1))
        XCTAssertTrue(first.textView.hasMarkedText())
        first.textView.unmarkText()
        first.languageOverride = nil
        XCTAssertNil(first.languageOverride)
        XCTAssertEqual(second.languageOverride, .plainText)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            guard ContinuousClock.now < deadline else { XCTFail("Line index did not update"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
