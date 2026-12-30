import AppKit

@MainActor
enum TextReadingPosition {
    /// Rewrapping can move the current line out of view. Follow a visible
    /// caret or, when reading away from it, keep the middle of the page in view.
    static func offset(in view: NSTextView) -> Int? {
        guard let length = view.textStorage?.length, length > 0 else { return nil }
        let rect = view.visibleRect.intersection(view.bounds)
        guard !rect.isEmpty else { return nil }
        // TextKit can report a whole wrapped paragraph in its viewport range.
        // Verify the insertion point itself, which may be many screens away.
        let offset = view.selectedRange().location
        if let window = view.window, (0...length).contains(offset) {
            let caret = view.firstRect(forCharacterRange: NSRange(location: offset, length: 0), actualRange: nil)
            if caret.height > 0 {
                let local = view.convert(window.convertFromScreen(caret), from: nil)
                if rect.intersects(local.insetBy(dx: -0.5, dy: 0)) { return offset }
            }
        }
        // A single unwrapped row can leave the entire middle of the view
        // blank. In that case the scroll view's own center is the anchor.
        guard !view.isHorizontallyResizable else { return nil }
        let middle = view.characterIndexForInsertion(at: NSPoint(x: rect.midX, y: rect.midY))
        return (0...length).contains(middle) ? middle : nil
    }
}
