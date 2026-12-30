import AppKit
import EditorUI
import XCTest

final class ExpandedSyntaxTests: XCTestCase {
    @MainActor
    func testNewLanguagesColorBasicSpansWithoutChangingTextSelectionOrUndo() async throws {
        let fixtures: [(SyntaxLanguage, String, String)] = [
            (.swift, "let answer = \"中文 🦊 e\u{301}\" // note\r\nreturn answer", "let"),
            (.c, "int answer = 42; /* note */\r\nreturn \"中文 🦊 e\u{301}\";", "int"),
            (.cpp, "auto answer = \"中文 🦊 e\u{301}\"; // note\r\nreturn answer;", "auto"),
            (.go, "var answer = \"中文 🦊 e\u{301}\" // note\r\nreturn answer", "var"),
            (.rust, "let answer = \"中文 🦊 e\u{301}\"; // note\r\nreturn answer;", "let")
        ]
        for (language, source, keyword) in fixtures {
            try await assertHighlights(source, language: language, expected: [
                (keyword, EditorTheme.keyword), ("中文 🦊 e\u{301}", EditorTheme.string),
                ("note", EditorTheme.comment), ("return", EditorTheme.keyword)
            ])
        }
    }

    @MainActor
    func testSwiftAndRustNestBlockCommentsWhileCPlusPlusAndGoEndAtFirstClose() async throws {
        for language in [SyntaxLanguage.swift, .rust] {
            try await assertHighlights("/* outer /* inner */ let hidden = 1; */\nlet visible = 2;",
                                       language: language, expected: [
                ("inner", EditorTheme.comment, 5), ("let hidden", EditorTheme.comment, 10),
                ("let visible", EditorTheme.keyword, 3)
            ])
        }
        for (language, keyword) in [(SyntaxLanguage.c, "int"), (.cpp, "auto"), (.go, "var")] {
            try await assertHighlights("/* outer /* inner */ \(keyword) visible; */\nreturn visible;",
                                       language: language, expected: [
                ("inner", EditorTheme.comment), (keyword, EditorTheme.keyword), ("return", EditorTheme.keyword)
            ])
        }
    }

