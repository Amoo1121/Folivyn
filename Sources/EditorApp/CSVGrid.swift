import AppKit
import EditorUI

/// Native row selection plus one explicit editing column. Tab continues to
/// traverse controls, and AppKit still handles row navigation and shortcuts.
@MainActor
final class CSVGrid: NSTableView {
    var moveColumn: ((Int) -> Bool)?
    var editCell: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty {
            switch event.keyCode {
            case 123, 124:
                if moveColumn?(event.keyCode == 123 ? -1 : 1) == true { return }
            case 36, 76:
                if editCell?() == true { return }
            default: break
            }
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class CSVValueCell: NSTableCellView {
    var active = false {
        didSet { if oldValue != active { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if active {
            let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2)
            edge.lineWidth = 1.5
            EditorTheme.accent.setStroke()
            edge.stroke()
        }
    }
}
