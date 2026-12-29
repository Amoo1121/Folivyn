import XCTest
@testable import EditorUI

final class SourceScannerTests: XCTestCase {
    func testIncompleteInputsStopAtEOFAndKeepUnicodeBoundaries() {
        let labels: [(SyntaxLanguage, String, SyntaxToken.Kind)] = [
            (.yaml, "\"unterminated 中文 🦊", .string),
            (.toml, "'''multi\n# literal", .string),
            (.sql, "/* 'unfinished 🦊", .comment),
            (.markdown, String(repeating: "~", count: 180_000), .string),
            (.html, "<!-- " + String(repeating: "🦊", count: 24_000), .comment),
            (.xml, "<![CDATA[hello\n<child>", .string),
            (.css, "/*\nbody { color: #abcdef; }", .comment)
        ]
        for (language, text, kind) in labels {
            let tokens = SyntaxScanner.tokens(in: text, language: language)
            XCTAssertEqual(tokens, [SyntaxToken(start: 0, length: text.utf16.count, kind: kind)], language.rawValue)
        }
    }

    func testGeneratedPartialMarkupHasOrderedNonOverlappingScalarRanges() {
        let parts = ["🦊", "é", "e\u{301}", "中文", "\n", "\r\n", "\t", " ", "0", ".5e-2", ":", "=",
                     "1_000", "a", "SELECT", "false", "<", ">", "<!--", "-->", "<!", "&", "#", "/*",
                     "*/", ")", "](", "{}", "[", "]]", "\\", ".", "-", "@", "\u{60}", "~", "'", "\"", "👩🏽‍💻"]
        var state: UInt64 = 910_752
        var sources = [String]()
        for _ in 0..<60 {
            var text = ""
            for _ in 0..<100 {
                state = state &* 1_664_525 &+ 1_013_904_223
                text += parts[Int(state % UInt64(parts.count))]
            }
            sources.append(text)
        }
        for language in SyntaxLanguage.allCases {
            for text in sources {
                let units = Array(text.utf16)
                let spans = SyntaxScanner.tokens(in: text, language: language)
                var previousEnd = 0
                for span in spans {
                    let end = span.start + span.length
                    guard span.length > 0, span.start >= previousEnd, end <= units.count,
                          !(0xDC00...0xDFFF).contains(units[span.start]),
                          end == units.count || !(0xDC00...0xDFFF).contains(units[end]) else {
                        return XCTFail("Invalid span \(span) for \(language) after \(previousEnd) in \(text.debugDescription)")
                    }
                    previousEnd = end
                }
            }
        }
    }

    func testCancelledWorkerCannotProducePartialResults() async {
        for language in SyntaxLanguage.allCases {
            let worker = Task.detached {
                while !Task.isCancelled { await Task.yield() }
                return SyntaxScanner.tokens(in: "true 42 <!----> # key: 123", language: language)
            }
            worker.cancel()
            let result = await worker.value
            XCTAssertTrue(result.isEmpty, language.rawValue)
        }
    }
}
