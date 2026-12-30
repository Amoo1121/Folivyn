#if FOLIVYN_WINDOW_CHECKS
import AppKit

/// A real, local AppKit drag source for the diagnostic window. The normal
/// window, text view and document open queue handle the destination.
@MainActor
final class SampleDragSource: NSView, NSDraggingSource {
    private var files: [URL] = []

    static func install(in content: NSView, directory: URL) {
        for (index, names) in [["sample.py"], ["sample.csv", "sample.json"]].enumerated() {
            let source = SampleDragSource(frame: NSRect(x: 78 + index * 255, y: 38, width: 243, height: 38))
            source.files = names.map { directory.appendingPathComponent($0) }
            source.setAccessibilityElement(true)
            source.setAccessibilityRole(.group)
            source.setAccessibilityLabel("Drag " + names.joined(separator: " and "))
            content.addSubview(source)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let label = "Drag " + files.map(\.lastPathComponent).joined(separator: " + ")
        label.draw(at: NSPoint(x: 14, y: 10), withAttributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14, weight: .medium)
        ])
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        let items = files.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            item.setDraggingFrame(NSRect(x: 16 + 24 * index, y: 6, width: 26, height: 26),
                                  contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        print("DROP \(files.count) \(operation == .copy ? "copied" : "cancelled")")
        fflush(stdout)
    }
}
#endif
