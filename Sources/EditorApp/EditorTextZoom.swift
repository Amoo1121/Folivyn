import AppKit
import EditorUI

/// The scale belongs to the visible text scroll view. Changing it never
/// rewrites text attributes, registers undo or affects the other tabs.
@MainActor
final class EditorTextZoom: NSObject, NSMenuItemValidation {
    enum Action: Int { case larger, smaller, reset }

    private static let levels: [CGFloat] = [0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]
    private weak var documents: DocumentTabs?
    let menu = NSMenu(title: L10n.text(.viewMenu))

    init(documents: DocumentTabs) {
        self.documents = documents
        super.init()
        func add(_ action: Action, _ title: L10n.Key, _ key: String, hidden: Bool = false) {
            let item = menu.addItem(withTitle: L10n.text(title), action: #selector(change(_:)), keyEquivalent: key)
            item.target = self
            item.tag = action.rawValue
            item.isHidden = hidden
            item.allowsKeyEquivalentWhenHidden = hidden
        }
        add(.larger, .zoomIn, "+")
        add(.larger, .zoomIn, "=", hidden: true)
        add(.smaller, .zoomOut, "-")
        add(.reset, .actualSize, "0")
    }

    private func nextLevel(_ action: Action, from current: CGFloat) -> CGFloat? {
        switch action {
        case .larger: return Self.levels.first { $0 > current + 0.001 }
        case .smaller: return Self.levels.last { $0 < current - 0.001 }
        case .reset: return abs(current - 1) > 0.001 ? 1 : nil
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.menu === menu, let action = Action(rawValue: item.tag),
              let scale = documents?.visibleSourceForViewMenu?.enclosingScrollView?.magnification else { return false }
        return nextLevel(action, from: scale) != nil
    }

    @objc private func change(_ item: NSMenuItem) {
        guard item.menu === menu, let action = Action(rawValue: item.tag) else { return }
        apply(action)
    }

    @discardableResult
    func apply(_ action: Action) -> Bool {
        guard let textView = documents?.visibleSourceForViewMenu, let scroll = textView.enclosingScrollView,
              let level = nextLevel(action, from: scroll.magnification) else { return false }
        let anchor = TextReadingPosition.offset(in: textView)
        let bounds = scroll.contentView.bounds
        // The clip view already sizes its text document when it scales. A
        // second proportional resize from the mask can double the width.
        textView.autoresizingMask.remove(.width)
        let x = textView.isHorizontallyResizable ? bounds.midX : bounds.minX
        scroll.setMagnification(level, centeredAt: NSPoint(x: x, y: bounds.midY))
        if scroll.hasVerticalRuler {
            (scroll.verticalRulerView as? LineNumberRuler)?.updateScale(level)
        } else {
            // A read-only preview has no ruler to trigger another layout.
            textView.setFrameSize(NSSize(width: scroll.contentView.bounds.width, height: textView.frame.height))
        }
        if let anchor { textView.scrollRangeToVisible(NSRange(location: anchor, length: 0)) }
        return true
    }
}

extension DocumentTabs {
    var visibleSourceForViewMenu: FoldingTextView? {
        guard canNavigate(), let session = current,
              !session.lineEditPending, !session.textView.hasMarkedText(),
              let presentation = session.presentation else { return nil }
        if let preview = presentation.preview { return preview.state == .ready ? preview.textView : nil }
        if presentation.showsStructure && presentation.kind == .csv { return nil }
        return session.textView
    }
}
