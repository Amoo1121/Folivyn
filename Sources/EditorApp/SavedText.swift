import AppKit

/// Compare the live TextKit storage to the last saved text, including changes
/// inside an unfinished editing group. No notification or cached flag is
/// trusted for close, save, recovery, or reload decisions.
@MainActor
struct SavedText {
    private let baseline: NSString

    init(_ text: String) {
        // With optimization the direct bridge from NSTextView.string back to
        // NSString can give us the live mutable backing store. Take an immutable
        // snapshot before the user can edit during a confirmation or reload.
        let bridged = text as NSString
        baseline = bridged.copy() as? NSString ?? NSString(string: text)
    }

    var string: String { baseline as String }

    func matches(_ storage: NSTextStorage) -> Bool {
        let length = baseline.length
        guard storage.length == length else { return false }
        guard length > 0 else { return true }

        // Swift String equality treats canonically equivalent spellings as
        // equal. Compare exact units, with at most 32 KiB of scratch space.
        let current = storage.mutableString
        let blockSize = min(length, 8_192)
        return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: blockSize * 2) { buffer in
            let left = buffer.baseAddress!
            let right = left.advanced(by: blockSize)
            for start in stride(from: 0, to: length, by: blockSize) {
                let range = NSRange(location: start, length: min(blockSize, length - start))
                current.getCharacters(left, range: range)
                baseline.getCharacters(right, range: range)
                if memcmp(left, right, range.length * MemoryLayout<UInt16>.stride) != 0 { return false }
            }
            return true
        }
    }
}
