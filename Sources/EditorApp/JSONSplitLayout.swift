import AppKit

/// Keep the source and inspector usable even while a divider is being dragged.
/// Reuse the last split when Source is toggled off and back on for this tab.
@MainActor
final class JSONSplitLayout: NSObject, NSSplitViewDelegate {
    private var fraction: CGFloat = 0.53

    func remember(_ split: NSSplitView?) {
        guard let split, let first = split.arrangedSubviews.first, split.bounds.width > 0 else { return }
        fraction = min(0.9, max(0.1, first.frame.width / split.bounds.width))
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposed, min(280, splitView.bounds.width / 2))
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(proposed, max(splitView.bounds.width / 2, splitView.bounds.width - 277))
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        let panes = splitView.arrangedSubviews
        let size = splitView.bounds.size
        guard panes.count == 2, size.width > 0 else { return }
        let divider = splitView.dividerThickness
        // During initial installation the source can still have its unsplit
        // frame. Only trust a width from an already laid out pair.
        if oldSize.width >= 560,
           abs(panes[0].frame.width + divider + panes[1].frame.width - oldSize.width) <= 1 {
            fraction = panes[0].frame.width / oldSize.width
        }
        let left = max(min(280, size.width / 2), min((size.width * fraction).rounded(),
                                                      max(size.width / 2, size.width - 277)))
        panes[0].frame = NSRect(x: 0, y: 0, width: left, height: size.height)
        panes[1].frame = NSRect(x: left + divider, y: 0,
                                width: max(0, size.width - left - divider), height: size.height)
    }
}
