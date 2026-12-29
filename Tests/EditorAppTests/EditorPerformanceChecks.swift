#if FOLIVYN_BENCHMARKS
import AppKit
import EditorCore
import XCTest
@testable import EditorApp

/// Opt-in, Release-only diagnostics. These are timings of specific work on the
/// main actor, not external observations of a visible window or user input.
@MainActor
final class EditorPerformanceChecks: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["FOLIVYN_BENCHMARK_FIXTURES"])
        return URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(name)
    }

    private func sample(_ name: String, count: Int = 30, _ body: (Int) throws -> Void) rethrows {
        var durations: [Double] = []
        for index in 0..<count {
            try autoreleasepool {
                let start = DispatchTime.now().uptimeNanoseconds
                try body(index)
                durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
        }
        durations.sort()
        func value(_ percentile: Double) -> String {
            let index = Int(ceil(percentile * Double(count))) - 1
            return String(format: "%.3f", durations[index])
        }
        print("BENCH \(name) n=\(count) ms p50=\(value(0.5)) p95=\(value(0.95)) max=\(value(1))")
    }

    func testLargeSource() async throws {
        _ = NSApplication.shared
        let url = try fixture("ordinary-10m.py")
        let file = try DocumentFile.read(url)
        XCTAssertEqual(file.diskSnapshot.byteCount, 10 * 1_024 * 1_024)
        let session = EditorSession(file: file)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            session.lineRuler.invalidate()
            session.decorations?.invalidate()
            session.syntax.cancel()
            window.close()
        }
        let tabs = NSTabView()
        window.contentView = tabs
        tabs.addTabViewItem(session.item)
        window.makeFirstResponder(session.textView)
        tabs.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(tabs.bitmapImageRepForCachingDisplay(in: tabs.bounds))
        tabs.cacheDisplay(in: tabs.bounds, to: bitmap)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(session.lineRuler.currentIndex?.lineCount, 104_858)
        // Model a window update and recovery scheduling, which both consult
        // the same clean state. Count every synchronous read made by an edit.
        var checks = 0
        var dirtyReads = 0
        func check() {
            checks += 1
            if session.dirty { dirtyReads += 1 }
        }
        sample("clean-dirty-query") { _ in check() }
        XCTAssertEqual(dirtyReads, 0)
        sample("gutter-viewport") { _ in XCTAssertFalse(session.lineRuler.visibleLabels().isEmpty) }
        let view = session.textView
        let last = file.text.utf16.count - 1
        sample("replace-last-and-check") { index in
            session.undoStack.beginUndoGrouping()
            view.insertText(index.isMultiple(of: 2) ? "0" : "1",
                            replacementRange: NSRange(location: last, length: 1))
            session.undoStack.endUndoGrouping()
            check()
        }
        XCTAssertEqual(dirtyReads, 30)
        session.reload(file)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        XCTAssertFalse(session.dirty)
        dirtyReads = 0
        session.changed = { check(); check(); check() }
        session.recoveryChanged = { check() }
        defer {
            session.changed = nil
            session.recoveryChanged = nil
        }
        sample("large-insert") { _ in
            session.undoStack.beginUndoGrouping()
            view.insertText("a", replacementRange: view.selectedRange())
            session.undoStack.endUndoGrouping()
        }
        XCTAssertEqual(view.selectedRange().location, 30)
        XCTAssertTrue(session.dirty)
        XCTAssertGreaterThan(dirtyReads, 0)
        sample("large-edit-and-offscreen-draw") { index in
            session.undoStack.beginUndoGrouping()
            view.insertText(index.isMultiple(of: 2) ? "x" : "y",
                            replacementRange: NSRange(location: 0, length: 1))
            session.undoStack.endUndoGrouping()
            tabs.layoutSubtreeIfNeeded()
            tabs.cacheDisplay(in: tabs.bounds, to: bitmap)
        }
        XCTAssertTrue(session.dirty)
        print("BENCH synchronous dirty reads=\(checks)")
        XCTAssertEqual(try DocumentFile.read(url).diskSnapshot, file.diskSnapshot)
    }
}
#endif
