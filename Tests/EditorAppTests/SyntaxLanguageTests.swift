import AppKit
@testable import EditorUI
import XCTest

final class SyntaxLanguageTests: XCTestCase {
    func testScannerRetainsOnlyOneExtraSpanForDetectingOverflow() {
        for (language, unit) in [(SyntaxLanguage.json, "0,"), (.python, "1 "),
                                 (.yaml, "1,"), (.toml, "1,"), (.sql, "1,"),
                                 (.xml, "<a/>"), (.html, "<a>"), (.css, ".a "), (.markdown, "# hi\n")] {
            let exact = String(repeating: unit, count: SyntaxHighlighter.maximumSpans)
            let overflow = exact + exact
            XCTAssertEqual(SyntaxScanner.tokens(in: exact, language: language).count,
                           SyntaxHighlighter.maximumSpans, language.rawValue)
            XCTAssertEqual(SyntaxScanner.tokens(in: overflow, language: language).count,
                           SyntaxHighlighter.maximumSpans + 1, language.rawValue)
        }
    }

    @MainActor
    func testSpanLimitLeavesNoPartialColorOrUndoAndReenablesAfterEditing() async throws {
        _ = NSApplication.shared
        let highlighter = SyntaxHighlighter()
        let view = NSTextView(usingTextLayoutManager: true)
        view.allowsUndo = true
        let source = String(repeating: "0,", count: SyntaxHighlighter.maximumSpans + 1)
        view.string = source
        let selection = NSRange(location: 2, length: 2)
        view.setSelectedRange(selection)
        view.textStorage?.addAttribute(.foregroundColor, value: NSColor.systemRed, range: selection)
        var warnings = 0
        highlighter.onSpanLimit = { warnings += 1 }
        defer { highlighter.cancel() }
        highlighter.highlight(textView: view, fileURL: nil, override: .json)
        try await waitUntil { highlighter.isDense }
        XCTAssertTrue(highlighter.isLimited)
        XCTAssertEqual(warnings, 1)
        XCTAssertEqual(view.string, source)
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(color(in: view, at: 0), EditorTheme.ink)
        XCTAssertEqual(color(in: view, at: 2), EditorTheme.ink)
        XCTAssertEqual(color(in: view, at: source.utf16.count - 2), EditorTheme.ink)
        XCTAssertFalse(view.undoManager?.canUndo ?? false)
        view.string = "true"
        highlighter.highlight(textView: view, fileURL: nil, override: .json)
        try await waitUntil { self.color(in: view, at: 0) == EditorTheme.keyword }
        XCTAssertFalse(highlighter.isDense)
        XCTAssertFalse(highlighter.isLimited)
        XCTAssertEqual(warnings, 1)
    }

    @MainActor
    func testStaleDenseResultCannotDisableNewerSmallDocumentOrOverride() async throws {
        _ = NSApplication.shared
        let highlighter = SyntaxHighlighter()
        let view = NSTextView(usingTextLayoutManager: true)
        defer { highlighter.cancel() }
        view.string = String(repeating: "1,", count: SyntaxHighlighter.maximumSpans + 1)
        highlighter.onSpanLimit = { XCTFail("Stale density warning") }
        highlighter.highlight(textView: view, fileURL: nil, override: .yaml)
        view.string = "SELECT items"
        highlighter.highlight(textView: view, fileURL: nil, override: .sql)
        try await waitUntil { self.color(in: view, at: 0) == EditorTheme.keyword }
        XCTAssertFalse(highlighter.isLimited)
        XCTAssertFalse(highlighter.isDense)
    }

    @MainActor
    func testPlainFallbackLeavesCleanStorageAloneAndStillClearsStrayColors() throws {
        _ = NSApplication.shared
        let highlighter = SyntaxHighlighter()
        let view = NSTextView(usingTextLayoutManager: true)
        view.isRichText = false
        view.string = String(repeating: "abc\n", count: 60_000)
        let storage = try XCTUnwrap(view.textStorage)
        let end = NSRange(location: storage.length - 1, length: 1)
        highlighter.highlight(textView: view, fileURL: nil, override: .python)
        XCTAssertTrue(highlighter.isLimited)
        let listener = AttributeListener()
        storage.delegate = listener
        defer { storage.delegate = nil }
        highlighter.highlight(textView: view, fileURL: nil, override: .python)
        XCTAssertEqual(listener.changes, 0)
        storage.addAttribute(.foregroundColor, value: EditorTheme.string, range: end)
        XCTAssertEqual(listener.changes, 1)
        highlighter.highlight(textView: view, fileURL: nil, override: .plainText)
        XCTAssertEqual(color(in: view, at: end.location), EditorTheme.ink)
        XCTAssertEqual(listener.changes, 2)
        highlighter.highlight(textView: view, fileURL: nil, override: .plainText)
        XCTAssertEqual(listener.changes, 2)
    }

