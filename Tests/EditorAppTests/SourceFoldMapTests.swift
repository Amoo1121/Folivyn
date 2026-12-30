import XCTest
@testable import EditorUI

final class SourceFoldMapTests: XCTestCase {
    func testJSONUsesWholeParagraphsInUTF16() throws {
        for separator in ["\r\n", "\r", "\n"] {
            let lines = ["{", "  \"🎨\": [", "    {", "      \"字\": \"}\\\"[\"", "    },", "    1", "  ]", "}"]
            let text = lines.joined(separator: separator)
            let map = try XCTUnwrap(SourceFoldMap.scan(text, language: .json))
            XCTAssertEqual(map.headers, [0, 1, 2])
            XCTAssertEqual(map.headers.map { map.lines[$0].level }, [0, 1, 2])
            XCTAssertEqual(map.lines[3].parent, 2)
            XCTAssertEqual(map.lines[4].parent, 1)
            XCTAssertEqual(map.line(atOffset: text.utf16.count), 7)
            XCTAssertNil(map.line(atOffset: -1))
            let body = try XCTUnwrap(map.body(of: 2))
            XCTAssertEqual((text as NSString).substring(with: NSRange(body)), lines[3] + separator)
            XCTAssertEqual(map.line(atOffset: body.lowerBound - 1), 2)
            XCTAssertEqual(map.line(atOffset: body.upperBound), 4)
        }
    }

    func testClosingLineCanStartAnotherGroup() throws {
        let text = "[{\n  \"a\": true\n}, {\n  \"b\": true\n}]\n"
        let map = try XCTUnwrap(SourceFoldMap.scan(text, language: .json))
        XCTAssertEqual(map.headers, [0, 2])
        XCTAssertEqual(map.lines[0].lastChild, 3)
        XCTAssertEqual(map.lines[2].lastChild, 3)
        XCTAssertEqual(map.lines.last?.start, text.utf16.count)
    }

    func testJSONCCommentsEscapesAndTruncatedPreview() throws {
        let text = #"""
        { // ]
          /* [
          } */ "items": [
            "https://example.test/\\", "/*"
          ], "rest": {
            "part": 1
        """#
        let map = try XCTUnwrap(SourceFoldMap.scan(text, language: .jsonWithComments))
        XCTAssertEqual(map.headers, [2])
        XCTAssertEqual(map.lines[2].lastChild, 3)
        XCTAssertNil(SourceFoldMap.scan(text, language: .json))
    }

    func testYAMLMapsListsAnchorsCommentsAndDocuments() throws {
        let text = """
        root: &values # structure
          'a: #''b':
            - host: https://example.test/#frag
              tags:
                - one
                - two
            - host: other
          enabled: true

        # different document
        ---
        samples:
        - id: 1
          label: "test:"
        - id: 2
        after: true
        """
        let map = try XCTUnwrap(SourceFoldMap.scan(text, language: .yaml))
        XCTAssertEqual(map.headers, [0, 1, 2, 3, 11, 12])
        XCTAssertEqual(map.headers.compactMap { map.lines[$0].lastChild }, [7, 6, 5, 5, 14, 13])
        XCTAssertEqual(map.headers.map { map.lines[$0].level }, [1, 2, 3, 4, 1, 2])
        XCTAssertNil(map.lines[8].parent)
        XCTAssertNil(map.lines[15].parent)
    }

    func testYAMLScalarContentIsOpaqueEvenWhenItLooksLikeAnotherMap() throws {
        let text = """
        description: !str |2-
          deploy:
            - item:
              # still content
        tasks:
          - >+
            first:
              text
          - done
        prose: "words:
          key:
            part"
        data: [
          {host: "ok"},
          {host: "next"}
        ]
        next:
          leaf: true
        """
        let map = try XCTUnwrap(SourceFoldMap.scan(text, language: .yaml))
        XCTAssertEqual(map.headers, [0, 4, 5, 16])
        XCTAssertEqual(map.headers.compactMap { map.lines[$0].lastChild }, [3, 8, 7, 17])
        XCTAssertEqual(map.body(of: 16)?.upperBound, text.utf16.count)
    }

    func testYAMLBlockScalarInSequenceDoesNotSwallowTheNextMappingKey() throws {
        let text = """
        steps:
          - run: |-
              echo:
                - literal
            env:
              DEBUG: true
            metadata:
              mode: debug
          -   run: !tag >
                hello
              env:
                LOG: warn
          - |
            text:
              literal
        done: true
        """
        let map = try XCTUnwrap(SourceFoldMap.scan(text, language: .yaml))
        XCTAssertEqual(map.headers, [0, 1, 4, 6, 8, 10, 12])
        XCTAssertEqual(map.headers.compactMap { map.lines[$0].lastChild }, [14, 7, 5, 7, 11, 11, 14])
        XCTAssertEqual(map.lines[4].parent, 1)
        XCTAssertEqual(map.lines[10].parent, 8)
        XCTAssertNil(map.lines[15].parent)
    }

    func testPlainTextInvalidDelimitersAndBudgetsFailOpen() {
        for text in ["", "{}", "[\n]", "{\n]\n}", "[\n\"unfinished\n]", "[\u{2028}\n1\n]"] {
            XCTAssertNil(SourceFoldMap.scan(text, language: .json))
        }
        XCTAssertNil(SourceFoldMap.scan("[\n1\n]", language: .plainText))
        XCTAssertNil(SourceFoldMap.scan(String(repeating: "[", count: 129) + "\n1\n]", language: .json))
        XCTAssertNil(SourceFoldMap.scan("key:\n  next\n" + String(repeating: "\n", count: 50_000), language: .yaml))
        XCTAssertNil(SourceFoldMap.scan("key:\n  " + String(repeating: "x", count: 1 << 20), language: .yaml))
    }
}
