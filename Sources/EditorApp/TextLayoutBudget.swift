import Foundation

/// Keep unusually wide paragraphs out of the wrapped TextKit 2 viewport.
/// Counts UTF-16 units, the coordinate system used by NSTextStorage.
enum TextLayoutBudget: Equatable {
    case wrapped, horizontal, preview

    static let wrapLimit = 200 * 1_024
    static let editLimit = 2 * 1_048_576

    static func layout(for text: String) -> Self {
        guard text.utf16.count > wrapLimit else { return .wrapped }
        return classify(text, left: 0, right: 0)
    }

    /// Inspect only the paragraphs meeting the edited range. A short paste
    /// can join two long lines, and a large paste can be many short lines.
    static func change(in source: NSString, range: NSRange, replacement: String) -> Self {
        guard range.location >= 0, range.length >= 0, range.location <= source.length,
              range.length <= source.length - range.location else { return .preview }
        guard source.length - range.length + replacement.utf16.count > wrapLimit else { return .wrapped }
        var start = 0, contentsEnd = 0, end = 0
        source.getParagraphStart(&start, end: nil, contentsEnd: &contentsEnd,
                                 for: NSRange(location: range.location, length: 0))
        let offset = NSMaxRange(range)
        source.getParagraphStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: offset, length: 0))
        // Inserting between CR and LF leaves the CR as a paragraph break.
        let left = range.location > contentsEnd ? 0 : range.location - start
        let right = max(0, end - offset)
        if left + right + replacement.utf16.count <= wrapLimit { return .wrapped }
        return classify(replacement, left: left, right: right)
    }

    private static func classify(_ text: String, left: Int, right: Int) -> Self {
        var longest = left
        var length = left
        for unit in text.utf16 {
            if unit == 10 || unit == 13 || unit == 0x2029 {
                longest = max(longest, length)
                length = 0
            } else {
                length += 1
                if length > editLimit { return .preview }
            }
        }
        longest = max(longest, length + right)
        if longest > editLimit { return .preview }
        return longest > wrapLimit ? .horizontal : .wrapped
    }
}
