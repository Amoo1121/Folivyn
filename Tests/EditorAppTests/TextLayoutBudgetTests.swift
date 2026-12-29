import AppKit
import EditorCore
import XCTest
@testable import EditorApp

final class TextLayoutBudgetTests: XCTestCase {
    func testBudgetIsPerParagraphAndCountsCodeUnits() {
        let edge = String(repeating: "🦊", count: TextLayoutBudget.wrapLimit / 2)
        XCTAssertEqual(TextLayoutBudget.layout(for: edge), .wrapped)
        XCTAssertEqual(TextLayoutBudget.layout(for: edge + "文"), .horizontal)
        XCTAssertEqual(TextLayoutBudget.layout(for: edge + "\n" + edge), .wrapped)
        XCTAssertEqual(TextLayoutBudget.layout(for: edge + "\r\n" + edge), .wrapped)
        XCTAssertEqual(TextLayoutBudget.layout(for: edge + "\u{2029}" + edge), .wrapped)
        let longest = String(repeating: "x", count: TextLayoutBudget.editLimit)
        XCTAssertEqual(TextLayoutBudget.layout(for: longest), .horizontal)
        XCTAssertEqual(TextLayoutBudget.layout(for: longest + "x"), .preview)
        XCTAssertEqual(TextLayoutBudget.layout(for: longest + "\n" + longest), .horizontal)
    }

