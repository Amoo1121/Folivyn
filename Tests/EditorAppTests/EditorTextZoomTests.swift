import AppKit
import EditorCore
import EditorUI
import XCTest
@testable import EditorApp

final class EditorTextZoomTests: XCTestCase {
    @MainActor
    func testZoomOnlyReflowsTheActiveTabAndPreservesSyntaxSelectionAndUndo() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let session = try fixture.add("notes.py", text: "def hello():\n    return 1\n")
        let source = session.textView
        let zoom = fixture.zoom
        let range = NSRange(location: 4, length: 5)
        source.insertText("world", replacementRange: range)
        source.setSelectedRange(range)
        source.breakUndoCoalescing()
        let revision = session.revision
        let storage = try XCTUnwrap(source.textStorage)
        let baseFont = source.font
        let original = source.string
        let undoName = session.undoStack.undoActionName
        for _ in 0..<200 {
            if storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == EditorTheme.keyword { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let before = storage.copy() as? NSAttributedString
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, EditorTheme.keyword)
        let normalWidth = try XCTUnwrap(source.textContainer?.size.width)
        XCTAssertTrue(zoom.apply(.larger))
        XCTAssertTrue(zoom.apply(.larger))
        fixture.layout()
        XCTAssertEqual(session.scrollView.magnification, 1.25, accuracy: 0.001)
        XCTAssertLessThan(try XCTUnwrap(source.textContainer?.size.width), normalWidth)
        fixture.assertFitted(source)
        XCTAssertNotNil(source.textLayoutManager)
        XCTAssertEqual(source.font, baseFont)
        XCTAssertEqual(storage, before)
        XCTAssertEqual(source.selectedRange(), range)
        XCTAssertEqual(session.revision, revision)
        XCTAssertEqual(session.undoStack.undoActionName, undoName)
        XCTAssertTrue(fixture.window.firstResponder === source)
        let other = try fixture.add("data.json", text: #"{"field":4}"#)
        XCTAssertEqual(other.scrollView.magnification, 1)
        XCTAssertFalse(zoom.apply(.reset))
        XCTAssertTrue(zoom.apply(.smaller))
        XCTAssertFalse(other.dirty)
        fixture.tabs.focus(session.id)
        XCTAssertEqual(session.scrollView.magnification, 1.25, accuracy: 0.001)
        XCTAssertTrue(zoom.apply(.reset))
        XCTAssertEqual(session.scrollView.magnification, 1)
        session.undoStack.undo()
        XCTAssertFalse(session.dirty)
        XCTAssertEqual(source.string, session.baseline)
        session.undoStack.redo()
        XCTAssertEqual(source.string, original)
        XCTAssertEqual(other.scrollView.magnification, 0.9, accuracy: 0.001)
    }

    @MainActor
    func testScaleLimitsTableViewCompositionAndPreviewRouting() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let zoom = fixture.zoom
        let file = try fixture.add("samples.csv", text: "name,count\ncafé,32\n")
        let larger = try XCTUnwrap(zoom.menu.item(withTitle: L10n.text(.zoomIn)))
        XCTAssertFalse(zoom.validateMenuItem(larger))
        XCTAssertFalse(zoom.apply(.larger))
        XCTAssertTrue(file.presentation?.setShowsStructure(false) == true)
        fixture.layout()
        fixture.tabs.canNavigate = { false }
        XCTAssertFalse(zoom.apply(.larger))
        fixture.tabs.canNavigate = { true }
        let view = file.textView
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                           replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(zoom.apply(.larger))
        XCTAssertTrue(view.hasMarkedText())
        view.unmarkText()
        XCTAssertTrue(zoom.validateMenuItem(larger))
        for _ in 0..<10 { _ = zoom.apply(.larger) }
        XCTAssertEqual(file.scrollView.magnification, 2)
        XCTAssertFalse(zoom.validateMenuItem(larger))
        for _ in 0..<10 { _ = zoom.apply(.smaller) }
        XCTAssertEqual(file.scrollView.magnification, 0.8, accuracy: 0.001)
        XCTAssertFalse(zoom.apply(.smaller))
        let preview = EditorSession(readOnlyURL: try XCTUnwrap(file.documentURL))
        fixture.tabs.add(preview)
        let controller = try XCTUnwrap(preview.presentation?.preview)
        for _ in 0..<200 where controller.state != .ready { try await Task.sleep(for: .milliseconds(10)) }
        fixture.layout()
        XCTAssertTrue(zoom.apply(.larger))
        fixture.layout()
        fixture.assertFitted(controller.textView)
        for width in [850, 602, 650] {
            fixture.window.setContentSize(NSSize(width: width, height: 420))
            fixture.layout()
            fixture.assertFitted(controller.textView)
        }
        XCTAssertEqual(try XCTUnwrap(controller.textView.enclosingScrollView?.magnification), 1.1, accuracy: 0.001)
        XCTAssertEqual(preview.scrollView.magnification, 1)
        XCTAssertFalse(controller.textView.isEditable)
        XCTAssertFalse(preview.dirty)
    }

