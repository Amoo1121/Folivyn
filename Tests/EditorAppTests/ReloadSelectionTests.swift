import EditorCore
import Foundation
import XCTest
@testable import EditorApp

final class ReloadSelectionTests: XCTestCase {
    private func map(_ range: NSRange, from before: String, to after: String) -> NSRange {
        let placement = ReloadSelection(from: before, index: nil, to: after)
        return placement.map(range, from: before as NSString, to: after as NSString)
    }

    func testBothEndpointsFollowCharacterColumnsAcrossMixedLineEndings() {
        let before = "old\n🦊ab\r\ne\u{301}x\u{2029}last"
        let after = "long title\r\n中cd\u{2028}👩🏻‍💻x\rlast"
        let selected = (before as NSString).range(of: "ab\r\ne\u{301}")
        let expected = (after as NSString).range(of: "cd\u{2028}👩🏻‍💻")
        XCTAssertEqual(map(selected, from: before, to: after), expected)
        XCTAssertEqual(map(expected, from: after, to: before), selected)
    }

    func testShorterLinesClampBeforeNewlineAndRemovedLinesClampToEOF() {
        let before = "one\nsecond\nlast"
        let after = "a longer title\r\n🙂\r\n"
        let range = (before as NSString).range(of: "ond\nlast")
        XCTAssertEqual(map(range, from: before, to: after),
                       NSRange(location: after.utf16.count - 2, length: 2))
        XCTAssertEqual(map(range, from: before, to: "🍎"), NSRange(location: 2, length: 0))
        XCTAssertEqual(map(range, from: before, to: ""), NSRange(location: 0, length: 0))
        XCTAssertEqual(map(NSRange(location: 1, length: 0), from: "\n", to: "abc\r\n"),
                       NSRange(location: 5, length: 0))
    }

    func testOverlongColumnsSnapBackToWholeCharactersWithoutReversingSelection() {
        let long = String(repeating: "a", count: CaretLocation.characterLimit)
        let before = long + "abcdef"
        for replacement in ["👩🏻‍💻", "e\u{301}", "🦊", "\r\n"] {
            let after = long + replacement + "!"
            let point = NSRange(location: long.utf16.count + 1, length: 0)
            XCTAssertEqual(map(point, from: before, to: after), NSRange(location: long.utf16.count, length: 0))
        }
        let doubleWidth = String(repeating: "🦊", count: CaretLocation.characterLimit)
        let selected = NSRange(location: 3_500, length: 1_500)
        XCTAssertEqual(map(selected, from: before + long, to: doubleWidth),
                       NSRange(location: CaretLocation.characterLimit, length: 5_000 - CaretLocation.characterLimit))
    }

    func testBeyondTheLineBudgetStillClampsToWholeCharacters() {
        let before = String(repeating: "\n", count: 1_000_001)
        let point = NSRange(location: 1, length: 0)
        let placement = ReloadSelection(from: before, index: nil, to: "🦊")
        let start = NSRange(location: 0, length: 0)
        XCTAssertEqual(placement.map(point, from: before as NSString, to: "🦊"), start)
        XCTAssertEqual(placement.map(point, from: before as NSString, to: "\r\n"), start)
        XCTAssertEqual(placement.map(NSRange(location: 99, length: 0), from: before as NSString, to: "a"),
                       NSRange(location: 1, length: 0))
    }
}
