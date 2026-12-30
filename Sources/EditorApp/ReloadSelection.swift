import Foundation
import EditorCore

/// Build line indexes with the disk read, then map the latest selection on
/// the main actor. Keep the old scroll origin independent of the caret.
struct ReloadSelection: Sendable {
    private let before: TextLineIndex?
    let after: TextLineIndex?

    init(from source: String, index: TextLineIndex?, to destination: String) {
        after = try? TextLineIndex.navigation(destination)
        before = after == nil ? nil : index ?? (try? TextLineIndex.navigation(source))
    }

    func map(_ selection: NSRange, from source: NSString, to destination: NSString) -> NSRange {
        func location(_ offset: Int) -> Int {
            guard let before, let after, source.length == before.utf16Count,
                  destination.length == after.utf16Count,
                  let line = before.lineNumber(atUTF16Offset: offset),
                  let old = before.range(forLine: line) else {
                return min(max(0, offset), destination.length)
            }
            guard let new = after.range(forLine: line) else { return destination.length }
            let prefix = min(offset - old.location, old.length)
            guard prefix > 0, new.length > 0 else { return new.location }

            // Match the status bar's character columns on ordinary lines.
            // Keep both substrings bounded even for a multi-MiB paragraph.
            let limit = CaretLocation.characterLimit
            if prefix <= limit {
                let column = source.substring(with: NSRange(location: old.location, length: prefix)).count
                let target = destination.substring(with: NSRange(location: new.location, length: min(limit, new.length)))
                if let end = target.index(target.startIndex, offsetBy: column, limitedBy: target.endIndex) {
                    return new.location + target[..<end].utf16.count
                }
                return new.location + min(limit, new.length)
            }
            return new.location + min(prefix, new.length)
        }

        // A raw offset in the fallback path can land inside an emoji, a
        // combining sequence or CRLF. Never put the next edit in that gap.
        func boundary(_ offset: Int) -> Int {
            let value = location(offset)
            guard value > 0, value < destination.length else { return value }
            if destination.character(at: value) == 10 && destination.character(at: value - 1) == 13 {
                return value - 1
            }
            return destination.rangeOfComposedCharacterSequence(at: value).location
        }

        let start = boundary(selection.location)
        let end = selection.length == 0 ? start : boundary(NSMaxRange(selection))
        return NSRange(location: start, length: max(0, end - start))
    }
}