    func testEditingAtLineBoundariesIncludesBothNeighborsAndRespectsNewBreaks() {
        let edge = String(repeating: "x", count: TextLayoutBudget.wrapLimit)
        let text = (edge + "\r\n" + edge) as NSString
        let range = NSRange(location: TextLayoutBudget.wrapLimit, length: 2)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: range, replacement: ""), .horizontal)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: range, replacement: "\n"), .wrapped)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: range, replacement: "\r\n"), .wrapped)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: range, replacement: "x\n"), .horizontal)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: range, replacement: "\nx"), .horizontal)
        let insideCRLF = NSRange(location: range.location + 1, length: 0)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: insideCRLF, replacement: "x"), .wrapped)
        let paste = String(repeating: "row\n", count: 100_000)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: range, replacement: "\n" + paste), .wrapped)
        let start = NSRange(location: 0, length: 0)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: start, replacement: "x"), .horizontal)
        let end = NSRange(location: text.length, length: 0)
        XCTAssertEqual(TextLayoutBudget.change(in: text, range: end, replacement: "x"), .horizontal)
        let veryLong = String(repeating: "x", count: TextLayoutBudget.editLimit / 2 + 1)
        XCTAssertEqual(TextLayoutBudget.change(in: (veryLong + "\n" + veryLong) as NSString,
            range: NSRange(location: veryLong.utf16.count, length: 1), replacement: ""), .preview)
    }

    @MainActor
    func testSingleLineJSONRemainsFullyEditableAndUndoableWithTreeAndHorizontalScrolling() async throws {
        _ = NSApplication.shared
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("long.json")
        let source = "[\"" + String(repeating: "a", count: 1_048_572) + "\"]"
        try Data(source.utf8).write(to: url)
        let decision = try FileOpeningDecision.open(url)
        guard case .editable(_, horizontal: true) = decision else {
            return XCTFail("1 MiB JSON should remain editable")
        }
        let session = decision.makeSession()
        defer { session.detach() }
        let view = session.textView
        XCTAssertTrue(session.usesLongLineLayout)
        XCTAssertNil(view.textLayoutManager)
        XCTAssertTrue(session.scrollView.hasHorizontalScroller)
        XCTAssertTrue(view.isHorizontallyResizable)
        XCTAssertFalse(try XCTUnwrap(view.textContainer).widthTracksTextView)
        XCTAssertFalse(session.dirty)
        let tree = try XCTUnwrap(session.presentation?.json)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while tree.displayedRevision == nil {
            guard ContinuousClock.now < deadline else { return XCTFail("Missing JSON tree") }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(tree.structure?.nodeCount, 2)
        session.undoStack.beginUndoGrouping()
        view.insertText("x", replacementRange: NSRange(location: 1_048_573, length: 1))
        session.undoStack.endUndoGrouping()
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(view.string.hasSuffix("x\"]"))
        session.undoStack.undo()
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(view.string, source)
        XCTAssertEqual(try Data(contentsOf: url), Data(source.utf8))
    }

    @MainActor
    func testWideLineGutterAndScrollAtBothEndsAndAfterNewline() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 360),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { session.detach(); window.close() }
        let tabs = NSTabView()
        window.contentView = tabs
        tabs.addTabViewItem(session.item)
        let view = session.textView
        window.makeFirstResponder(view)
        let wide = String(repeating: "a", count: TextLayoutBudget.wrapLimit + 1)
        let text = "title\n" + wide + "\r\nthird\n"
        view.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.lineRuler.displayedRevision != session.revision {
            guard ContinuousClock.now < deadline else { return XCTFail("Gutter did not update") }
            try await Task.sleep(for: .milliseconds(10))
        }
        tabs.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(tabs.bitmapImageRepForCachingDisplay(in: tabs.bounds))
        tabs.cacheDisplay(in: tabs.bounds, to: bitmap)
        XCTAssertTrue(session.goToLine(1))
        XCTAssertEqual(session.lineRuler.visibleLabels().map(\.line), [1, 2, 3, 4])
        let end = NSRange(location: 6 + wide.utf16.count, length: 0)
        view.setSelectedRange(end)
        view.scrollRangeToVisible(end)
        tabs.cacheDisplay(in: tabs.bounds, to: bitmap)
        XCTAssertGreaterThan(session.scrollView.contentView.bounds.minX, 1_000_000)
        XCTAssertTrue(session.lineRuler.visibleLabels().contains(where: { $0.line == 2 }))
        XCTAssertTrue(session.goToLine(4))
        XCTAssertEqual(view.selectedRange().location, text.utf16.count)
        XCTAssertLessThan(session.scrollView.contentView.bounds.minX, 18)
    }

    @MainActor
    func testLongPasteChangesLayoutAndExcessivePasteIsRejectedWithUndoIntact() async throws {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.detach() }
        let view = session.textView
        XCTAssertNotNil(view.textLayoutManager)
        let text = String(repeating: "p", count: TextLayoutBudget.wrapLimit + 1)
        var rejections = 0
        session.rejectedLongLine = { rejections += 1 }
        session.undoStack.beginUndoGrouping()
        view.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        XCTAssertTrue(session.usesLongLineLayout)
        XCTAssertNil(view.textLayoutManager)
        XCTAssertEqual(view.string, text)
        let revision = session.revision
        let selection = view.selectedRange()
        let excessive = String(repeating: "x", count: TextLayoutBudget.editLimit)
        view.insertText(excessive, replacementRange: selection)
        XCTAssertEqual(rejections, 1)
        XCTAssertEqual(view.string, text)
        XCTAssertEqual(session.revision, revision)
        XCTAssertEqual(view.selectedRange(), selection)
        session.undoStack.undo()
        XCTAssertEqual(view.string, "")
        XCTAssertFalse(session.dirty)
        session.undoStack.redo()
        XCTAssertEqual(view.string, text)
    }

    @MainActor
    func testReplacingMultipleRangesCannotJoinAnUneditableParagraph() async {
        _ = NSApplication.shared
        let session = EditorSession()
        defer { session.detach() }
        let view = session.textView
        let range = NSRange(location: 0, length: 0)
        let replacements = Array(repeating: String(repeating: "x", count: TextLayoutBudget.editLimit / 2), count: 2)
        view.string = "X Y"
        let edits = [NSValue(range: NSRange(location: 0, length: 1)), NSValue(range: NSRange(location: 2, length: 1))]
        var rejections = 0
        session.rejectedLongLine = { rejections += 1 }
        XCTAssertFalse(view.shouldChangeText(inRanges: edits, replacementStrings: replacements))
        XCTAssertEqual(rejections, 1)
        XCTAssertFalse(session.usesLongLineLayout)
        XCTAssertEqual(view.string, "X Y")
        XCTAssertTrue(view.shouldChangeText(inRanges: edits, replacementStrings: ["x", "y"]))
        XCTAssertTrue(view.shouldChangeText(in: range, replacementString: nil))
    }

    @MainActor
    func testReloadChangesLayoutAndPreservesUndoIfAnEvenLongerFileRequiresPreview() async throws {
        _ = NSApplication.shared
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.txt")
        let original = try DocumentFile.save("small", to: url, encoding: .utf8)
        let session = EditorSession(file: original)
        defer { session.detach() }
        let replacement = String(repeating: "x", count: TextLayoutBudget.wrapLimit + 10)
        try Data(replacement.utf8).write(to: url)
        guard case .editable(let updated, _) = try FileOpeningDecision.reload(original) else {
            return XCTFail("Expected horizontal layout")
        }
        session.reload(updated)
        XCTAssertTrue(session.usesLongLineLayout)
        XCTAssertEqual(session.textView.string, replacement)
        XCTAssertFalse(session.dirty)
        session.undoStack.beginUndoGrouping()
        session.textView.insertText("a", replacementRange: NSRange(location: 0, length: 0))
        session.undoStack.endUndoGrouping()
        try Data(repeating: 0x78, count: 10 * 1_024 * 1_024).write(to: url)
        let decision = try FileOpeningDecision.reload(updated)
        guard case .preview(_, reason: .longLine) = decision else {
            return XCTFail("Pathological input must be classified before it reaches the editable view")
        }
        let preview = decision.makeSession()
        defer { preview.detach() }
        XCTAssertTrue(preview.isReadOnly)
        XCTAssertEqual(preview.previewReason, .longLine)
        XCTAssertEqual(preview.textView.string, "")
        XCTAssertNil(preview.file)
        XCTAssertTrue(session.dirty)
        XCTAssertTrue(session.undoStack.canUndo)
        session.undoStack.undo()
        XCTAssertEqual(session.textView.string, replacement)
    }

    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