    @MainActor
    func testReadingScrolledSourceDoesNotJumpToTheOffscreenCaretWhenTextRewraps() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let lines = (0..<500).map { "Line \($0) " + String(repeating: "abcdefgh ", count: 7) }
        let file = try fixture.add("long.txt", text: lines.joined(separator: "\n"))
        let view = file.textView
        let offset = (view.string as NSString).range(of: "Line 285 ").location
        view.scrollRangeToVisible(NSRange(location: offset, length: 0))
        fixture.layout()
        func middle() -> Int {
            let rect = view.visibleRect.intersection(view.bounds)
            return view.characterIndexForInsertion(at: NSPoint(x: rect.midX, y: rect.midY))
        }
        let original = middle()
        XCTAssertGreaterThan(original, 10_000)
        XCTAssertEqual(view.selectedRange().location, 0)
        for _ in 0..<3 { XCTAssertTrue(fixture.zoom.apply(.larger)); fixture.layout() }
        XCTAssertLessThan(abs(middle() - original), 1_500)
        XCTAssertEqual(view.selectedRange().location, 0)
        XCTAssertFalse(file.dirty)
        XCTAssertFalse(file.undoStack.canUndo)
    }

    @MainActor
    func testZoomKeepsTheVisiblePartOfOneWrappedParagraphWhenCaretIsElsewhere() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let session = try fixture.add("paragraph.txt", text: String(repeating: "123456789 ", count: 2_000))
        let view = session.textView
        view.scrollRangeToVisible(NSRange(location: 10_000, length: 0))
        fixture.layout()
        func center() -> Int {
            let rect = view.visibleRect.intersection(view.bounds)
            return view.characterIndexForInsertion(at: NSPoint(x: rect.midX, y: rect.midY))
        }
        let original = center()
        XCTAssertGreaterThan(original, 8_000)
        for action in [EditorTextZoom.Action.larger, .larger, .larger, .reset, .smaller] {
            XCTAssertTrue(fixture.zoom.apply(action))
            fixture.layout()
            fixture.assertFitted(view)
            XCTAssertLessThan(abs(center() - original), 1_200)
            XCTAssertEqual(view.selectedRange().location, 0)
            XCTAssertNotNil(view.textLayoutManager)
        }
    }

    @MainActor
    func testOneUnwrappedLineKeepsItsHorizontalPositionEvenWithBlankSpaceBelow() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let session = try fixture.add("wide.txt", text: String(repeating: "a", count: TextLayoutBudget.wrapLimit + 1))
        let view = session.textView
        XCTAssertTrue(view.isHorizontallyResizable)
        view.scrollRangeToVisible(NSRange(location: 100_000, length: 0))
        fixture.layout()
        let center = view.visibleRect.midX
        XCTAssertGreaterThan(center, 100_000)
        for action in [EditorTextZoom.Action.larger, .larger, .reset] {
            XCTAssertTrue(fixture.zoom.apply(action))
            fixture.layout()
            XCTAssertEqual(view.visibleRect.midX, center, accuracy: 40)
            XCTAssertEqual(view.selectedRange().location, 0)
        }
    }

    @MainActor
    func testReflowAfterResizingAndSwitchingTheCSVView() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let session = try fixture.add("rows.csv", text: String(repeating: "abc," + String(repeating: "xyz ", count: 25) + "\n", count: 500))
        let presentation = try XCTUnwrap(session.presentation)
        XCTAssertTrue(presentation.setShowsStructure(false))
        fixture.layout()
        for action in [EditorTextZoom.Action.larger, .larger, .larger, .reset, .smaller] {
            XCTAssertTrue(fixture.zoom.apply(action))
            fixture.layout()
            fixture.assertFitted(session.textView)
            XCTAssertTrue(presentation.setShowsStructure(true))
            fixture.layout()
            XCTAssertFalse(fixture.zoom.apply(.larger))
            fixture.window.setContentSize(NSSize(width: 755, height: 410))
            fixture.layout()
            XCTAssertTrue(presentation.setShowsStructure(false))
            fixture.layout()
            fixture.assertFitted(session.textView)
            fixture.window.setContentSize(NSSize(width: 650, height: 410))
            fixture.layout()
            fixture.assertFitted(session.textView)
        }
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testZoomedLargeDocumentKeepsItsVisibleParagraphWhenRestored() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let unit = String(repeating: "123456789 ", count: 10)
        let rows = (0..<96_000).map { String($0) + unit }.joined(separator: "\n")
        let session = try fixture.add("many.txt", text: rows)
        for _ in 0..<200 where session.lineRuler.currentIndex == nil { try await Task.sleep(for: .milliseconds(10)) }
        fixture.layout()
        let view = session.textView
        view.scrollRangeToVisible(NSRange(location: rows.utf16.count / 2, length: 0))
        fixture.layout()
        func center() -> Int {
            let rect = view.visibleRect.intersection(view.bounds)
            return view.characterIndexForInsertion(at: NSPoint(x: rect.midX, y: rect.midY))
        }
        for width in [930, 620, 850] {
            XCTAssertTrue(fixture.zoom.apply(.larger))
            fixture.layout()
            try await Task.sleep(for: .milliseconds(20))
            fixture.layout()
            let before = center()
            XCTAssertGreaterThan(before, 4_800_000)
            _ = try fixture.add("note-\(width).txt", text: "A short note")
            fixture.window.setContentSize(NSSize(width: width, height: 450))
            fixture.layout()
            fixture.tabs.focus(session.id)
            fixture.window.makeFirstResponder(view)
            fixture.layout()
            try await Task.sleep(for: .milliseconds(20))
            fixture.layout()
            XCTAssertLessThan(abs(center() - before), 900)
            XCTAssertEqual(view.selectedRange().location, 0)
            fixture.assertFitted(view)
        }
    }

    @MainActor
    func testVisibleSelectionInTheJSONSourceSurvivesReflowAndTreeToggles() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let rows = (0..<300).map { #"{"row": \#($0), "name": "A data point with a long title"}"# }
        let source = "[\n" + rows.joined(separator: ",\n") + "\n]"
        let session = try fixture.add("samples.json", text: source)
        let view = session.textView
        let presentation = try XCTUnwrap(session.presentation)
        let target = (source as NSString).range(of: "164")
        view.setSelectedRange(target)
        view.scrollRangeToVisible(target)
        fixture.layout()
        for action in [EditorTextZoom.Action.larger, .larger, .larger, .reset] {
            XCTAssertTrue(fixture.zoom.apply(action))
            fixture.layout()
            for tree in [false, true] {
                XCTAssertTrue(presentation.setShowsStructure(tree))
                fixture.layout()
                fixture.assertFitted(view)
                XCTAssertEqual(TextReadingPosition.offset(in: view), target.location)
                XCTAssertEqual(view.selectedRange(), target)
            }
        }
        XCTAssertEqual(session.textView.string, source)
        XCTAssertFalse(session.undoStack.canUndo)
    }

    @MainActor
    private final class Fixture {
        let tabs: DocumentTabs
        let app = EditorApplication()
        let content: EditorWindowContent
        let window: NSWindow
        let zoom: EditorTextZoom
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        init() {
            _ = NSApplication.shared
            tabs = DocumentTabs()
            content = EditorWindowContent(documents: tabs, target: app)
            zoom = EditorTextZoom(documents: tabs)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 400),
                              styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = content
        }
        func add(_ name: String, text: String) throws -> EditorSession {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let session = EditorSession(file: try DocumentFile.save(text, to: folder.appendingPathComponent(name), encoding: .utf8))
            tabs.add(session)
            window.makeFirstResponder(session.presentation?.preferredResponder)
            layout()
            return session
        }
        func layout() {
            if let current = tabs.current { content.refresh(current, in: tabs, recoveryUnavailable: false) }
            window.layoutIfNeeded()
            tabs.view.layoutSubtreeIfNeeded()
            if let rep = tabs.view.bitmapImageRepForCachingDisplay(in: tabs.view.bounds) {
                tabs.view.cacheDisplay(in: tabs.view.bounds, to: rep)
            }
        }
        func assertFitted(_ view: NSTextView, file: StaticString = #filePath, line: UInt = #line) {
            guard let scroll = view.enclosingScrollView else { return XCTFail("Missing scroll view", file: file, line: line) }
            let ruler = scroll.rulersVisible ? (scroll.verticalRulerView?.ruleThickness ?? 0) : 0
            let available = scroll.contentView.bounds.width - ruler / scroll.magnification
            XCTAssertEqual(view.frame.width, available, accuracy: 1, file: file, line: line)
            XCTAssertEqual(view.textContainer?.size.width ?? 0, view.frame.width - view.textContainerInset.width * 2,
                           accuracy: 1, file: file, line: line)
        }
        func close() {
            tabs.sessions.forEach(tabs.remove)
            window.close()
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