    private final class AttributeListener: NSObject, NSTextStorageDelegate {
        private(set) var changes = 0
        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                         range editedRange: NSRange, changeInLength delta: Int) {
            if editedMask.contains(.editedAttributes) { changes += 1 }
        }
    }

    @MainActor
    func testCanonicallyEquivalentUnreportedEditRejectsOldUTF16ColorRanges() async throws {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        view.string = "\"é\" true"
        let highlighter = SyntaxHighlighter()
        defer { highlighter.cancel() }
        highlighter.highlight(textView: view, fileURL: nil, override: .json)
        // NSString permits this edit without the NSTextView change delegate.
        // Swift String equality treats these buffers as equal, but token ranges
        // belong to different UTF-16 offsets after the composed character.
        view.textStorage?.replaceCharacters(in: NSRange(location: 1, length: 1), with: "e\u{301}")
        let range = NSRange(location: 0, length: view.textStorage?.length ?? 0)
        view.textStorage?.addAttribute(.foregroundColor, value: NSColor.systemRed, range: range)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(color(in: view, at: 0), .systemRed)
        XCTAssertEqual(color(in: view, at: 6), .systemRed)
        XCTAssertTrue(view.string.utf16.elementsEqual("\"e\u{301}\" true".utf16))
    }

    func testAutomaticDetectionAndNamesRemainCompatible() {
        let cases: [(String, SyntaxLanguage)] = [
            ("a.json", .json), ("a.jsonc", .jsonWithComments), ("a.PY", .python),
            ("a.pyw", .python), ("a.java", .java), ("a.jsx", .javascript),
            ("a.mjs", .javascript), ("a.tsx", .typescript), ("a.cts", .typescript),
            ("a.sh", .shell), (".zshrc", .shell), ("a.swift", .swift),
            ("a.c", .c), ("a.h", .c), ("a.C", .cpp), ("a.cpp", .cpp),
            ("a.cc", .cpp), ("a.cxx", .cpp), ("a.hpp", .cpp), ("a.ipp", .cpp),
            ("a.go", .go), ("a.rs", .rust), ("app.YML", .yaml),
            ("stack.yaml", .yaml), ("config.toml", .toml), ("query.SQL", .sql),
            ("README.md", .markdown), ("notes.markdown", .markdown), ("test.HTML", .html),
            ("site.htm", .html), ("app.xml", .xml), ("icon.svg", .xml), ("theme.css", .css)
        ]
        for (name, language) in cases {
            let url = URL(fileURLWithPath: "/fixtures/" + name)
            XCTAssertEqual(SyntaxLanguage.forFile(url), language)
            XCTAssertEqual(SyntaxHighlighter.languageName(for: url), language.displayName)
        }
        XCTAssertNil(SyntaxLanguage.forFile(nil))
        XCTAssertNil(SyntaxLanguage.forFile(URL(fileURLWithPath: "/fixtures/unknown")))
        XCTAssertEqual(SyntaxHighlighter.languageName(for: nil), SyntaxLanguage.plainText.displayName)
        XCTAssertEqual(Set(SyntaxLanguage.allCases.map(\.rawValue)).count, SyntaxLanguage.allCases.count)
        XCTAssertTrue(SyntaxLanguage.allCases.contains(.plainText))
    }

    @MainActor
    func testExplicitLanguageHighlightsExtensionlessTextAndPlainTextClearsIt() async throws {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        view.allowsUndo = true
        view.string = "def greet():\n    return \"中文 🦊\"\n"
        let source = Array(view.string.utf16)
        let selection = NSRange(location: 4, length: 5)
        view.setSelectedRange(selection)
        let highlighter = SyntaxHighlighter()
        defer { highlighter.cancel() }
        highlighter.highlight(textView: view, fileURL: nil, override: .python)
        try await waitUntil { self.color(in: view, at: 0) == EditorTheme.keyword }
        XCTAssertEqual(SyntaxHighlighter.languageName(for: nil, override: .python), "Python")
        let stringRange = (view.string as NSString).range(of: "\"中文")
        XCTAssertEqual(color(in: view, at: stringRange.location), EditorTheme.string)
        highlighter.highlight(textView: view, fileURL: URL(fileURLWithPath: "/fixtures/a.py"), override: .plainText)
        XCTAssertEqual(color(in: view, at: 0), EditorTheme.ink)
        XCTAssertEqual(SyntaxHighlighter.languageName(for: URL(fileURLWithPath: "/fixtures/a.py"), override: .plainText),
                       SyntaxLanguage.plainText.displayName)
        XCTAssertEqual(Array(view.string.utf16), source)
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertFalse(view.undoManager?.canUndo ?? false)
    }

    @MainActor
    func testChangingOverrideCancelsOldWorkAndAutomaticModeCanBeRestored() async throws {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        view.string = "def sample(): pass"
        let highlighter = SyntaxHighlighter()
        defer { highlighter.cancel() }
        let pythonURL = URL(fileURLWithPath: "/fixtures/a.py")
        highlighter.highlight(textView: view, fileURL: pythonURL, override: .python)
        highlighter.highlight(textView: view, fileURL: pythonURL, override: .javascript)
        // Wait beyond the former request's debounce and worker to check that an
        // older Python request cannot restore its keyword color.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(color(in: view, at: 0), EditorTheme.ink)
        highlighter.highlight(textView: view, fileURL: pythonURL, override: nil)
        try await waitUntil { self.color(in: view, at: 0) == EditorTheme.keyword }
        highlighter.highlight(textView: view, fileURL: pythonURL, override: .python)
        highlighter.highlight(textView: view, fileURL: pythonURL, override: .plainText)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(color(in: view, at: 0), EditorTheme.ink)
    }

    @MainActor
    func testManualOverrideKeepsExistingResourceLimits() {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        view.string = String(repeating: "a", count: SyntaxHighlighter.maximumUTF8Bytes + 1)
        let highlighter = SyntaxHighlighter()
        defer { highlighter.cancel() }
        highlighter.highlight(textView: view, fileURL: nil, override: .python)
        XCTAssertTrue(highlighter.isLimited)
        XCTAssertEqual(color(in: view, at: 0), EditorTheme.ink)
    }

    @MainActor
    private func color(in view: NSTextView, at location: Int) -> NSColor? {
        view.textStorage?.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            guard ContinuousClock.now < deadline else { XCTFail("Timed out waiting for syntax coloring"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