    @MainActor
    func testGoRawBacktickClosesAfterLiteralBackslash() async throws {
        let source = #"var raw = `tail\` + "after" // outside"# + "\nreturn raw"
        try await assertHighlights(source, language: .go, expected: [
            (#"`tail\`"#, EditorTheme.string), ("after", EditorTheme.string),
            ("outside", EditorTheme.comment), ("return", EditorTheme.keyword)
        ])
    }

    @MainActor
    func testSwiftHashDelimitedAndMultilineStringsKeepInternalQuotesOpaque() async throws {
        let source = ###"""
        let raw = ##"inner "# quote \##n"## // outside raw
        let multiline = """
        first " quote
        second line
        """
        let `class` = raw
        return raw
        """###
        try await assertHighlights(source, language: .swift, expected: [
            ("inner \"# quote", EditorTheme.string), ("outside raw", EditorTheme.comment),
            ("first \" quote", EditorTheme.string), ("second line", EditorTheme.string), ("`class`", EditorTheme.ink),
            ("return", EditorTheme.keyword)
        ])
    }

    @MainActor
    func testRustLifetimesDoNotConsumeCharacterOrRawStringSpans() async throws {
        let source = ###"""
        fn borrow<'a>(value: &'a str) -> &'a str {
            let character = '🦊';
            let escaped = '\n';
            let raw = r##"inner "# quote"##;
            return value;
        }
        """###
        try await assertHighlights(source, language: .rust, expected: [
            ("fn", EditorTheme.keyword), ("value:", EditorTheme.ink),
            ("'🦊'", EditorTheme.string), (#"'\n'"#, EditorTheme.string),
            ("inner \"# quote", EditorTheme.string), ("return", EditorTheme.keyword)
        ])
    }

    @MainActor
    func testCppNumbersRawDelimitersAndCContinuedLiteralsPreserveFollowingCode() async throws {
        let source = ##"""
        auto raw = u8R"tag(first " )wrong" tail \)tag";
        auto count = 1'000'000;
        auto decimal = 1e1'0;
        auto hexadecimal = 0x1.fp1'0;
        return count;
        """##
        try await assertHighlights(source, language: .cpp, expected: [
            ("auto raw", EditorTheme.keyword, 4), ("u8R\"tag(", EditorTheme.string, 8),
            ("first \" )wrong\" tail", EditorTheme.string, 20), ("1'000'000", EditorTheme.number, 9),
            ("1e1'0", EditorTheme.number, 5), ("0x1.fp1'0", EditorTheme.number, 9),
            ("return", EditorTheme.keyword, 6)
        ])
        let continued = "const char *value = u8\"first\\\r\nsecond\"; // outside\nreturn value;"
        try await assertHighlights(continued, language: .c, expected: [
            ("const", EditorTheme.keyword), ("u8\"first\\\r\nsecond\"", EditorTheme.string),
            ("outside", EditorTheme.comment), ("return", EditorTheme.keyword)
        ])
    }

    @MainActor
    func testExistingLanguagesRetainQuotedCommentsKeywordsAndJSONKeys() async throws {
        let python = "def sample():\n    text = \"\"\"first \" quote\nsecond\n\"\"\"\n    # note\n    return text"
        try await assertHighlights(python, language: .python, expected: [
            ("def", EditorTheme.keyword), ("first \" quote", EditorTheme.string), ("second", EditorTheme.string),
            ("note", EditorTheme.comment), ("return", EditorTheme.keyword)
        ])
        let java = "class Sample {\nString text = \"\"\"\nfirst \" quote\nsecond\n\"\"\";\n// note\nreturn text;\n}"
        try await assertHighlights(java, language: .java, expected: [
            ("class", EditorTheme.keyword), ("first \" quote", EditorTheme.string), ("second", EditorTheme.string),
            ("note", EditorTheme.comment), ("return", EditorTheme.keyword)
        ])
        try await assertHighlights("const value = `中文 ${name}`; // note\nreturn value;",
                                   language: .javascript, expected: [
            ("const", EditorTheme.keyword), ("中文 ${name}", EditorTheme.string),
            ("note", EditorTheme.comment), ("return", EditorTheme.keyword)
        ])
        try await assertHighlights("interface Item {}\nconst value: string = \"中文\"; /* note */\nreturn value;",
                                   language: .typescript, expected: [
            ("interface", EditorTheme.keyword), ("string", EditorTheme.keyword), ("中文", EditorTheme.string),
            ("note", EditorTheme.comment), ("return", EditorTheme.keyword)
        ])
        for language in [SyntaxLanguage.json, .jsonWithComments] {
            let comment = language == .jsonWithComments ? "/* note */ " : ""
            var expected: [(String, NSColor)] = [
                ("\"key\"", EditorTheme.key), ("中文", EditorTheme.string), ("true", EditorTheme.keyword)
            ]
            if language == .jsonWithComments { expected.append(("note", EditorTheme.comment)) }
            try await assertHighlights("{\"key\": \"中文\", \(comment)\"flag\": true}",
                                       language: language, expected: expected)
        }
        try await assertHighlights("if true; then\nvalue='中文'\n# note\nprintf $value\nfi",
                                   language: .shell, expected: [
            ("if", EditorTheme.keyword), ("then", EditorTheme.keyword), ("中文", EditorTheme.string),
            ("note", EditorTheme.comment), ("$value", EditorTheme.variable), ("fi", EditorTheme.keyword)
        ])
    }

    @MainActor
    func testUnfinishedSpansAndLongMalformedHashRunRemainBoundedAndEditable() async throws {
        let unfinished: [(SyntaxLanguage, String, String)] = [
            (.swift, "let raw = ##\"unfinished \" # still", "##\"unfinished \" # still"),
            (.swift, "let text = \"\"\"\nline with \" quote", "\"\"\"\nline with \" quote"),
            (.rust, "let text = r##\"line\nnext \"# still", "r##\"line\nnext \"# still"),
            (.cpp, "auto text = R\"tag(first\nnext )wrong\";", "R\"tag(first\nnext )wrong\";"),
            (.go, "var text = `first\nnext \\", "`first\nnext \\")
        ]
        for (language, source, span) in unfinished {
            try await assertHighlights(source, language: language, expected: [(span, EditorTheme.string)])
        }
        for language in [SyntaxLanguage.swift, .rust, .c, .cpp, .go] {
            let source = language == .swift || language == .rust
                ? "/* outer /* inner */ remains" : "/* unfinished comment"
            try await assertHighlights(source, language: language, expected: [(source, EditorTheme.comment)])
        }
        // This is below the shared 200 KiB limit. A malformed prefix must not
        // rescan every hash suffix or swallow the ordinary code that follows.
        let source = String(repeating: "#", count: 120_000) + "\nlet value = 1"
        XCTAssertLessThan(source.utf8.count, SyntaxHighlighter.maximumUTF8Bytes)
        try await assertHighlights(source, language: .swift, expected: [
            ("let", EditorTheme.keyword), ("value", EditorTheme.ink), ("1", EditorTheme.number)
        ])
    }

    @MainActor
    func testYAMLMappingBlockAndEscapedTextStayInTheirOwnSpans() async throws {
        let yaml = "---\r\n- 名称: 'can''t # 🦊' # tail\n  enabled: true\n  port: 4310\n" +
            "  config: &main {a: null, b: -1.25e3}\n  long text: |-\r\n    # not a comment\n" +
            "    flag: false\n  copy: *main\n  url: http://example.invalid/#fragment"
        try await assertHighlights(yaml, language: .yaml, expected: [
            ("---", EditorTheme.keyword), ("名称", EditorTheme.key), ("'can''t # 🦊'", EditorTheme.string),
            ("# tail", EditorTheme.comment), ("enabled", EditorTheme.key), ("true", EditorTheme.keyword),
            ("4310", EditorTheme.number), ("&main", EditorTheme.variable), ("null", EditorTheme.keyword),
            ("-1.25e3", EditorTheme.number), ("long text", EditorTheme.key),
            ("# not a comment", EditorTheme.string), ("flag: false", EditorTheme.string),
            ("copy", EditorTheme.key), ("*main", EditorTheme.variable), ("#fragment", EditorTheme.ink)
        ])
    }

    @MainActor
    func testYAMLScriptInASequenceStopsBeforeTheNextMappingKey() async throws {
        let text = "steps:\n  - run: |-\n      echo:\n        - literal\n    env:\n      DEBUG: true\n" +
            "  -   run: !tag >\n        hello\n      settings:\n        retries: 3\n  - |\n    plain: text"
        try await assertHighlights(text, language: .yaml, expected: [
            ("echo:", EditorTheme.string), ("literal", EditorTheme.string), ("env", EditorTheme.key),
            ("DEBUG", EditorTheme.key), ("true", EditorTheme.keyword), ("hello", EditorTheme.string),
            ("settings", EditorTheme.key), ("retries", EditorTheme.key), ("3", EditorTheme.number),
            ("plain: text", EditorTheme.string)
        ])
    }

    @MainActor
    func testTOMLDottedKeysAndMultilineStringsKeepLiteralHashes() async throws {
        let toml = "[[tool.\"a]b\"]] # group\nx.y = \"quote \\\" # literal\"\r\n" +
            "cfg . title = '中文 🦊'\nports = [1234, 5678]\nactive = false\n" +
            "text = \"\"\"abc\n# inside\nend\"\"\" # last\nvalue = 123_456_789_012\n"
        try await assertHighlights(toml, language: .toml, expected: [
            ("[[tool.\"a]b\"]]", EditorTheme.key), ("# group", EditorTheme.comment),
            ("x.y", EditorTheme.key), ("# literal", EditorTheme.string), ("cfg", EditorTheme.key),
            ("title", EditorTheme.key), ("'中文 🦊'", EditorTheme.string), ("5678", EditorTheme.number),
            ("false", EditorTheme.keyword), ("# inside", EditorTheme.string), ("# last", EditorTheme.comment),
            ("123_456_789_012", EditorTheme.number)
        ])
    }

    @MainActor
    func testSQLMixedCaseKeywordsAndDoubledQuotes() async throws {
        let sql = "SeLeCt \"🦊\"\"名\", 'can''t -- text', -1.45E-7, 整数from, ordering\r\n" +
            "FROM things /* insert\n here */ WHERE enabled IS NOT NULL -- condition"
        try await assertHighlights(sql, language: .sql, expected: [
            ("SeLeCt", EditorTheme.keyword), ("\"🦊\"\"名\"", EditorTheme.key),
            ("'can''t -- text'", EditorTheme.string), ("1.45E-7", EditorTheme.number), ("整数from", EditorTheme.ink),
            ("ordering", EditorTheme.ink), ("FROM", EditorTheme.keyword), ("things", EditorTheme.ink),
            ("/* insert\n here */", EditorTheme.comment), ("WHERE", EditorTheme.keyword),
            ("NULL", EditorTheme.keyword), ("-- condition", EditorTheme.comment)
        ])
    }

    @MainActor
    func testMarkdownPreservesCodeFencesAndUsesSourceOnlyLinks() async throws {
        let md = "# Folivyn 🦊\r\n> quote\n- [local](docs/sample(a).md)\n" +
            "1. \u{60}\u{60}one \u{60} tick\u{60}\u{60}\n~~~swift\n# code\n~~\n# still code\r~~~\r" +
            "## Heading\n<!-- inline\ncomment --> and \\[literal\\](plain)\n#no-heading"
        try await assertHighlights(md, language: .markdown, expected: [
            ("# Folivyn 🦊", EditorTheme.keyword), (">", EditorTheme.comment), ("quote", EditorTheme.ink),
            ("-", EditorTheme.variable), ("docs/sample(a).md", EditorTheme.key),
            ("1.", EditorTheme.variable), ("one \u{60} tick", EditorTheme.string),
            ("~~~swift", EditorTheme.string), ("# code", EditorTheme.string), ("# still code", EditorTheme.string),
            ("## Heading", EditorTheme.keyword), ("<!-- inline\ncomment -->", EditorTheme.comment),
            ("plain", EditorTheme.ink), ("#no-heading", EditorTheme.ink)
        ])
    }

    @MainActor
    func testHTMLAndXMLColorSourceWithoutTreatingEmbeddedTextAsTags() async throws {
        let html = "<!doctype html>\n<!-- <ignored> -->\n<main data-id='中文 🦊 >' hidden>" +
            "Hi &amp; 3 < 4</main><script>var title = '<inside>';</ScRiPt><footer id=tail />"
        try await assertHighlights(html, language: .html, expected: [
            ("<!doctype html>", EditorTheme.keyword), ("<ignored>", EditorTheme.comment),
            ("main", EditorTheme.keyword), ("data-id", EditorTheme.key), ("'中文 🦊 >'", EditorTheme.string),
            ("hidden", EditorTheme.key), ("Hi", EditorTheme.ink), ("&amp;", EditorTheme.variable),
            ("<inside>", EditorTheme.ink), ("ScRiPt", EditorTheme.keyword), ("footer", EditorTheme.keyword), ("tail", EditorTheme.string)
        ])
        let xml = "<?xml version='1.0'?>\r\n<ns:根 ns:data=\"a > 🦊\">\n<![CDATA[<child/>]]>&#42;</ns:根>"
        try await assertHighlights(xml, language: .xml, expected: [
            ("<?xml version='1.0'?>", EditorTheme.keyword), ("ns:根", EditorTheme.keyword), ("ns:data", EditorTheme.key),
            ("\"a > 🦊\"", EditorTheme.string), ("<![CDATA[<child/>]]>", EditorTheme.string), ("&#42;", EditorTheme.variable)
        ])
    }

    @MainActor
    func testCSSUsesDeclarationContextForIdentifiersAndColors() async throws {
        let css = "/* heading */\n@media (min-width: 480px) {\n" +
            ".card, #panel { color: #ffaa00; --gap: 1.5rem; margin: var(--gap) !important;\n" +
            "  content: 'not /* a comment */ 🦊'; opacity: .75; }\n}"
        try await assertHighlights(css, language: .css, expected: [
            ("/* heading */", EditorTheme.comment), ("@media", EditorTheme.keyword), ("480px", EditorTheme.number),
            (".card", EditorTheme.variable), ("#panel", EditorTheme.variable), ("color", EditorTheme.key),
            ("#ffaa00", EditorTheme.number), ("--gap", EditorTheme.variable), ("1.5rem", EditorTheme.number),
            ("var", EditorTheme.keyword), ("!important", EditorTheme.keyword), ("'not /* a comment */ 🦊'", EditorTheme.string),
            ("opacity", EditorTheme.key), (".75", EditorTheme.number)
        ])
    }

    @MainActor
    func testNewLanguageRequestsPreserveActiveMarkedTextAndCancelQueuedColors() async throws {
        _ = NSApplication.shared
        for language in [SyntaxLanguage.swift, .c, .cpp, .go, .rust, .yaml, .toml, .sql,
                         .markdown, .html, .xml, .css] {
            let view = NSTextView(usingTextLayoutManager: true)
            view.string = "return \"value\""
            let highlighter = SyntaxHighlighter()
            highlighter.highlight(textView: view, fileURL: nil, override: language)
            view.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: NSRange(location: 0, length: 0))
            let source = Array(view.string.utf16)
            let selected = view.selectedRange(), marked = view.markedRange()
            view.textStorage?.addAttribute(.foregroundColor, value: NSColor.systemRed,
                range: NSRange(location: 0, length: source.count))
            highlighter.highlight(textView: view, fileURL: nil, override: language)
            try await Task.sleep(for: .milliseconds(230))
            XCTAssertTrue(view.hasMarkedText(), "\(language)")
            XCTAssertEqual(view.markedRange(), marked, "\(language)")
            XCTAssertEqual(view.selectedRange(), selected, "\(language)")
            XCTAssertEqual(Array(view.string.utf16), source, "\(language)")
            XCTAssertEqual(color(in: view, at: source.count - 1), .systemRed, "\(language)")
            highlighter.cancel()
            view.unmarkText()
        }
    }

    @MainActor
    private func assertHighlights(_ source: String, language: SyntaxLanguage,
                                  expected: [(String, NSColor)], file: StaticString = #filePath,
                                  line: UInt = #line) async throws {
        try await assertHighlights(source, language: language,
                                   expected: expected.map { ($0.0, $0.1, $0.0.utf16.count) }, file: file, line: line)
    }

    @MainActor
    private func assertHighlights(_ source: String, language: SyntaxLanguage,
                                  expected: [(String, NSColor, Int)], file: StaticString = #filePath,
                                  line: UInt = #line) async throws {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        let delegate = HighlightUndoDelegate()
        view.delegate = delegate
        view.allowsUndo = true
        view.string = source + "\n"
        // An actual prior text edit must survive styling as the sole undo item.
        delegate.stack.beginUndoGrouping()
        view.insertText("", replacementRange: NSRange(location: source.utf16.count, length: 1))
        delegate.stack.endUndoGrouping()
        view.breakUndoCoalescing()
        XCTAssertTrue(delegate.stack.canUndo, file: file, line: line)
        let selection = NSRange(location: 0, length: min(3, source.utf16.count))
        view.setSelectedRange(selection)
        view.textStorage?.addAttribute(.foregroundColor, value: NSColor.systemRed,
                                      range: NSRange(location: 0, length: source.utf16.count))
        let highlighter = SyntaxHighlighter()
        defer { highlighter.cancel(); view.delegate = nil }
        highlighter.highlight(textView: view, fileURL: nil, override: language)
        XCTAssertFalse(highlighter.isLimited, file: file, line: line)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while color(in: view, at: 0) == .systemRed {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for \(language) colors", file: file, line: line)
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        for (needle, expectedColor, length) in expected {
            let range = (source as NSString).range(of: needle)
            guard range.location != NSNotFound else {
                XCTFail("Fixture lacks \(needle)", file: file, line: line); continue
            }
            for offset in range.location..<(range.location + min(length, range.length)) {
                XCTAssertEqual(color(in: view, at: offset), expectedColor,
                               "\(language) \(needle) at UTF-16 offset \(offset)", file: file, line: line)
            }
        }
        XCTAssertEqual(Array(view.string.utf16), Array(source.utf16), file: file, line: line)
        XCTAssertEqual(view.selectedRange(), selection, file: file, line: line)
        XCTAssertTrue(delegate.stack.canUndo, file: file, line: line)
        delegate.stack.undo()
        XCTAssertEqual(Array(view.string.utf16), Array((source + "\n").utf16), file: file, line: line)
        XCTAssertFalse(delegate.stack.canUndo, "Styling must not add undo entries", file: file, line: line)
        delegate.stack.redo()
        XCTAssertEqual(Array(view.string.utf16), Array(source.utf16), file: file, line: line)
    }

    @MainActor
    private func color(in view: NSTextView, at location: Int) -> NSColor? {
        view.textStorage?.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor
    }
}

@MainActor
private final class HighlightUndoDelegate: NSObject, NSTextViewDelegate {
    let stack = UndoManager()
    override init() {
        super.init()
        stack.groupsByEvent = false
    }
    func undoManager(for view: NSTextView) -> UndoManager? { stack }
}
