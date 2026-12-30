import Foundation
import EditorCore
import EditorUI

/// A point in the source, independent of soft wrapping. Avoid a whole-string
/// bridge (or a long Unicode segmentation pass) on every selection change.
struct CaretLocation: Equatable {
    static let characterLimit = 4_096
    let line: Int
    let column: Int
    let selection: Int
    let usesUTF16: Bool

    init?(source: NSString, index: TextLineIndex, range: NSRange) {
        guard source.length == index.utf16Count,
              let line = index.lineNumber(atUTF16Offset: range.location),
              let start = index.insertionRange(forLine: line)?.location,
              range.length >= 0, range.length <= source.length - range.location else { return nil }
        self.line = line
        let prefixLength = range.location - start
        usesUTF16 = prefixLength + range.length > Self.characterLimit
        if usesUTF16 {
            column = prefixLength + 1
            selection = range.length
        } else {
            column = 1 + source.substring(with: NSRange(location: start, length: prefixLength)).count
            selection = range.length == 0 ? 0 : source.substring(with: range).count
        }
    }

    var label: String {
        var label = L10n.format(.caretPosition, line, column)
        if selection > 0 { label += "  ·  " + L10n.format(.selectionSize, selection) }
        return usesUTF16 ? L10n.format(.codeUnitCount, label) : label
    }
}
