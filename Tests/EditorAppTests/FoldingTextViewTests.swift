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
    func testGuidesUseNativeTabStopsAndRemainInsideTheLeadingWhitespace() async throws {
        let fixture = try Fixture("{\n\t\"rows\": [\n\t\t42\n\t]\n}\n", name: "tabs.json")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        fixture.layout()
        let view = fixture.view
        let row = try XCTUnwrap(view.visibleFoldRows().first { $0.index == 2 })
        let first = try XCTUnwrap(row.guideColumn(at: 0))
        let second = try XCTUnwrap(row.guideColumn(at: 1))
        let map = try XCTUnwrap(view.foldMap)
        XCTAssertEqual(map.lines[2].indent, 2)
        let caret = view.firstRect(forCharacterRange: NSRange(location: map.lines[2].start + 2, length: 0), actualRange: nil)
        let glyph = view.convert(fixture.window.convertFromScreen(caret), from: nil)
        XCTAssertGreaterThan(first, view.textContainerOrigin.x)
        XCTAssertGreaterThan(second, first + 10)
        XCTAssertLessThan(second, glyph.minX)
        XCTAssertNil(row.guideColumn(at: 100))
    }

    @MainActor
    func testButtonsFollowVisibleRowsAcrossScrollAndZoom() async throws {
        let source = (0..<180).map { "section\($0):\n  title: " + String(repeating: "word ", count: 45) }.joined(separator: "\n")
        let fixture = try Fixture(source)
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        let scroll = fixture.session.scrollView
        let origin = view.textContainerOrigin
        for (line, scale) in [(1, 1.0), (141, 1.5), (315, 0.9)] {
            view.autoresizingMask.remove(.width)
            scroll.setMagnification(scale, centeredAt: .zero)
            fixture.session.lineRuler.updateScale(scale)
            fixture.layout()
            XCTAssertTrue(fixture.session.goToLine(line))
            try await Task.sleep(for: .milliseconds(50))
            fixture.layout()
            let buttons = view.subviews.compactMap { $0 as? NSButton }.filter {
                $0.accessibilityIdentifier().hasPrefix("source-fold-") == true
            }
            let button = try XCTUnwrap(buttons.first { $0.tag == line - 1 },
                "Expected line \(line) under \(scale) zoom, visible \(fixture.visible), buttons \(buttons.map(\.tag)), frame \(view.visibleRect)")
            let label = try XCTUnwrap(fixture.session.lineRuler.visibleLabels().first { $0.line == line })
            XCTAssertEqual(button.frame.midY, label.textY + label.height / 2, accuracy: 0.5)
            XCTAssertLessThan(button.frame.maxX, origin.x)
            XCTAssertEqual(button.accessibilityLabel(), L10n.format(.foldAtLine, line))
            XCTAssertLessThan(buttons.count, 22)
            XCTAssertEqual(Set(buttons.map(\.tag)).count, buttons.count)
            let point = NSPoint(x: button.frame.midX, y: button.frame.midY)
            let clip = scroll.contentView
            XCTAssertTrue(clip.hitTest(view.convert(point, to: clip.superview)) === button)
            button.performClick(nil)
            fixture.layout()
            XCTAssertTrue(view.canPerformFold(.unfoldAll))
            XCTAssertFalse(fixture.visible.contains(line + 1))
            let badge = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first {
                $0.accessibilityIdentifier() == "source-expand-\(line)"
            }, "Missing count at \(line), visible \(fixture.visible), bounds \(view.visibleRect), controls \(view.subviews.compactMap { ($0 as? NSButton)?.accessibilityIdentifier() })")
            XCTAssertEqual(badge.accessibilityLabel(), L10n.format(.unfoldAtLine, line))
            let countPoint = NSPoint(x: badge.frame.midX, y: badge.frame.midY)
            XCTAssertTrue(clip.hitTest(view.convert(countPoint, to: clip.superview)) === badge)
            badge.performClick(nil)
            XCTAssertTrue(fixture.visible.contains(line + 1))
            XCTAssertNil(badge.superview)
        }
        XCTAssertFalse(fixture.session.dirty)
    }

    @MainActor
    func testAccessibleButtonsAndGutterRemainCurrentThroughShortEdits() async throws {
        let fixture = try Fixture("{\n  \"city\": \"Paris\"\n}", name: "city.json")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        fixture.layout()
        let view = fixture.view
        let original = view.textContainerInset
        let arrow = try XCTUnwrap(view.subviews.first { $0.accessibilityIdentifier() == "source-fold-1" })
        func commands() -> [String] {
            fixture.layout()
            return (view.accessibilityChildren() ?? []).compactMap { child in
                guard let element = child as? NSAccessibilityProtocol,
                      element.accessibilityRole() == .button else { return nil }
                // AppKit can expose the button's cell as the press target.
                let button = child as? NSButton ?? (child as? NSButtonCell)?.controlView as? NSButton
                return button?.accessibilityLabel() ?? element.accessibilityLabel()
            }
        }
        XCTAssertEqual(commands(), [L10n.format(.foldAtLine, 1)])
        XCTAssertTrue(view.performFold(.fold))
        XCTAssertEqual(commands(), [L10n.format(.unfoldAtLine, 1)])
        XCTAssertTrue(view.performFold(.unfoldAll))
        view.insertText("Lyon", replacementRange: (view.string as NSString).range(of: "Paris"))
        fixture.layout()
        XCTAssertNotNil(view.foldMap)
        XCTAssertTrue(arrow.superview === view)
        let lastQuote = (view.string as NSString).range(of: "\"", options: .backwards)
        view.insertText("", replacementRange: lastQuote)
        fixture.layout()
        XCTAssertNil(view.foldMap)
        XCTAssertNil(arrow.superview)
        XCTAssertEqual(view.textContainerInset, original)
        XCTAssertEqual(commands(), [])
        view.insertText("\"", replacementRange: NSRange(location: lastQuote.location, length: 0))
        fixture.layout()
        XCTAssertEqual(commands(), [L10n.format(.foldAtLine, 1)])
        XCTAssertEqual(view.textContainerInset, original)
        XCTAssertEqual(view.string, "{\n  \"city\": \"Lyon\"\n}")
    }

    @MainActor
    func testFoldMenuTargetsCurrentTabAndRespectsModalStateAndComposition() async throws {
        let fixture = try Fixture("group:\n  child:\n    value: 10\nnext: 20")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let session = fixture.session
        let tabs = DocumentTabs()
        let menu = NSMenu()
        let controller = EditorFoldingMenu(documents: tabs)
        controller.install(in: menu)
        tabs.add(session)
        let fold = try XCTUnwrap(menu.item(withTitle: L10n.text(.fold)))
        let expand = try XCTUnwrap(menu.item(withTitle: L10n.text(.unfoldAll)))
        XCTAssertEqual(fold.keyEquivalentModifierMask, [.option, .command])
        XCTAssertTrue(controller.validateMenuItem(fold))
        menu.performActionForItem(at: menu.index(of: fold))
        XCTAssertTrue(controller.validateMenuItem(expand))
        let blank = EditorSession()
        tabs.add(blank)
        XCTAssertFalse(controller.validateMenuItem(expand))
        tabs.focus(session.id)
        XCTAssertTrue(controller.validateMenuItem(expand))
        tabs.canNavigate = { false }
        XCTAssertFalse(controller.validateMenuItem(expand))
        tabs.canNavigate = { true }
        menu.performActionForItem(at: menu.index(of: expand))
        XCTAssertFalse(controller.validateMenuItem(expand))
        session.textView.setMarkedText("中", selectedRange: NSRange(location: 1, length: 0),
                                       replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(session.textView.hasMarkedText())
        XCTAssertFalse(controller.validateMenuItem(fold))
        session.textView.unmarkText()
        tabs.remove(blank)
        tabs.remove(session)
    }

    @MainActor
    func testManyFoldedSiblingsKeepTheScrollableDocumentBeyondTheFirstScreen() async throws {
        for ending in ["", "\n", "\nend: true"] {
            let source = (1...800).map { "entry\($0):\n  name: station" }.joined(separator: "\n") + ending
            let fixture = try Fixture(source)
            defer { fixture.close() }
            try await fixture.waitUntilReady()
            let view = fixture.view
            XCTAssertTrue(view.performFold(.foldAll))
            fixture.layout()
            let clip = fixture.session.scrollView.contentView
            XCTAssertGreaterThan(view.frame.height, 800 * 10, "The scroll thumb should represent all visible headers")
            let nextPage = clip.bounds.offsetBy(dx: 0, dy: clip.bounds.height)
            clip.scroll(to: clip.constrainBoundsRect(nextPage).origin)
            fixture.session.scrollView.reflectScrolledClipView(clip)
            fixture.layout()
            XCTAssertEqual(clip.bounds.minY, nextPage.minY, accuracy: 1)
            XCTAssertFalse(fixture.visible.contains(1))
            XCTAssertTrue(fixture.visible.allSatisfy { !$0.isMultiple(of: 2) })
            XCTAssertTrue(fixture.session.goToLine(1_599))
            XCTAssertTrue(fixture.visible.contains(1_599))
            XCTAssertTrue(view.performFold(.unfoldAll))
            XCTAssertEqual(view.string, source)
            XCTAssertFalse(fixture.session.dirty)
        }
    }

    @MainActor
    func testCollapsingThousandsOfLinesNearTheBottomLeavesAUsableViewport() async throws {
        let source = "root:\n" + (1...4_000).map { "  item\($0): data\n" }.joined() + "next: true\n"
        let fixture = try Fixture(source)
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        XCTAssertTrue(fixture.session.goToLine(3_980))
        fixture.layout()
        XCTAssertTrue(view.performFold(.fold))
        fixture.layout()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.visible, [1, 4_002, 4_003])
        XCTAssertEqual(view.selectedRange(), NSRange(location: 5, length: 0))
        XCTAssertLessThanOrEqual(view.frame.height, fixture.session.scrollView.bounds.height + 40)
        XCTAssertTrue(view.performFold(.unfoldAll))
        XCTAssertTrue(fixture.visible.contains(2))
        // Reproduce scrolling away from the caret before using the menu.
        let target = try XCTUnwrap(fixture.session.lineRuler.currentIndex?.insertionRange(forLine: 3_800))
        view.scrollRangeToVisible(target)
        fixture.layout()
        XCTAssertFalse(fixture.visible.contains(1))
        XCTAssertTrue(view.performFold(.foldAll))
        fixture.layout()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.visible, [1, 4_002, 4_003])
        XCTAssertEqual(view.string, source)
        XCTAssertFalse(fixture.session.dirty)
    }

    @MainActor
    func testUndoOfAnEditInsideANowFoldedRegionRevealsTheRestoredText() async throws {
        let before = "settings:\n  title: sun\nend: true"
        let fixture = try Fixture(before)
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        view.insertText("moon", replacementRange: (before as NSString).range(of: "sun"))
        view.breakUndoCoalescing()
        try await fixture.waitUntilReady()
        XCTAssertTrue(view.performFold(.fold))
        XCTAssertEqual(fixture.visible, [1, 3])
        fixture.session.undoStack.undo()
        try await fixture.waitUntilReady()
        XCTAssertEqual(view.string, before)
        XCTAssertEqual(fixture.visible, [1, 2, 3])
        XCTAssertFalse(fixture.session.dirty)
        fixture.session.undoStack.redo()
        try await fixture.waitUntilReady()
        XCTAssertEqual(view.string, before.replacingOccurrences(of: "sun", with: "moon"))
        XCTAssertTrue(fixture.session.dirty)
    }

    @MainActor
    func testSaveAndReloadKeepEveryHiddenByteAndClearStaleFolds() async throws {
        let before = "version: 1\r\nprofile:\r\n  name: 杭州🛥️\r\n  label: e\u{301}\r\nnext: 2\r\n"
        let fixture = try Fixture(before)
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view, session = fixture.session
        let url = try XCTUnwrap(session.documentURL)
        XCTAssertTrue(view.toggleFold(at: 1))
        view.insertText("19", replacementRange: (before as NSString).range(of: "1"))
        view.breakUndoCoalescing()
        try await fixture.waitUntilReady()
        XCTAssertEqual(fixture.visible, [1, 2, 5, 6])
        let expected = before.replacingOccurrences(of: "1", with: "19")
        XCTAssertEqual(session.recoveryContent.map { Data($0.text.utf8) }, Data(expected.utf8))
        XCTAssertTrue(DocumentSave.submit(session, among: [session]) { XCTFail("\($0)") })
        let request = try XCTUnwrap(session.saveRequest)
        let finished = await request.finish()
        XCTAssertTrue(finished)
        XCTAssertEqual(try Data(contentsOf: url), Data(expected.utf8))
        XCTAssertEqual(fixture.visible, [1, 2, 5, 6])
        XCTAssertFalse(session.dirty)
        let external = expected.replacingOccurrences(of: "杭州", with: "大理")
        try Data(external.utf8).write(to: url, options: .atomic)
        session.reload(try DocumentFile.read(url))
        try await fixture.waitUntilReady()
        XCTAssertEqual(fixture.visible, Array(1...6))
        XCTAssertEqual(Data(view.string.utf8), Data(external.utf8))
        XCTAssertFalse(view.canPerformFold(.unfoldAll))
        XCTAssertFalse(session.dirty)
        XCTAssertFalse(session.undoStack.canUndo)
    }

    @MainActor
    func testExplicitLineEndingCommandConvertsHiddenRowsOnFirstAttemptAndUndoesOnce() async throws {
        let before = "root:\r\n  child: 中\r\n  n: 1\r\nother: 2\r\n"
        let fixture = try Fixture(before)
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        XCTAssertTrue(fixture.view.toggleFold(at: 0))
        let success = await fixture.session.applyNewlineConversion(.lf, actionName: "Use LF")
        XCTAssertTrue(success)
        XCTAssertEqual(fixture.view.string, before.replacingOccurrences(of: "\r\n", with: "\n"))
        XCTAssertFalse(fixture.view.canPerformFold(.unfoldAll))
        fixture.session.undoStack.undo()
        XCTAssertEqual(fixture.view.string, before)
        XCTAssertFalse(fixture.session.dirty)
    }

    @MainActor
    func testFindCanRevealAHiddenRangeBeforeChangingSelection() async throws {
        let fixture = try Fixture("first:\n  id: 1\nsecond:\n  id: 2\nend: true")
        defer { fixture.close() }
        try await fixture.waitUntilReady()
        let view = fixture.view
        XCTAssertTrue(view.performFold(.levelOne))
        XCTAssertEqual(fixture.visible, [1, 3, 5])
        let selection = view.selectedRange()
        view.scrollRangeToVisible((view.string as NSString).range(of: "id: 2"))
        XCTAssertEqual(fixture.visible, [1, 3, 4, 5])
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertFalse(fixture.session.dirty)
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
