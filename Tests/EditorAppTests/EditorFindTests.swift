import AppKit
import XCTest
@testable import EditorApp

/// Uses AppKit's native finder actions against real text views. Visible find-bar
/// interaction and system-localized controls still require native acceptance.
final class EditorFindTests: XCTestCase {
    @MainActor
    func testReadOnlyFindNeverSearchesTheHiddenSourceOrEnablesReplace() async throws {
        _ = NSApplication.shared
        let restorePasteboard = preserveFindPasteboard()
        defer { restorePasteboard() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".log")
        defer { try? FileManager.default.removeItem(at: url) }
        let needle = "start 预览 🦊"
        let prefix = needle + "\n" + needle + "\n" + String(repeating: "line\n", count: 1_998)
        let contents = prefix + "outside " + needle + "\n"
        try Data(contents.utf8).write(to: url)
        let session = EditorSession(readOnlyURL: url)
        defer { session.detach() }
        let presentation = try XCTUnwrap(session.presentation)
        let preview = try XCTUnwrap(presentation.preview)
        let toolbar = EditorToolbar(target: EditorApplication())
        session.changed = { [weak session] _ in
            if let session { toolbar.update(for: session) }
        }
        toolbar.update(for: session)
        XCTAssertFalse(toolbar.find.isEnabled)
        XCTAssertNil(presentation.findTarget(for: .showFindInterface))
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while preview.state != .ready, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(preview.state, .ready)
        XCTAssertTrue(toolbar.find.isEnabled)
        XCTAssertFalse(toolbar.save.isEnabled)
        let text = try XCTUnwrap(presentation.findTarget(for: .showFindInterface))
        XCTAssertTrue(text === preview.textView)
        XCTAssertTrue(text.usesFindBar)
        XCTAssertEqual(text.string, prefix)
        XCTAssertFalse(text.isEditable)
        func perform(_ action: NSTextFinder.Action) {
            let item = NSMenuItem(title: "", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "")
            item.tag = action.rawValue
            presentation.performFind(item)
        }
        let first = (prefix as NSString).range(of: needle)
        let second = (prefix as NSString).range(of: needle, options: .backwards)
        text.setSelectedRange(first)
        perform(.setSearchString)
        perform(.nextMatch)
        XCTAssertEqual(text.selectedRange(), second)
        perform(.nextMatch)
        XCTAssertEqual(text.selectedRange(), first, "Search wraps before the unobserved tail")
        perform(.previousMatch)
        XCTAssertEqual(text.selectedRange(), second)
        for action in [NSTextFinder.Action.showReplaceInterface, .replace, .replaceAndFind, .replaceAll, .replaceAllInSelection] {
            XCTAssertNil(presentation.findTarget(for: action))
            perform(action)
        }
        XCTAssertEqual(text.string, prefix)
        XCTAssertTrue(session.textView.string.isEmpty)
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(try Data(contentsOf: url), Data(contents.utf8))
        try Data([0, 0, 0]).write(to: url)
        await preview.load(url: url)
        XCTAssertEqual(preview.state, .unavailable)
        XCTAssertFalse(toolbar.find.isEnabled)
        XCTAssertNil(presentation.findTarget(for: .nextMatch))
        XCTAssertTrue(text.string.isEmpty)
    }

    @MainActor
    func testNativeFindUsesDocumentUnicodeRangesAndPreservesIndependentUndo() async throws {
        _ = NSApplication.shared
        let first = EditorSession()
        let second = EditorSession()
        defer {
            first.syntax.cancel()
            second.syntax.cancel()
        }
        let needle = "a.b 中文 👩🏽‍💻 e\u{301}"
        let original = "前 🦊 \(needle)\naxb 中文 👩🏽‍💻 e\u{301}\n\(needle)\n"
        first.textView.string = original
        first.baseline = original
        second.textView.string = "Second document: \(needle)"
        second.baseline = second.textView.string

        append("first edit", to: first)
        append("second edit", to: second)
        let firstEdited = first.textView.string
        let secondEdited = second.textView.string
        let otherSelection = second.textView.selectedRange()
        let initial = (original as NSString).range(of: needle)
        let last = (original as NSString).range(of: needle, options: .backwards)

        // AppKit intentionally shares find text through the standard find
        // pasteboard. Keep this test from replacing the user's previous query.
        let restorePasteboard = preserveFindPasteboard()
        defer { restorePasteboard() }
        first.textView.setSelectedRange(initial)
        perform(.setSearchString, on: first)
        perform(.nextMatch, on: first)
        XCTAssertEqual(first.textView.selectedRange(), last)
        perform(.nextMatch, on: first)
        XCTAssertEqual(first.textView.selectedRange(), initial, "Find next wraps within this document")
        perform(.previousMatch, on: first)
        XCTAssertEqual(first.textView.selectedRange(), last)

        XCTAssertEqual(Array(first.textView.string.utf8), Array(firstEdited.utf8))
        XCTAssertEqual(Array(second.textView.string.utf8), Array(secondEdited.utf8))
        XCTAssertEqual(second.textView.selectedRange(), otherSelection)
        first.undoStack.undo()
        XCTAssertEqual(Array(first.textView.string.utf8), Array(original.utf8))
        XCTAssertFalse(first.dirty)
        XCTAssertFalse(first.undoStack.canUndo, "Finding must not add an undo operation")
        XCTAssertTrue(second.dirty)
        XCTAssertTrue(second.undoStack.canUndo)
        first.undoStack.redo()
        XCTAssertEqual(Array(first.textView.string.utf8), Array(firstEdited.utf8))
        XCTAssertEqual(Array(second.textView.string.utf8), Array(secondEdited.utf8))
    }

    @MainActor
    private func perform(_ action: NSTextFinder.Action, on session: EditorSession) {
        let sender = NSMenuItem(title: "", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "")
        sender.tag = action.rawValue
        session.textView.performTextFinderAction(sender)
    }

    @MainActor
    private func append(_ text: String, to session: EditorSession) {
        session.textView.breakUndoCoalescing()
        session.undoStack.beginUndoGrouping()
        session.textView.insertText(text,
            replacementRange: NSRange(location: session.textView.string.utf16.count, length: 0))
        session.undoStack.endUndoGrouping()
        session.textView.breakUndoCoalescing()
    }

    @MainActor
    private func preserveFindPasteboard() -> () -> Void {
        let pasteboard = NSPasteboard(name: .find)
        let contents = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        return {
            pasteboard.clearContents()
            let restored = contents.map { entries in
                let item = NSPasteboardItem()
                for (type, data) in entries { item.setData(data, forType: type) }
                return item
            }
            if !restored.isEmpty { pasteboard.writeObjects(restored) }
        }
    }
}
