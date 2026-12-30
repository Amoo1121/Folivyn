import AppKit
import EditorUI

/// A common paper surface for the data inspectors. Keep the actual rows
/// native so selection, accessibility, disclosure and reuse stay with AppKit.
@MainActor
final class StructuredPane: NSView {
    var didLayout: (() -> Void)?

    override func layout() {
        super.layout()
        didLayout?()
    }

    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.paper.setFill()
        bounds.fill()
    }
}

@MainActor
final class StructureRow: NSTableRowView {
    private var striped = false

    static func make(in table: NSTableView, row: Int) -> StructureRow {
        let identifier = NSUserInterfaceItemIdentifier("data-row")
        let view = table.makeView(withIdentifier: identifier, owner: table) as? StructureRow ?? StructureRow()
        view.identifier = identifier
        view.striped = !row.isMultiple(of: 2)
        view.needsDisplay = true
        return view
    }

    override func drawBackground(in dirtyRect: NSRect) {
        (striped ? EditorTheme.stripe : EditorTheme.paper).setFill()
        bounds.fill()
        #if FOLIVYN_WINDOW_CHECKS
        WindowChecks.active?.didDrawData(self, in: dirtyRect)
        #endif
    }

    override func drawSelection(in dirtyRect: NSRect) {
        EditorTheme.selection.setFill()
        bounds.fill()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

@MainActor
final class StructureDivider: NSView {
    override func draw(_ dirtyRect: NSRect) {
        EditorTheme.fineRule.setFill()
        bounds.fill()
    }
}
